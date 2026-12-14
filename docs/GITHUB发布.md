# 发布到 GitHub

## 1. 创建空仓库

建议在 GitHub 新建名为 `ZZZModManager` 的公开仓库。不要预先添加 README、LICENSE 或 .gitignore，避免与本地文件冲突。

## 2. 安装 Git 和 Git LFS

默认背景视频约 133MB，超过 GitHub 普通 Git 的单文件 100MB 限制，不能直接用网页上传整个目录。安装：

- Git：https://git-scm.com/download/win
- Git LFS：https://git-lfs.com/

## 3. 首次提交

在本仓库根目录打开 PowerShell，把 `YOUR-GITHUB-NAME` 替换成你的 GitHub 用户名：

```powershell
git init
git lfs install
git add .
git status
git commit -m "Initial release v1.1.0"
git branch -M main
git remote add origin https://github.com/YOUR-GITHUB-NAME/ZZZModManager.git
git push -u origin main
```

推送后确认视频确实由 LFS 管理：

```powershell
git lfs ls-files
```

应看到 `assets/bg-default.mp4`、`assets/setup-bg.mp4` 和 `assets/intro-opening.webm`。

> 不要把安装 exe、settings.json、日志、缓存或个人 MOD 目录提交进仓库。`.gitignore` 已排除这些内容。

## 4. 创建 Release

1. 打开仓库的 **Releases → Draft a new release**。
2. 新建标签 `v1.1.0`，标题可写 `绝区零 MOD 管理器 v1.1.0`。
3. 将根目录的 `RELEASE-NOTES.md` 内容粘贴为发布说明。
4. 把 `dist\绝区零MOD管理器-安装程序-<版本>.exe` 作为附件上传，附件名填 `ZZZModManager-Setup-<版本>.exe`；GitHub 会把非 ASCII 附件名清洗成点号，Release 页统一使用 ASCII 文件名。不要打包进源码 ZIP。
5. 发布 Release。

GitHub 自动生成的 Source code ZIP / TAR.GZ 是源码归档；Windows 用户应下载你单独上传的 exe。

## 5. 后续更新

```powershell
# 修改源码后先验证
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1

# 确认变更再提交
git status
git add .
git commit -m "Describe your changes"
git push
```

构建结果位于 `dist\`，该目录已被忽略。发布新 Release 时，上传 `dist\绝区零MOD管理器-安装程序-<版本>.exe`，附件名用 `ZZZModManager-Setup-<版本>.exe`，并更新版本号和发布说明。

## 素材发布提醒

公开推送前请阅读 `docs/ASSETS.md`，确认背景视频、开场动画、图标等素材允许再分发。没有把握时，先替换为自制或许可明确的素材。
