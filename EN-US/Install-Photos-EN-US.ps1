#Requires -Version 5.1
<#
.SYNOPSIS
    Uninstall the new Microsoft Photos, install the classic 24.24070.23002.0 (English), scan for leftovers,
    and repair invalid image file associations.

.DESCRIPTION
    This script will:
      1. Stop and uninstall Microsoft Photos (current user, all users, and provisioned package)
      2. Import the signing certificate required by the package into the local trusted store
      3. Install the classic 24.24070.23002.0 (main package + scale resources)
      4. Scan and report installation leftovers
      5. Automatically repair invalid image file associations left by a removed app

    Your photos live in the Pictures folder. Uninstalling/reinstalling the app does not delete them.

.PARAMETER ScanOnly
    Scan installed packages, leftovers, invalid file associations, and old certificates only. No changes are made.

.PARAMETER Clean
    After installation, also remove the user cache, legacy development folders, and old signing certificates,
    and repair invalid image file associations. This resets the app cache but never touches your photos.

.PARAMETER NoWait
    Do not wait for a key press at the end.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1 -ScanOnly

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1 -Clean

.NOTES
    Supported OS: Windows 10 2004 (19041)+ / Windows 11
    Classic version: 24.24070.23002.0
    File association hash algorithm based on PS-SFTA (MIT License).
#>
[CmdletBinding()]
param(
    [switch]$ScanOnly,
    [switch]$Clean,
    [switch]$NoWait
)

$ErrorActionPreference = "Stop"

$AppName        = "Microsoft.Windows.Photos"
$TargetVersion  = "24.24070.23002.0"
$LangLabel      = "EN-US"
$LangPackageId  = $null
$CertThumbprint = "596C91F7CDBD662C1B32AE88A927219847562C8A"
$LogFile        = Join-Path $env:TEMP ("PhotosLegacy_{0}_{1}.log" -f $LangLabel, (Get-Date -Format "yyyyMMdd_HHmmss"))

# Common image extensions (used to detect/repair file associations)
$ImageExtensions = @(
    ".jpg", ".jpeg", ".jpe", ".jfif", ".png", ".gif", ".bmp", ".dib",
    ".tif", ".tiff", ".heic", ".heif", ".hif", ".webp", ".avif", ".ico"
)

# ==================== Native registry/shell helpers ====================
# The UserChoice key has a "Deny SetValue" ACL, so we must delete it with RegDeleteKey and recreate it.
if (-not ("PhotosRegUtils.UserChoiceHelper" -as [type])) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace PhotosRegUtils {
    public class UserChoiceHelper {
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern int RegOpenKeyEx(UIntPtr hKey, string subKey, int ulOptions, int samDesired, out UIntPtr hkResult);

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern uint RegDeleteKey(UIntPtr hKey, string subKey);

        public static void Delete(string key) {
            UIntPtr hk = UIntPtr.Zero;
            RegOpenKeyEx((UIntPtr)0x80000001u, key, 0, 0x20019, out hk);
            RegDeleteKey((UIntPtr)0x80000001u, key);
        }
    }
}
'@
    }
    catch { }
}

if (-not ("PhotosShellNotify.Notify" -as [type])) {
    try {
        Add-Type -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("Shell32.dll")]
private static extern int SHChangeNotify(int eventId, int flags, IntPtr item1, IntPtr item2);
public static void Refresh() { SHChangeNotify(0x8000000, 0, IntPtr.Zero, IntPtr.Zero); }
'@ -Namespace PhotosShellNotify -Name Notify
    }
    catch { }
}

function Write-Step { param([string]$Message) Write-Host ""; Write-Host "==> $Message" -ForegroundColor Cyan; Add-Content -LiteralPath $LogFile -Value "[$(Get-Date -Format 'HH:mm:ss')] $Message" }
function Write-Info { param([string]$Message) Write-Host "    $Message"; Add-Content -LiteralPath $LogFile -Value "    $Message" }
function Write-Ok   { param([string]$Message) Write-Host "    [OK] $Message" -ForegroundColor Green; Add-Content -LiteralPath $LogFile -Value "    [OK] $Message" }
function Write-Warn { param([string]$Message) Write-Host "    [!] $Message" -ForegroundColor Yellow; Add-Content -LiteralPath $LogFile -Value "    [WARN] $Message" }
function Write-Fail { param([string]$Message) Write-Host "    [X] $Message" -ForegroundColor Red; Add-Content -LiteralPath $LogFile -Value "    [FAIL] $Message" }

function Test-Admin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-Elevated {
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", ('"{0}"' -f $PSCommandPath))
    if ($ScanOnly) { $argList += "-ScanOnly" }
    if ($Clean)    { $argList += "-Clean" }
    if ($NoWait)   { $argList += "-NoWait" }
    Write-Host "Administrator rights are required. Requesting elevation..." -ForegroundColor Yellow
    Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList | Out-Null
}

function Stop-PhotosProcesses {
    foreach ($name in @("Microsoft.Lightbox", "Photos", "Microsoft.Photos", "PhotosApp")) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}

function Remove-PhotosPackages {
    $removed = 0

    foreach ($pkg in @(Get-AppxPackage -Name $AppName -ErrorAction SilentlyContinue)) {
        Write-Info "Removing (current user): $($pkg.PackageFullName)"
        try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop; $removed++ }
        catch { Write-Warn "Removal failed: $($_.Exception.Message)" }
    }

    $allUserPkgs = @()
    try { $allUserPkgs = @(Get-AppxPackage -AllUsers -Name $AppName -ErrorAction Stop) } catch { }
    foreach ($pkg in $allUserPkgs) {
        Write-Info "Removing (all users): $($pkg.PackageFullName)"
        try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop; $removed++ }
        catch { Write-Warn "Removal failed: $($_.Exception.Message)" }
    }

    $provisioned = @()
    try { $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -like "*Photos*" }) } catch { }
    foreach ($pkg in $provisioned) {
        Write-Info "Removing provisioned package: $($pkg.DisplayName) $($pkg.Version)"
        try { Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -ErrorAction Stop | Out-Null; $removed++ }
        catch { Write-Warn "Provisioned removal failed: $($_.Exception.Message)" }
    }

    if ($removed -eq 0) { Write-Ok "No Photos package needed removal" }
    else { Write-Ok "Processed $removed package(s)" }
}

function Install-TrustedCertificate {
    param([string]$CertificatePath)

    $existing = Get-ChildItem Cert:\LocalMachine\TrustedPeople -ErrorAction SilentlyContinue |
        Where-Object { $_.Thumbprint -eq $CertThumbprint }
    if ($existing) {
        Write-Ok "Signing certificate already present ($CertThumbprint)"
        return
    }

    Import-Certificate -FilePath $CertificatePath -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
    Write-Ok "Signing certificate imported ($CertThumbprint)"
}

# ==================== File associations ====================

function Test-AppXProgIdExists {
    param([string]$ProgId)
    if (Test-Path -LiteralPath "HKCU:\Software\Classes\$ProgId") { return $true }
    if (Test-Path -LiteralPath "HKLM:\SOFTWARE\Classes\$ProgId") { return $true }
    return $false
}

function Get-PhotosProgId {
    # Find the ProgId in HKCU\Software\Classes\AppX* whose AppUserModelId belongs to Photos
    $target = "Microsoft.Windows.Photos_8wekyb3d8bbwe!App"
    $matched = @()
    $classRoot = "HKCU:\Software\Classes"
    $keys = @(Get-ChildItem -Path $classRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like "AppX*" })
    foreach ($k in $keys) {
        $appKey = Join-Path $k.PSPath "Application"
        $aumid = $null
        try { $aumid = (Get-ItemProperty -Path $appKey -Name AppUserModelId -ErrorAction Stop).AppUserModelId } catch { }
        if ($aumid -eq $target) {
            $appName = $null
            try { $appName = (Get-ItemProperty -Path $appKey -Name ApplicationName -ErrorAction Stop).ApplicationName } catch { }
            $matched += [pscustomobject]@{ ProgId = $k.PSChildName; AppName = $appName }
        }
    }
    if ($matched.Count -eq 0) { return $null }
    $preferred = $matched | Where-Object { $_.AppName -and $_.AppName -like "*$TargetVersion*" } | Select-Object -First 1
    if ($preferred) { return $preferred.ProgId }
    return $matched[0].ProgId
}

function Get-UserExperienceString {
    $hardcoded = "User Choice set via Windows User Experience {D18B6DD5-6124-4341-9318-804003BAFA0B}"
    $search = "User Choice set via Windows User Experience"
    try {
        $dllPath = [Environment]::GetFolderPath([Environment+SpecialFolder]::SystemX86) + "\Shell32.dll"
        if (-not (Test-Path -LiteralPath $dllPath)) { $dllPath = "$env:WINDIR\System32\Shell32.dll" }
        $fs = [System.IO.File]::Open($dllPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $br = New-Object System.IO.BinaryReader($fs)
        [byte[]]$bytes = $br.ReadBytes(5MB)
        $fs.Close()
        $text = [System.Text.Encoding]::Unicode.GetString($bytes)
        $p1 = $text.IndexOf($search)
        if ($p1 -lt 0) { return $hardcoded }
        $p2 = $text.IndexOf("}", $p1)
        if ($p2 -lt 0) { return $hardcoded }
        return $text.Substring($p1, $p2 - $p1 + 1)
    }
    catch {
        return $hardcoded
    }
}

function Get-HexDateTime {
    $now = [DateTime]::Now
    $dateTime = [DateTime]::new($now.Year, $now.Month, $now.Day, $now.Hour, $now.Minute, 0)
    $fileTime = $dateTime.ToFileTime()
    $hi = ($fileTime -shr 32)
    $low = ($fileTime -band 0xFFFFFFFFL)
    return (($hi.ToString("X8") + $low.ToString("X8")).ToLower())
}

function Get-UserChoiceHash {
    param([Parameter(Mandatory = $true)][string]$BaseInfo)

    function local:ShiftRight {
        param([long]$iValue, [int]$iCount)
        if ($iValue -band 0x80000000) {
            return (($iValue -shr $iCount) -bxor 0xFFFF0000)
        }
        else {
            return ($iValue -shr $iCount)
        }
    }
    function local:GetLong {
        param([byte[]]$Bytes, [int]$Index = 0)
        return [BitConverter]::ToInt32($Bytes, $Index)
    }
    function local:ConvertInt32 {
        param([long]$Value)
        [byte[]]$bytes = [BitConverter]::GetBytes($Value)
        return [BitConverter]::ToInt32($bytes, 0)
    }

    [byte[]]$bytesBaseInfo = [System.Text.Encoding]::Unicode.GetBytes($BaseInfo)
    $bytesBaseInfo += 0x00, 0x00

    $md5 = [System.Security.Cryptography.MD5]::Create()
    [byte[]]$bytesMD5 = $md5.ComputeHash($bytesBaseInfo)

    $lengthBase = ($BaseInfo.Length * 2) + 2
    $length = (($lengthBase -band 4) -le 1) + (ShiftRight $lengthBase 2) - 1
    $base64Hash = ""

    if ($length -gt 1) {
        $map = @{ PDATA = 0; CACHE = 0; COUNTER = 0; INDEX = 0; MD51 = 0; MD52 = 0; OUTHASH1 = 0; OUTHASH2 = 0;
            R0 = 0; R1 = @(0, 0); R2 = @(0, 0); R3 = 0; R4 = @(0, 0); R5 = @(0, 0); R6 = @(0, 0); R7 = @(0, 0)
        }

        $map.CACHE = 0
        $map.OUTHASH1 = 0
        $map.PDATA = 0
        $map.MD51 = (((GetLong $bytesMD5) -bor 1) + 0x69FB0000L)
        $map.MD52 = ((GetLong $bytesMD5 4) -bor 1) + 0x13DB0000L
        $map.INDEX = ShiftRight ($length - 2) 1
        $map.COUNTER = $map.INDEX + 1

        while ($map.COUNTER) {
            $map.R0 = ConvertInt32 ((GetLong $bytesBaseInfo $map.PDATA) + [long]$map.OUTHASH1)
            $map.R1[0] = ConvertInt32 (GetLong $bytesBaseInfo ($map.PDATA + 4))
            $map.PDATA = $map.PDATA + 8
            $map.R2[0] = ConvertInt32 (($map.R0 * ([long]$map.MD51)) - (0x10FA9605L * (ShiftRight $map.R0 16)))
            $map.R2[1] = ConvertInt32 ((0x79F8A395L * ([long]$map.R2[0])) + (0x689B6B9FL * (ShiftRight $map.R2[0] 16)))
            $map.R3 = ConvertInt32 ((0xEA970001L * $map.R2[1]) - (0x3C101569L * (ShiftRight $map.R2[1] 16)))
            $map.R4[0] = ConvertInt32 ($map.R3 + $map.R1[0])
            $map.R5[0] = ConvertInt32 ($map.CACHE + $map.R3)
            $map.R6[0] = ConvertInt32 (($map.R4[0] * [long]$map.MD52) - (0x3CE8EC25L * (ShiftRight $map.R4[0] 16)))
            $map.R6[1] = ConvertInt32 ((0x59C3AF2DL * $map.R6[0]) - (0x2232E0F1L * (ShiftRight $map.R6[0] 16)))
            $map.OUTHASH1 = ConvertInt32 ((0x1EC90001L * $map.R6[1]) + (0x35BD1EC9L * (ShiftRight $map.R6[1] 16)))
            $map.OUTHASH2 = ConvertInt32 ([long]$map.R5[0] + [long]$map.OUTHASH1)
            $map.CACHE = ([long]$map.OUTHASH2)
            $map.COUNTER = $map.COUNTER - 1
        }

        [byte[]]$outHash = @(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        [byte[]]$buffer = [BitConverter]::GetBytes($map.OUTHASH1)
        $buffer.CopyTo($outHash, 0)
        $buffer = [BitConverter]::GetBytes($map.OUTHASH2)
        $buffer.CopyTo($outHash, 4)

        $map = @{ PDATA = 0; CACHE = 0; COUNTER = 0; INDEX = 0; MD51 = 0; MD52 = 0; OUTHASH1 = 0; OUTHASH2 = 0;
            R0 = 0; R1 = @(0, 0); R2 = @(0, 0); R3 = 0; R4 = @(0, 0); R5 = @(0, 0); R6 = @(0, 0); R7 = @(0, 0)
        }

        $map.CACHE = 0
        $map.OUTHASH1 = 0
        $map.PDATA = 0
        $map.MD51 = ((GetLong $bytesMD5) -bor 1)
        $map.MD52 = ((GetLong $bytesMD5 4) -bor 1)
        $map.INDEX = ShiftRight ($length - 2) 1
        $map.COUNTER = $map.INDEX + 1

        while ($map.COUNTER) {
            $map.R0 = ConvertInt32 ((GetLong $bytesBaseInfo $map.PDATA) + ([long]$map.OUTHASH1))
            $map.PDATA = $map.PDATA + 8
            $map.R1[0] = ConvertInt32 ($map.R0 * [long]$map.MD51)
            $map.R1[1] = ConvertInt32 ((0xB1110000L * $map.R1[0]) - (0x30674EEFL * (ShiftRight $map.R1[0] 16)))
            $map.R2[0] = ConvertInt32 ((0x5B9F0000L * $map.R1[1]) - (0x78F7A461L * (ShiftRight $map.R1[1] 16)))
            $map.R2[1] = ConvertInt32 ((0x12CEB96DL * (ShiftRight $map.R2[0] 16)) - (0x46930000L * $map.R2[0]))
            $map.R3 = ConvertInt32 ((0x1D830000L * $map.R2[1]) + (0x257E1D83L * (ShiftRight $map.R2[1] 16)))
            $map.R4[0] = ConvertInt32 ([long]$map.MD52 * ([long]$map.R3 + (GetLong $bytesBaseInfo ($map.PDATA - 4))))
            $map.R4[1] = ConvertInt32 ((0x16F50000L * $map.R4[0]) - (0x5D8BE90BL * (ShiftRight $map.R4[0] 16)))
            $map.R5[0] = ConvertInt32 ((0x96FF0000L * $map.R4[1]) - (0x2C7C6901L * (ShiftRight $map.R4[1] 16)))
            $map.R5[1] = ConvertInt32 ((0x2B890000L * $map.R5[0]) + (0x7C932B89L * (ShiftRight $map.R5[0] 16)))
            $map.OUTHASH1 = ConvertInt32 ((0x9F690000L * $map.R5[1]) - (0x405B6097L * (ShiftRight ($map.R5[1]) 16)))
            $map.OUTHASH2 = ConvertInt32 ([long]$map.OUTHASH1 + $map.CACHE + $map.R3)
            $map.CACHE = ([long]$map.OUTHASH2)
            $map.COUNTER = $map.COUNTER - 1
        }

        $buffer = [BitConverter]::GetBytes($map.OUTHASH1)
        $buffer.CopyTo($outHash, 8)
        $buffer = [BitConverter]::GetBytes($map.OUTHASH2)
        $buffer.CopyTo($outHash, 12)

        [byte[]]$outHashBase = @(0, 0, 0, 0, 0, 0, 0, 0)
        $hashValue1 = ((GetLong $outHash 8) -bxor (GetLong $outHash))
        $hashValue2 = ((GetLong $outHash 12) -bxor (GetLong $outHash 4))

        $buffer = [BitConverter]::GetBytes($hashValue1)
        $buffer.CopyTo($outHashBase, 0)
        $buffer = [BitConverter]::GetBytes($hashValue2)
        $buffer.CopyTo($outHashBase, 4)
        $base64Hash = [Convert]::ToBase64String($outHashBase)
    }

    return $base64Hash
}

function Set-UserChoiceAssociation {
    param(
        [Parameter(Mandatory = $true)][string]$ProgId,
        [Parameter(Mandatory = $true)][string]$Extension
    )

    $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value.ToLower()
    $userExperience = Get-UserExperienceString
    $userDateTime = Get-HexDateTime
    $baseInfo = "$Extension$userSid$ProgId$userDateTime$userExperience".ToLower()
    $progHash = Get-UserChoiceHash -BaseInfo $baseInfo

    $keyPath = "Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Extension\UserChoice"
    try { [PhotosRegUtils.UserChoiceHelper]::Delete($keyPath) } catch { }

    $full = "HKEY_CURRENT_USER\$keyPath"
    [Microsoft.Win32.Registry]::SetValue($full, "Hash", $progHash)
    [Microsoft.Win32.Registry]::SetValue($full, "ProgId", $ProgId)
}

function Get-InvalidAssociations {
    param([string[]]$Extensions = $ImageExtensions)

    $items = @()
    foreach ($ext in $Extensions) {
        $base = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$ext"
        if (-not (Test-Path -LiteralPath $base)) { continue }

        $uc = (Get-ItemProperty -Path "$base\UserChoice" -Name ProgId -ErrorAction SilentlyContinue).ProgId
        if ($uc -and $uc -like "AppX*" -and -not (Test-AppXProgIdExists $uc)) {
            $items += [pscustomobject]@{ Extension = $ext; ProgId = $uc; Source = "UserChoice" }
        }

        $ucl = (Get-ItemProperty -Path "$base\UserChoiceLatest" -Name ProgId -ErrorAction SilentlyContinue).ProgId
        if ($ucl -and $ucl -like "AppX*" -and -not (Test-AppXProgIdExists $ucl)) {
            $items += [pscustomobject]@{ Extension = $ext; ProgId = $ucl; Source = "UserChoiceLatest" }
        }
    }
    return $items
}

function Repair-InvalidAssociations {
    param([string[]]$Extensions = $ImageExtensions)

    $progId = Get-PhotosProgId
    $invalid = @(Get-InvalidAssociations -Extensions $Extensions)

    if ($invalid.Count -eq 0) {
        Write-Ok "Image file associations are healthy, nothing to repair"
        return
    }

    if (-not $progId) {
        Write-Warn "Cannot resolve the current classic Photos ProgId, skipping auto-repair"
        foreach ($i in $invalid) { Write-Info ("  {0} ({1}) -> {2}" -f $i.Extension, $i.Source, $i.ProgId) }
        return
    }

    $fixed = 0
    foreach ($item in $invalid) {
        if ($item.Source -eq "UserChoice") {
            try {
                Set-UserChoiceAssociation -ProgId $progId -Extension $item.Extension
                Write-Ok "Repaired $($item.Extension) default handler -> $progId"
                $fixed++
            }
            catch {
                Write-Warn "Repair failed for $($item.Extension): $($_.Exception.Message)"
            }
        }
        else {
            $k = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$($item.Extension)\UserChoiceLatest"
            try {
                Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop
                Write-Ok "Removed stale UserChoiceLatest for $($item.Extension)"
                $fixed++
            }
            catch {
                Write-Warn "Failed to clear UserChoiceLatest for $($item.Extension): $($_.Exception.Message)"
            }
        }
    }

    if ($fixed -gt 0) {
        try { [PhotosShellNotify.Notify]::Refresh() } catch { }
    }
}

# ==================== Certificates ====================

function Get-OldPhotosCertificates {
    $stores = @("Cert:\LocalMachine\TrustedPeople", "Cert:\CurrentUser\TrustedPeople", "Cert:\CurrentUser\My")
    $items = @()
    $seen = @{}
    foreach ($store in $stores) {
        foreach ($cert in @(Get-ChildItem $store -ErrorAction SilentlyContinue)) {
            if ($cert.Subject -like "*Microsoft Corporation*" -and $cert.Thumbprint -ne $CertThumbprint) {
                $key = "$store|$($cert.Thumbprint)"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                $items += [pscustomobject]@{
                    Store      = $store
                    Thumbprint = $cert.Thumbprint
                    Subject    = $cert.Subject
                    NotAfter   = $cert.NotAfter
                }
            }
        }
    }
    return $items
}

function Remove-OldPhotosCertificates {
    $old = @(Get-OldPhotosCertificates)
    if ($old.Count -eq 0) {
        Write-Ok "No old signing certificate found"
        return
    }
    $removed = 0
    foreach ($c in $old) {
        $target = "$($c.Store)\$($c.Thumbprint)"
        $attempt = 0
        while ((Test-Path -LiteralPath $target) -and $attempt -lt 8) {
            try { Remove-Item -LiteralPath $target -Force -ErrorAction Stop }
            catch { break }
            $attempt++
        }
        if (-not (Test-Path -LiteralPath $target)) {
            Write-Ok "Removed old certificate: $($c.Thumbprint) ($($c.Store))"
            $removed++
        }
        else {
            Write-Warn "Failed to remove old certificate: $($c.Thumbprint) ($($c.Store))"
        }
    }
    if ($removed -eq 0) { Write-Warn "No old certificate could be removed (administrator rights may be required)" }
}

# ==================== Scan and cleanup ====================

function Show-ResidualScan {
    Write-Step "Residual scan"

    $allPkgs  = @()
    try { $allPkgs = @(Get-AppxPackage -AllUsers -Name $AppName -PackageTypeFilter All -ErrorAction Stop) }
    catch { $allPkgs = @(Get-AppxPackage -Name $AppName -PackageTypeFilter All -ErrorAction SilentlyContinue) }
    $mainPkgs = @($allPkgs | Where-Object { $_.PackageFullName -notlike "*_neutral_~_*" })

    if ($allPkgs.Count -gt 0) {
        Write-Info "Registered Photos packages:"
        foreach ($pkg in $allPkgs) {
            if ($pkg.PackageFullName -like "*_neutral_~_*") { $tag = "bundle container" }
            elseif ($pkg.IsResourcePackage) { $tag = "resource package" }
            else { $tag = "main package" }
            Write-Info ("  - {0}  ({1}, {2})" -f $pkg.PackageFullName, $pkg.Version, $tag)
        }

        $others = @($mainPkgs | Where-Object { [version]$_.Version -ne [version]$TargetVersion })
        if ($others.Count -gt 0) {
            foreach ($p in $others) { Write-Warn "Found non-target version package: $($p.PackageFullName)" }
        }
        else {
            Write-Ok "All installed packages are the target version $TargetVersion"
        }

        if ($LangPackageId) {
            $langPkg = @($allPkgs | Where-Object { $_.PackageFullName -like "*_$LangPackageId_*" })
            if ($langPkg.Count -gt 0) { Write-Ok "Language pack installed ($LangLabel)" }
            else { Write-Warn "Language pack $LangLabel not detected; UI may not be in that language" }
        }
    }
    else {
        Write-Warn "No installed Photos package detected"
    }

    $provisioned = @()
    try { $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -like "*Photos*" }) } catch { }
    if ($provisioned.Count -gt 0) {
        foreach ($p in $provisioned) { Write-Warn "Provisioned package still present: $($p.DisplayName) $($p.Version)" }
    }
    else {
        Write-Ok "No provisioned Photos package"
    }

    $legacyDirs = @(Get-ChildItem -Path "C:\ProgramData" -Directory -Filter "Photos_*" -ErrorAction SilentlyContinue)
    if ($legacyDirs.Count -gt 0) {
        foreach ($d in $legacyDirs) { Write-Warn "Legacy development folder: $($d.FullName)" }
    }
    else {
        Write-Ok "No legacy development folder leftover"
    }

    $cacheDir = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.Windows.Photos_8wekyb3d8bbwe"
    if (Test-Path -LiteralPath $cacheDir) {
        Write-Info "User cache folder: $cacheDir (normal; use -Clean to reset)"
    }

    Write-Step "File association and certificate check"

    $photosProgId = Get-PhotosProgId
    if ($photosProgId) { Write-Ok "Current classic Photos ProgId: $photosProgId" }
    else { Write-Warn "Classic Photos ProgId not found (maybe not installed yet)" }

    $invalid = @(Get-InvalidAssociations)
    if ($invalid.Count -gt 0) {
        foreach ($i in $invalid) {
            Write-Warn ("Invalid association: {0} ({1}) -> {2}" -f $i.Extension, $i.Source, $i.ProgId)
        }
        Write-Info "Run -Clean to repoint invalid associations to the current Photos"
    }
    else {
        Write-Ok "Image file associations are healthy (no invalid entries)"
    }

    $oldCerts = @(Get-OldPhotosCertificates)
    if ($oldCerts.Count -gt 0) {
        foreach ($c in $oldCerts) {
            Write-Warn ("Old signing certificate: {0} ({1}) expires {2}" -f $c.Thumbprint, $c.Store, $c.NotAfter.ToString('yyyy-MM-dd'))
        }
        Write-Info "Run -Clean to remove the old certificate(s) above"
    }
    else {
        Write-Ok "No old signing certificate leftover"
    }

    Write-Info "Log file: $LogFile"
}

function Invoke-Cleanup {
    Write-Step "Cleanup (-Clean)"

    $removedAny = $false
    foreach ($dir in @(Get-ChildItem -Path "C:\ProgramData" -Directory -Filter "Photos_*" -ErrorAction SilentlyContinue)) {
        try { Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop; Write-Ok "Removed: $($dir.FullName)"; $removedAny = $true }
        catch { Write-Warn "Failed to remove: $($dir.FullName) - $($_.Exception.Message)" }
    }

    $cacheDir = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.Windows.Photos_8wekyb3d8bbwe"
    if (Test-Path -LiteralPath $cacheDir) {
        try { Remove-Item -LiteralPath $cacheDir -Recurse -Force -ErrorAction Stop; Write-Ok "Reset user cache: $cacheDir"; $removedAny = $true }
        catch { Write-Warn "Failed to reset cache: $($_.Exception.Message)" }
    }

    Write-Step "Remove old signing certificates"
    Remove-OldPhotosCertificates

    Write-Step "Repair invalid image file associations"
    Repair-InvalidAssociations

    if (-not $removedAny) { Write-Ok "No cache/folder leftovers needed cleanup" }
}

# ==================== Main flow ====================

if (-not (Test-Admin)) {
    Invoke-Elevated
    exit
}

try {
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host " Microsoft Photos Legacy Installer" -ForegroundColor Cyan
    Write-Host " Version: $TargetVersion    Language: $LangLabel" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
    Add-Content -LiteralPath $LogFile -Value "=== Start $(Get-Date) ==="

    if ($ScanOnly) {
        Show-ResidualScan
        return
    }

    $bundle  = Get-ChildItem -Path $PSScriptRoot -Filter "*.appxbundle" -ErrorAction SilentlyContinue | Select-Object -First 1
    $cerPath = Join-Path $PSScriptRoot "PhotosLang.cer"
    if (-not $bundle) { throw "No .appxbundle package found. Make sure the script and package are in the same folder." }
    if (-not (Test-Path -LiteralPath $cerPath)) { throw "Signing certificate PhotosLang.cer not found." }

    Write-Step "Stop Photos processes"
    Stop-PhotosProcesses
    Write-Ok "Related processes stopped"

    Write-Step "Uninstall existing Microsoft Photos (new / old / provisioned)"
    Remove-PhotosPackages

    Write-Step "Import signing certificate"
    Install-TrustedCertificate -CertificatePath $cerPath

    Write-Step "Install classic $TargetVersion ($LangLabel)"
    Write-Info "Package: $($bundle.Name)"
    Add-AppxPackage -Path $bundle.FullName -ForceApplicationShutdown -InstallAllResources
    Start-Sleep -Seconds 2
    Write-Ok "Install command completed"

    Write-Step "Verify installation"
    $installed = @()
    try { $installed = @(Get-AppxPackage -AllUsers -Name $AppName -PackageTypeFilter All -ErrorAction Stop) }
    catch { $installed = @(Get-AppxPackage -Name $AppName -PackageTypeFilter All -ErrorAction SilentlyContinue) }
    if ($installed.Count -eq 0) { throw "No Photos package detected after installation." }
    $main = $installed | Where-Object { -not $_.IsResourcePackage -and $_.PackageFullName -notlike "*_neutral_~_*" } | Select-Object -First 1
    if ($main) {
        Write-Ok "Main package version: $($main.Version)"
        if ([version]$main.Version -ne [version]$TargetVersion) { Write-Warn "Main package version does not match the target version!" }
    }

    Show-ResidualScan

    Write-Step "Auto-repair invalid image file associations"
    Repair-InvalidAssociations

    if ($Clean) { Invoke-Cleanup }

    Write-Host ""
    Write-Host "Done! Launch Photos from the Start menu to verify." -ForegroundColor Green
    Write-Host "Tip: In Microsoft Store -> Settings, turn off app updates to avoid being upgraded back." -ForegroundColor Yellow
    Write-Host "To restore the Store version: winget install 9WZDNCRFJBH4" -ForegroundColor DarkGray
}
catch {
    Write-Fail "Installation failed: $($_.Exception.Message)"
    Write-Host ""
    Write-Host "To restore the Store version, run: winget install 9WZDNCRFJBH4" -ForegroundColor Yellow
    exit 1
}
finally {
    if (-not $NoWait) {
        Write-Host ""
        Write-Host "Press any key to exit..." -ForegroundColor DarkGray
        $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
    }
}
