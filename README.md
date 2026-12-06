# Microsoft Photos 经典版 24.24070.23002.0

> 让 Windows 回到经典版“照片”应用：一键卸载新版、安装经典版、扫描残留，并自动修复图片文件关联。

本项目提供两个版本，任选其一：

| 版本 | 界面语言 | 目录 | 安装包 |
| --- | --- | --- | --- |
| 简体中文 | 中文 | [ZH-CN](./ZH-CN/) | `Photos_24.24070.23002.0_ZH-CN.appxbundle` |
| English | English | [EN-US](./EN-US/) | `Photos_24.24070.23002.0_EN-US.appxbundle` |

## 快速开始

1. 下载对应目录里的**全部文件**（脚本 + `.appxbundle` + `.cer`），保持在同一目录。
2. 右键 `Install-Photos-ZH-CN.ps1`（或 `Install-Photos-EN-US.ps1`）→ **使用 PowerShell 运行**。
   或在 PowerShell 中执行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1
   ```

3. 在 UAC 弹窗中点击“是”。
4. 等待完成，从开始菜单启动“照片”验证。

> 详细的参数、FAQ 与原理见各目录下的 `README.md`。

## 功能

- **卸载新版 Photos**：当前用户、所有用户、系统预装包
- **导入签名证书**并安装经典版 **24.24070.23002.0**（`-InstallAllResources`，语言/缩放包齐全）
- **扫描残留**：已安装包、系统预装、旧开发目录、用户缓存、无效文件关联、旧签名证书
- **自动修复无效文件关联**：新版卸载后 `.jpg` / `.png` / `.webp` 等可能指向已不存在的 `AppX*` ProgId，脚本会自动改回当前经典版 Photos
- **`-Clean` 深度清理**：用户缓存、旧开发目录、旧签名证书
- **不会删除你的照片**（照片在“图片”文件夹，与应用无关）

## 常用命令

```powershell
# 安装（默认只扫描残留，不删除）
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1

# 安装并清理缓存 / 旧目录 / 旧证书，修复无效关联
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -Clean

# 只扫描，不做任何修改
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -ScanOnly
```

## 系统要求

- Windows 10 2004（内部版本 19041）及以上，或 Windows 11
- 管理员权限（脚本会自动请求 UAC）
- x64 设备（Intel/AMD）；当前安装包不适用于 ARM64

## 恢复商店最新版

```powershell
winget install 9WZDNCRFJBH4
```

或从 Microsoft Store 搜索“照片”重新安装。

## 说明

- 安装包由官方旧版组件重新打包并自签名；`PhotosLang.cer` 只是**公钥证书**，用于让 Windows 信任安装包，不包含私钥。
- 安装后建议在 **Microsoft Store → 设置 → 关闭“应用更新”**，避免被自动升级回新版。
- 文件关联修复只处理指向**已不存在 AppX ProgId** 的条目，不会覆盖你主动选择的其他看图软件。

## 免责声明

本项目与 Microsoft 无关。安装包来源于 Microsoft 官方旧版组件，仅供个人学习与兼容性用途。修改系统应用存在风险，请自行备份重要数据，作者不对任何损失负责。

---

### English summary

A one-click installer that removes the new Microsoft Photos, installs the classic **24.24070.23002.0**, scans for leftovers, and repairs invalid image file associations.

- [ZH-CN](./ZH-CN/) — Simplified Chinese UI
- [EN-US](./EN-US/) — English UI

Requirements: Windows 10 2004+ / Windows 11, administrator rights, x64.
Restore the Store version with `winget install 9WZDNCRFJBH4`.

Not affiliated with Microsoft. Use at your own risk; your photo files are not affected.
