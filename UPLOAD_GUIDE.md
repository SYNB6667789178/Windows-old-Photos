# 上传与发布指南（给自己看）

本目录已经整理成可直接作为 GitHub 仓库根的结构：

```
Photos_24.24070.23002.0/
├─ .gitignore
├─ README.md              # 仓库首页
├─ RELEASE_NOTES.md       # Release 正文（复制到 GitHub Release）
├─ UPLOAD_GUIDE.md        # 本文件（可保留，也可删除）
├─ EN-US/
│  ├─ Install-Photos-EN-US.ps1
│  ├─ Photos_24.24070.23002.0_EN-US.appxbundle
│  ├─ PhotosLang.cer
│  └─ README.md
└─ ZH-CN/
   ├─ Install-Photos-ZH-CN.ps1
   ├─ Photos_24.24070.23002.0_ZH-CN.appxbundle
   ├─ PhotosLang.cer
   └─ README.md
```

> 私钥文件（`*.pfx`）**不在**本目录，已在 `.gitignore` 中再次排除，放心上传。

## 方式一：网页上传（最简单）

1. 在 GitHub 新建仓库，例如 `Photos-Legacy`，**不要**勾选 Add README。
2. 打开仓库页面 → **Add file → Upload files**。
3. 把本目录下的 `EN-US`、`ZH-CN` 两个文件夹，以及 `.gitignore`、`README.md`、`RELEASE_NOTES.md`、`UPLOAD_GUIDE.md` 一起拖进去。
   网页支持拖拽整个文件夹，会保留目录结构。
4. 填写提交信息，点 **Commit changes**。

## 方式二：Git 命令行

```powershell
cd "D:\fanzhongli\Photos_24.24070.23002.0"
git init
git config user.name "你的名字"
git config user.email "你的邮箱"
git add .
git commit -m "Photos 24.24070.23002.0 EN-US + ZH-CN with auto cleanup"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

> 本机用户目录含中文，如果 `git` 报 `.gitconfig` 路径错误，用仓库内 `git config user.name/user.email`（如上，不带 `--global`）即可。

## 发布 Release（发行版）

1. 仓库页面右侧 → **Releases → Draft a new release**。
2. **Choose a tag** 输入 `v24.24070.23002.0`，点 **Create new tag**。
3. **Release title**：
   `Microsoft Photos 经典版 24.24070.23002.0 (EN-US / ZH-CN)`
4. **Describe this release**：把本目录 `RELEASE_NOTES.md` 的内容整体粘贴进去。
5. **Attach binaries** 上传以下文件：
   - `EN-US/Photos_24.24070.23002.0_EN-US.appxbundle`
   - `ZH-CN/Photos_24.24070.23002.0_ZH-CN.appxbundle`
   - `EN-US/PhotosLang.cer`（两版证书相同，**只传一个**，避免同名冲突）
6. 点 **Publish release**。

> 以后更新脚本时：改完文件 → 提交 → 在同一个 tag 下新建一个 Release（如 `v24.24070.23002.1`），或在原 Release 里替换附件。GitHub 不允许直接覆盖同名附件，建议递增 tag。

## 上传前自检

- [ ] 目录里没有 `*.pfx` / `*.pvk` / `*.bak`
- [ ] `EN-US` 和 `ZH-CN` 下的脚本、bundle、cer、README 都在
- [ ] bundle 大小约 9 MB，低于网页单文件 25 MB / 仓库 100 MB 限制
- [ ] Release 附件里只放一个 `PhotosLang.cer`
