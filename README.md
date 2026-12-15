# 绝区零 MOD 管理器

一个基于 **PowerShell 5.1 + WebView2 网页界面 + C#** 的 Windows 桌面 MOD 管理器。支持浏览 GameBanana、下载并安装 MOD、启用 / 禁用、冲突检测、备份、壁纸引擎与外观调节。

## 功能

- 浏览 GameBanana 绝区零专区，按分区、年龄分级、关键词和排序筛选；点卡片查看介绍、文件与网页链接。
- 下载、解压并安装 ZIP / RAR / 7z 压缩包；也支持文件夹直接导入。
- **下载限速**：设置里可按 MB/s 设置 MOD 包下载上限，留空或 0 表示不限速；8–16 路并行分段共享同一个限速。
- 勾选启用或禁用 MOD，检测资源冲突；卸载前自动移入备份目录，可设置保留天数。
- **壁纸引擎**：读取 Wallpaper Engine 库，视频 / 图片 / 场景分类，点选即应用。
- **壁纸外观**：模糊、亮度、对比度、饱和度、适配、翻转、位移、缩放、透明度与暗化；视频壁纸可开关声音并调音量，实时预览并持久化。
- **一键部署 XXMI 完全离线**：安装包内自带 XXMI Launcher 便携版和 ZZMI 插件，安装位置可以自己选，断网也能一次装好，不再卡在连 GitHub。
- **游戏库 / 多游戏板块**：首屏是游戏库，绝区零进入现有完整 MOD 管理页面；其他游戏（我的世界、原神、星穹铁道、鸣潮等）可添加为板块，配置启动程序、参数、游戏目录和官网，一键启动。
- **在线浏览与下载多线路回退**：按「可用代理 → 宽带直连 → GameBanana 官方备用 API / 官方文件 CDN」顺序自动降级，界面会标明当前线路；全部在线线路失败时回退本地缓存并明确提示，安装前校验官方 MD5。
- 桌面快捷方式、Windows「安装的应用」条目和独立卸载程序。
- 卸载时默认保留配置，可选择同时删除程序目录内的配置和缓存；不会删除游戏 MOD 文件。

## 使用

1. 从 GitHub **Releases** 下载 `ZZZModManager-Setup-1.4.8.exe`。
2. 运行安装程序并按提示完成安装；覆盖安装会优先落回旧目录并保留设置。
3. 需要搭 mod 环境就点「更多功能 → 部署 XXMI」，离线包会本地解压，也可以选在线版下载最新版；安装位置可自选；之后在「设置」里确认 XXMI / ZZMI 的 Mods 目录。
4. 需要解压 RAR / 7z 时，请安装 [7-Zip](https://www.7-zip.org/)。
5. 壁纸引擎需要已安装 Steam 版 Wallpaper Engine 并订阅过壁纸；管理器会自动读取创意工坊目录。

详细操作见 [使用说明](docs/使用说明.md)。

## 运行环境

- Windows 10 / 11，64 位。
- Windows PowerShell 5.1 与 .NET Framework 4.x（系统自带）。
- Microsoft Edge WebView2 Runtime（Windows 11 自带；Win10 如缺失请安装 Evergreen Runtime）。
- XXMI Launcher / ZZMI：用于启动游戏和加载 MOD，不是本仓库的依赖源码。
- 7-Zip：可选，用于压缩包解压。

## 从源码构建

无需 Visual Studio，构建脚本直接调用 .NET Framework 自带的 `csc.exe`。

```powershell
# 首次克隆后，如果视频由 Git LFS 管理：
git lfs install
git lfs pull

# 在仓库根目录执行
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1
```

构建产物：

```text
dist\绝区零MOD管理器-安装程序-v1.4.8.exe
```

脚本会检查 PowerShell 语法与 UTF-8 BOM，编译网页外壳、启动器、卸载器和安装器，并核对全部安装载荷文件（含 `vendor/webview2/` 的 WebView2 依赖与 `assets/xxmi/` 的 4 个离线资源，含完整性清单 `xxmi.manifest.json`）。

## 仓库结构

```text
src\                 主程序、网页界面、C# 外壳、启动器、安装器、卸载器及清单
vendor\webview2\      WebView2 .NET 程序集与 x64 原生加载器
assets\              视频、图标和初始 MOD 目录元数据
scripts\build.ps1    一键构建脚本
templates\           便携启动模板
docs\                使用说明、素材说明和 GitHub 发布指南
```

`settings.json`、用户 MOD 元数据、日志、缓存、构建目录和安装包均不纳入版本控制。全新安装使用空的 `mods-catalog.json`；覆盖安装会保留用户已有文件。

## GitHub 大文件说明

`assets/bg-default.mp4` 超过 GitHub 普通 Git 单文件 100MB 限制，因此仓库配置了 Git LFS：

```text
*.mp4
*.webm
assets/xxmi/*.zip
```

请先安装 Git LFS，再提交这些资源。**安装 exe 不提交到源码仓库**，而是作为 GitHub Release 附件上传。完整步骤见 [GitHub 发布指南](docs/GITHUB发布.md)。

## 贡献

欢迎提交 Issue 或 Pull Request。请先在 Windows PowerShell 5.1 下运行构建脚本，并检查浏览页、已安装页、设置、三档窗口适配、安装和卸载流程。详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可证与素材

- 代码使用 [MIT License](LICENSE)。
- 视频、图标和游戏相关素材不自动适用 MIT，具体见 [素材与第三方说明](docs/ASSETS.md)。
- 本项目是非官方工具，与游戏开发商、GameBanana、XXMI、7-Zip 或 ffmpeg 项目无隶属关系。
