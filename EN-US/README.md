# Microsoft Photos Classic 24.24070.23002.0 (English)

> One-click uninstall of the new Microsoft Photos, install the classic **24.24070.23002.0** (English UI), scan for leftovers, and repair invalid image file associations.

[中文说明](#中文说明)

## Background

The new Microsoft Photos (26.x) changed the UI and removed/adjusted some classic features. This project repackages official Microsoft legacy components to bring back **24.24070.23002.0**, with a one-click installer and leftover scanner.

## Files

| File | Description |
| --- | --- |
| `Install-Photos-EN-US.ps1` | Installer / scanner script |
| `Photos_24.24070.23002.0_EN-US.appxbundle` | Signed package (main package + scale resources) |
| `PhotosLang.cer` | Public signing certificate |
| `README.md` | This document |

## Requirements

- Windows 10 version 2004 (build 19041) or later, or Windows 11
- Administrator rights (the script requests UAC automatically)
- x64 device (Intel/AMD); ARM64 is not supported by this package

## Usage

1. **Download the whole folder** — the script, `.appxbundle`, and `.cer` must stay together.
2. Right-click `Install-Photos-EN-US.ps1` → **Run with PowerShell**.
   Or run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1
   ```

3. Click **Yes** on the UAC prompt.
4. Wait for completion, then launch **Photos** from the Start menu.

## Options

| Option | Description |
| --- | --- |
| `-ScanOnly` | Scan packages, leftovers, invalid associations, and old certificates only; no changes |
| `-Clean` | After installation, remove user cache, legacy folders, **old signing certificates**, and **repair invalid image associations** (photos are not deleted) |
| `-NoWait` | Do not wait for a key press at the end (useful for automation) |

Examples:

```powershell
# Install and clean cache
powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1 -Clean

# Scan leftovers only
powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1 -ScanOnly
```

## What the script does

1. Stops Photos-related processes.
2. Uninstalls the new/old Photos for the current user, all users, and the provisioned package.
3. Imports `PhotosLang.cer` into the local machine `TrustedPeople` store.
4. Installs the classic package with `Add-AppxPackage -InstallAllResources`.
5. Scans installed packages, provisioned packages, legacy folders, user cache, file associations, and old certificates, then prints a report.
6. **Automatically repairs** invalid image file associations (`.jpg`, `.png`, `.webp`, …) that still point to a removed app, repointing them to the current classic Photos.
7. With `-Clean`, additionally removes legacy folders, user cache, and old signing certificates.

### About association repair

After the new Photos is removed, `HKCU\...\FileExts\...\UserChoice` can keep pointing to a non-existent `AppX*` ProgId, so double-clicking `.jpg` / `.png` / `.webp` may fail or show the "choose an app" prompt.

The script only repairs associations that point to a **missing AppX ProgId**; it never overrides another viewer you picked yourself. It uses the official Windows UserChoice hash algorithm (based on PS-SFTA, MIT), so no manual registry editing is needed.

## Restore the Store version

```powershell
winget install 9WZDNCRFJBH4
```

Or reinstall **Photos** from the Microsoft Store.

## FAQ

**Will my photos be deleted?**
No. Photos are stored in your Pictures folder. Uninstalling/reinstalling the app only affects the app and its cache.

**Why import a certificate?**
The legacy package is self-signed by this project. Windows requires a trusted signing certificate to install Appx packages. The script imports the **public** certificate into `TrustedPeople`. It is only used to validate the package, does not phone home, and contains no private key.

**It got auto-updated again?**
Turn off **App updates** in Microsoft Store → Settings. Windows Update may also reinstall the new provisioned package; use `-ScanOnly` to check.

**Double-clicking an image prompts "choose an app" or fails?**
That is a stale association left by the removed Photos. Run the script (it repairs associations after install) or run it once with `-Clean`. Only broken `AppX*` entries are fixed; your manually chosen viewer is untouched.

**Installation failed?**
Check `%TEMP%\PhotosLegacy_EN-US_*.log`, or run with `-ScanOnly` and open an Issue with the report.

## Disclaimer

Not affiliated with Microsoft. Packages are repackaged from official Microsoft legacy components and provided for personal/compatibility use only. Modifying system apps carries risk; back up important data. The author is not responsible for any loss.

---

## 中文说明

一键卸载新版 Microsoft Photos，安装经典版 **24.24070.23002.0**（英文界面），扫描残留，并自动修复无效的图片文件关联。

**要求：** Windows 10 2004 (19041)+ / Windows 11，管理员权限。

**用法：**

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1
```

可选参数：`-ScanOnly`、`-Clean`、`-NoWait`。`-Clean` 还会删除旧签名证书并修复无效的 `.jpg/.png/.webp` 关联。

**恢复商店版：** `winget install 9WZDNCRFJBH4`

**免责声明：** 本项目与 Microsoft 无关，使用风险自负；不会影响你的照片文件。
