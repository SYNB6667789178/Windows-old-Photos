# Microsoft Photos 经典版 24.24070.23002.0（简体中文）

> 一键卸载新版 Microsoft Photos，安装经典版 **24.24070.23002.0**，扫描残留，并自动修复无效的图片文件关联。

[English summary](#english-summary)

## 背景

微软新版 Photos（26.x）改变了界面并移除/调整了部分经典功能。本项目使用 Microsoft 官方旧版组件重新打包，帮助需要经典版的用户回到 **24.24070.23002.0**，并附带一键安装与残留扫描脚本。

## 包含文件

| 文件 | 说明 |
| --- | --- |
| `Install-Photos-ZH-CN.ps1` | 一键安装 / 扫描脚本 |
| `Photos_24.24070.23002.0_ZH-CN.appxbundle` | 已签名安装包（主包 + 简体中文语言包 + 缩放资源） |
| `PhotosLang.cer` | 安装包签名公钥证书 |
| `README.md` | 本说明 |

## 系统要求

- Windows 10 版本 2004（内部版本 19041）及以上，或 Windows 11
- 管理员权限（脚本会自动请求 UAC）
- 脚本使用 `-InstallAllResources`，语言包不依赖系统语言

## 使用方法

1. **下载整个文件夹**：脚本、`.appxbundle`、`.cer` 必须放在同一目录。
2. 右键 `Install-Photos-ZH-CN.ps1` → **使用 PowerShell 运行**。
   或在 PowerShell 中执行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1
   ```

3. 在 UAC 弹窗中点击“是”。
4. 等待完成，从开始菜单启动“照片”验证。

## 可选参数

| 参数 | 说明 |
| --- | --- |
| `-ScanOnly` | 只扫描已安装包、残留、无效文件关联与旧证书，不做任何修改 |
| `-Clean` | 安装后清理用户缓存、旧版残留目录、**旧签名证书**，并**自动修复无效图片文件关联**（不删除照片文件） |
| `-NoWait` | 结束后不等待按键，适合自动化 |

示例：

```powershell
# 安装并清理缓存
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -Clean

# 只扫描残留
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1 -ScanOnly
```

## 脚本做了什么

1. 停止 Photos 相关进程。
2. 卸载当前用户、所有用户以及系统预装的新版/旧版 Photos。
3. 将 `PhotosLang.cer` 导入本机 `TrustedPeople` 受信任存储。
4. 使用 `Add-AppxPackage -InstallAllResources` 安装经典版。
5. 扫描已安装包、系统预装、旧版开发目录、用户缓存、文件关联、旧证书等残留并输出报告。
6. **自动修复**指向已删除应用的无效图片文件关联（`.jpg` / `.png` / `.webp` 等），使其指向当前安装的经典版 Photos。
7. 使用 `-Clean` 时额外删除旧开发目录、用户缓存和旧签名证书。

### 关于文件关联修复

新版 Photos 被卸载后，`HKCU\...\FileExts\...\UserChoice` 里可能残留指向已不存在 `AppX*` ProgId 的关联，导致双击 `.jpg` / `.png` / `.webp` 打不开或反复弹“选择应用”。

脚本只会修复**指向已不存在 AppX ProgId** 的关联，不会改动你主动选择的其他看图软件。修复使用 Windows 官方的 UserChoice Hash 算法（参考 PS-SFTA，MIT 许可），无需手动改注册表。

## 恢复商店最新版

```powershell
winget install 9WZDNCRFJBH4
```

或打开 Microsoft Store 搜索“照片”重新安装。

## 常见问题

**会删除我的照片吗？**
不会。照片保存在“图片”文件夹，卸载/重装应用只影响应用本身与缓存。

**为什么要导入证书？**
经典版安装包由本项目自签名。Windows 安装 Appx 要求签名证书受信任，脚本会把**公钥证书**导入本机 `TrustedPeople`。证书仅用于验证安装包，不联网，不包含私钥。

**安装后被自动升级了？**
请在 Microsoft Store → 设置 → 关闭“应用更新”。Windows 系统更新也可能重装新版预装包，可用 `-ScanOnly` 检查。

**双击图片提示“选择应用”或打不开？**
这是新版卸载后留下的无效文件关联。运行脚本（安装后会自动修复），或加 `-Clean` 再执行一次即可。脚本只修复失效的 `AppX*` 关联，不影响你手动设置的其他看图应用。

**安装失败怎么办？**
查看 `%TEMP%\PhotosLegacy_ZH-CN_*.log`，或用 `-ScanOnly` 生成报告后提交 Issue。

**支持哪些架构？**
当前安装包为主包 x64，适用于绝大多数 Intel/AMD 电脑；ARM64 设备不适用。

## 免责声明

本项目与 Microsoft 无关。安装包来源于 Microsoft 官方旧版组件，仅供个人学习与兼容性用途。修改系统应用存在风险，请自行备份重要数据，作者不对任何损失负责。

---

## English summary

A one-click PowerShell installer that removes the new Microsoft Photos, installs the classic **24.24070.23002.0** (Simplified Chinese UI), scans for leftovers, and repairs invalid image file associations automatically.

**Requirements:** Windows 10 2004 (19041)+ / Windows 11, administrator rights.

**Usage:**

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1
```

Optional: `-ScanOnly`, `-Clean`, `-NoWait`. `-Clean` also removes old signing certificates and repairs invalid `.jpg/.png/.webp` associations.

**Restore the Store version:** `winget install 9WZDNCRFJBH4`

**Disclaimer:** Not affiliated with Microsoft. Use at your own risk. Your photo files are not affected.
