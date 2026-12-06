# Release v24.24070.23002.0

## Microsoft Photos 经典版 24.24070.23002.0（EN-US / ZH-CN）

让 Windows 回到经典版“照片”。一键卸载新版、安装经典版、扫描残留，并自动修复图片文件关联。

### 下载

| 版本 | 文件 |
| --- | --- |
| 简体中文 | `Photos_24.24070.23002.0_ZH-CN.appxbundle` |
| English | `Photos_24.24070.23002.0_EN-US.appxbundle` |
| 签名公钥证书（两版通用） | `PhotosLang.cer` |

两个 `.appxbundle` 与 `PhotosLang.cer` 必须与对应目录里的 `Install-Photos-*.ps1` 放在同一目录。

### 安装

```powershell
# 简体中文版
powershell -ExecutionPolicy Bypass -File .\Install-Photos-ZH-CN.ps1

# 英文版
powershell -ExecutionPolicy Bypass -File .\Install-Photos-EN-US.ps1
```

脚本会自动请求管理员权限，然后：卸载新版 → 导入证书 → 安装经典版 → 扫描残留 → 修复无效文件关联。

### 本次更新

- 新增：自动检测并修复指向已删除应用的无效图片文件关联（`.jpg` / `.png` / `.webp` 等）
- 新增：`-Clean` 自动删除旧签名证书
- 新增：`-Clean` 自动修复无效关联，清理用户缓存和旧开发目录
- 改进：残留扫描现在会报告无效文件关联与旧证书
- 英文版脚本改为全英文提示

### 参数

| 参数 | 说明 |
| --- | --- |
| `-ScanOnly` | 只扫描，不做任何修改 |
| `-Clean` | 清理缓存 / 旧目录 / 旧证书，并修复无效关联 |
| `-NoWait` | 结束后不等待按键 |

### 注意

- 安装后请在 **Microsoft Store → 设置 → 关闭“应用更新”**，避免被升级回新版。
- 本项目与 Microsoft 无关；安装包来源于官方旧版组件，仅供个人学习与兼容性用途。
- 不会删除你的照片文件。
