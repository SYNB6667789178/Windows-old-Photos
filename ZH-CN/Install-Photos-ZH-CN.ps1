#Requires -Version 5.1
<#
.SYNOPSIS
    卸载新版 Microsoft Photos，安装经典版 24.24070.23002.0（简体中文），扫描残留并修复无效的图片文件关联。

.DESCRIPTION
    本脚本会：
      1. 停止并卸载当前系统中的 Microsoft Photos（当前用户、所有用户、系统预装）
      2. 导入安装包所需的签名证书到本机受信任存储
      3. 安装经典版 24.24070.23002.0（含简体中文语言包与缩放资源）
      4. 扫描并报告安装残留
      5. 自动修复指向已删除应用的无效图片文件关联（.jpg / .png / .webp 等）

    照片文件保存在用户“图片”文件夹中，卸载/重装应用不会删除照片。

.PARAMETER ScanOnly
    仅扫描当前 Photos 安装、残留、无效文件关联与旧证书，不做任何修改。

.PARAMETER Clean
    在安装后额外清理：用户缓存、旧版开发模式残留目录、旧签名证书，并修复无效图片文件关联。
    会重置照片应用的本地缓存，不影响照片文件。

.PARAMETER NoWait
    结束后不等待按键。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -ScanOnly

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -Clean

.NOTES
    适用系统：Windows 10 2004 (19041) 及以上 / Windows 11
    经典版版本：24.24070.23002.0
    文件关联修复算法参考 PS-SFTA (MIT License)。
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
$LangLabel      = "ZH-CN"
$LangPackageId  = "split.language-zh-hans"
$CertThumbprint = "596C91F7CDBD662C1B32AE88A927219847562C8A"
$LogFile        = Join-Path $env:TEMP ("PhotosLegacy_{0}_{1}.log" -f $LangLabel, (Get-Date -Format "yyyyMMdd_HHmmss"))

# 常见图片扩展名（用于检测/修复文件关联）
$ImageExtensions = @(
    ".jpg", ".jpeg", ".jpe", ".jfif", ".png", ".gif", ".bmp", ".dib",
    ".tif", ".tiff", ".heic", ".heif", ".hif", ".webp", ".avif", ".ico"
)

# ==================== 原生注册表/外壳辅助 ====================
# UserChoice 键带有 "拒绝 SetValue" 的 ACL，必须用 RegDeleteKey 删除后重建。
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
    Write-Host "需要管理员权限，正在请求提权..." -ForegroundColor Yellow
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
        Write-Info "卸载（当前用户）: $($pkg.PackageFullName)"
        try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop; $removed++ }
        catch { Write-Warn "卸载失败: $($_.Exception.Message)" }
    }

    $allUserPkgs = @()
    try { $allUserPkgs = @(Get-AppxPackage -AllUsers -Name $AppName -ErrorAction Stop) } catch { }
    foreach ($pkg in $allUserPkgs) {
        Write-Info "卸载（所有用户）: $($pkg.PackageFullName)"
        try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop; $removed++ }
        catch { Write-Warn "卸载失败: $($_.Exception.Message)" }
    }

    $provisioned = @()
    try { $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -like "*Photos*" }) } catch { }
    foreach ($pkg in $provisioned) {
        Write-Info "移除预装包: $($pkg.DisplayName) $($pkg.Version)"
        try { Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -ErrorAction Stop | Out-Null; $removed++ }
        catch { Write-Warn "移除预装失败: $($_.Exception.Message)" }
    }

    if ($removed -eq 0) { Write-Ok "未发现需要卸载的 Photos 包" }
    else { Write-Ok "已处理 $removed 个包/预装项" }
}

function Install-TrustedCertificate {
    param([string]$CertificatePath)

    $existing = Get-ChildItem Cert:\LocalMachine\TrustedPeople -ErrorAction SilentlyContinue |
        Where-Object { $_.Thumbprint -eq $CertThumbprint }
    if ($existing) {
        Write-Ok "签名证书已存在（$CertThumbprint）"
        return
    }

    Import-Certificate -FilePath $CertificatePath -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
    Write-Ok "签名证书已导入（$CertThumbprint）"
}

# ==================== 文件关联 ====================

function Test-AppXProgIdExists {
    param([string]$ProgId)
    if (Test-Path -LiteralPath "HKCU:\Software\Classes\$ProgId") { return $true }
    if (Test-Path -LiteralPath "HKLM:\SOFTWARE\Classes\$ProgId") { return $true }
    return $false
}

function Get-PhotosProgId {
    # 在 HKCU\Software\Classes\AppX* 中查找 AppUserModelId 为 Photos 的 ProgId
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
        Write-Ok "图片文件关联正常，无需修复"
        return
    }

    if (-not $progId) {
        Write-Warn "无法获取当前经典版 Photos 的 ProgId，跳过自动修复"
        foreach ($i in $invalid) { Write-Info ("  {0} ({1}) -> {2}" -f $i.Extension, $i.Source, $i.ProgId) }
        return
    }

    $fixed = 0
    foreach ($item in $invalid) {
        if ($item.Source -eq "UserChoice") {
            try {
                Set-UserChoiceAssociation -ProgId $progId -Extension $item.Extension
                Write-Ok "已修复 $($item.Extension) 默认打开方式 -> $progId"
                $fixed++
            }
            catch {
                Write-Warn "修复失败 $($item.Extension): $($_.Exception.Message)"
            }
        }
        else {
            $k = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$($item.Extension)\UserChoiceLatest"
            try {
                Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop
                Write-Ok "已清理 $($item.Extension) 的旧 UserChoiceLatest"
                $fixed++
            }
            catch {
                Write-Warn "清理 UserChoiceLatest 失败 $($item.Extension): $($_.Exception.Message)"
            }
        }
    }

    if ($fixed -gt 0) {
        try { [PhotosShellNotify.Notify]::Refresh() } catch { }
    }
}

# ==================== 证书 ====================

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
        Write-Ok "未发现旧签名证书"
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
            Write-Ok "已删除旧证书: $($c.Thumbprint) ($($c.Store))"
            $removed++
        }
        else {
            Write-Warn "删除旧证书失败: $($c.Thumbprint) ($($c.Store))"
        }
    }
    if ($removed -eq 0) { Write-Warn "旧证书均未能删除（可能需要管理员权限）" }
}

# ==================== 扫描与清理 ====================

function Show-ResidualScan {
    Write-Step "残留扫描"

    $allPkgs  = @()
    try { $allPkgs = @(Get-AppxPackage -AllUsers -Name $AppName -PackageTypeFilter All -ErrorAction Stop) }
    catch { $allPkgs = @(Get-AppxPackage -Name $AppName -PackageTypeFilter All -ErrorAction SilentlyContinue) }
    $mainPkgs = @($allPkgs | Where-Object { $_.PackageFullName -notlike "*_neutral_~_*" })

    if ($allPkgs.Count -gt 0) {
        Write-Info "已注册的 Photos 包："
        foreach ($pkg in $allPkgs) {
            if ($pkg.PackageFullName -like "*_neutral_~_*") { $tag = "bundle 容器" }
            elseif ($pkg.IsResourcePackage) { $tag = "资源包" }
            else { $tag = "主包" }
            Write-Info ("  - {0}  ({1}, {2})" -f $pkg.PackageFullName, $pkg.Version, $tag)
        }

        $others = @($mainPkgs | Where-Object { [version]$_.Version -ne [version]$TargetVersion })
        if ($others.Count -gt 0) {
            foreach ($p in $others) { Write-Warn "发现非目标版本包: $($p.PackageFullName)" }
        }
        else {
            Write-Ok "已安装包均为目标版本 $TargetVersion"
        }

        if ($LangPackageId) {
            $langPkg = @($allPkgs | Where-Object { $_.PackageFullName -like "*_$LangPackageId_*" })
            if ($langPkg.Count -gt 0) { Write-Ok "语言包已安装（$LangLabel）" }
            else { Write-Warn "未检测到 $LangLabel 语言包，界面可能仍为英文" }
        }
    }
    else {
        Write-Warn "未检测到已安装的 Photos 包"
    }

    $provisioned = @()
    try { $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -like "*Photos*" }) } catch { }
    if ($provisioned.Count -gt 0) {
        foreach ($p in $provisioned) { Write-Warn "系统预装包仍存在: $($p.DisplayName) $($p.Version)" }
    }
    else {
        Write-Ok "无 Photos 系统预装包"
    }

    $legacyDirs = @(Get-ChildItem -Path "C:\ProgramData" -Directory -Filter "Photos_*" -ErrorAction SilentlyContinue)
    if ($legacyDirs.Count -gt 0) {
        foreach ($d in $legacyDirs) { Write-Warn "旧版开发模式目录: $($d.FullName)" }
    }
    else {
        Write-Ok "无旧版开发模式目录残留"
    }

    $cacheDir = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.Windows.Photos_8wekyb3d8bbwe"
    if (Test-Path -LiteralPath $cacheDir) {
        Write-Info "用户缓存目录: $cacheDir（正常存在，使用 -Clean 可重置）"
    }

    Write-Step "文件关联与证书检查"

    $photosProgId = Get-PhotosProgId
    if ($photosProgId) { Write-Ok "当前经典版 Photos ProgId: $photosProgId" }
    else { Write-Warn "未找到经典版 Photos 的 ProgId（可能尚未安装）" }

    $invalid = @(Get-InvalidAssociations)
    if ($invalid.Count -gt 0) {
        foreach ($i in $invalid) {
            Write-Warn ("无效关联: {0} ({1}) -> {2}" -f $i.Extension, $i.Source, $i.ProgId)
        }
        Write-Info "运行 -Clean 会自动把无效关联修复为当前 Photos"
    }
    else {
        Write-Ok "图片文件关联正常（未发现无效条目）"
    }

    $oldCerts = @(Get-OldPhotosCertificates)
    if ($oldCerts.Count -gt 0) {
        foreach ($c in $oldCerts) {
            Write-Warn ("旧签名证书: {0} ({1}) 到期 {2}" -f $c.Thumbprint, $c.Store, $c.NotAfter.ToString('yyyy-MM-dd'))
        }
        Write-Info "运行 -Clean 会删除以上旧证书"
    }
    else {
        Write-Ok "无旧签名证书残留"
    }

    Write-Info "日志文件: $LogFile"
}

function Invoke-Cleanup {
    Write-Step "清理残留（-Clean）"

    $removedAny = $false
    foreach ($dir in @(Get-ChildItem -Path "C:\ProgramData" -Directory -Filter "Photos_*" -ErrorAction SilentlyContinue)) {
        try { Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop; Write-Ok "已删除: $($dir.FullName)"; $removedAny = $true }
        catch { Write-Warn "删除失败: $($dir.FullName) - $($_.Exception.Message)" }
    }

    $cacheDir = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.Windows.Photos_8wekyb3d8bbwe"
    if (Test-Path -LiteralPath $cacheDir) {
        try { Remove-Item -LiteralPath $cacheDir -Recurse -Force -ErrorAction Stop; Write-Ok "已重置用户缓存: $cacheDir"; $removedAny = $true }
        catch { Write-Warn "重置缓存失败: $($_.Exception.Message)" }
    }

    Write-Step "清理旧签名证书"
    Remove-OldPhotosCertificates

    Write-Step "修复无效图片文件关联"
    Repair-InvalidAssociations

    if (-not $removedAny) { Write-Ok "没有需要清理的缓存/目录残留" }
}

# ==================== 主流程 ====================

if (-not (Test-Admin)) {
    Invoke-Elevated
    exit
}

try {
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host " Microsoft Photos Legacy Installer" -ForegroundColor Cyan
    Write-Host " 版本: $TargetVersion    语言: $LangLabel" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
    Add-Content -LiteralPath $LogFile -Value "=== Start $(Get-Date) ==="

    if ($ScanOnly) {
        Show-ResidualScan
        return
    }

    $bundle  = Get-ChildItem -Path $PSScriptRoot -Filter "*.appxbundle" -ErrorAction SilentlyContinue | Select-Object -First 1
    $cerPath = Join-Path $PSScriptRoot "PhotosLang.cer"
    if (-not $bundle) { throw "未找到 .appxbundle 安装包，请确认脚本与安装包在同一目录。" }
    if (-not (Test-Path -LiteralPath $cerPath)) { throw "未找到签名证书 PhotosLang.cer。" }

    Write-Step "停止 Photos 进程"
    Stop-PhotosProcesses
    Write-Ok "已停止相关进程"

    Write-Step "卸载现有 Microsoft Photos（新版 / 旧版 / 预装）"
    Remove-PhotosPackages

    Write-Step "导入签名证书"
    Install-TrustedCertificate -CertificatePath $cerPath

    Write-Step "安装经典版 $TargetVersion（$LangLabel）"
    Write-Info "安装包: $($bundle.Name)"
    Add-AppxPackage -Path $bundle.FullName -ForceApplicationShutdown -InstallAllResources
    Start-Sleep -Seconds 2
    Write-Ok "安装命令已完成"

    Write-Step "验证安装"
    $installed = @()
    try { $installed = @(Get-AppxPackage -AllUsers -Name $AppName -PackageTypeFilter All -ErrorAction Stop) }
    catch { $installed = @(Get-AppxPackage -Name $AppName -PackageTypeFilter All -ErrorAction SilentlyContinue) }
    if ($installed.Count -eq 0) { throw "安装后未检测到 Photos 包。" }
    $main = $installed | Where-Object { -not $_.IsResourcePackage -and $_.PackageFullName -notlike "*_neutral_~_*" } | Select-Object -First 1
    if ($main) {
        Write-Ok "主包版本: $($main.Version)"
        if ([version]$main.Version -ne [version]$TargetVersion) { Write-Warn "主包版本与目标版本不一致！" }
    }

    Show-ResidualScan

    Write-Step "自动修复无效图片文件关联"
    Repair-InvalidAssociations

    if ($Clean) { Invoke-Cleanup }

    Write-Host ""
    Write-Host "完成！请从开始菜单启动“照片”验证界面语言。" -ForegroundColor Green
    Write-Host "提示：请打开 Microsoft Store -> 设置 -> 关闭“应用更新”，避免被自动升级回新版。" -ForegroundColor Yellow
    Write-Host "如需恢复商店最新版：winget install 9WZDNCRFJBH4" -ForegroundColor DarkGray
}
catch {
    Write-Fail "安装失败: $($_.Exception.Message)"
    Write-Host ""
    Write-Host "如需恢复商店版，请运行：winget install 9WZDNCRFJBH4" -ForegroundColor Yellow
    exit 1
}
finally {
    if (-not $NoWait) {
        Write-Host ""
        Write-Host "按任意键退出..." -ForegroundColor DarkGray
        $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
    }
}
