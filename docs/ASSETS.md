# 素材与第三方说明

## 代码与素材的许可范围

仓库根目录的 MIT License 适用于本项目源代码。除非文件另有明确说明，以下资源不因为与代码同仓库发布就自动采用 MIT：

- `assets/bg-default.mp4`：程序默认背景视频。
- `assets/setup-bg.mp4`：安装器背景视频。
- `assets/intro-opening.webm`：开场动画。
- `assets/zzz_mod_manager.ico`：应用图标。
- `assets/xxmi/` 下的 XXMI Launcher 便携包、ZZMI 插件包（GPL-3.0，第三方作品，见下文）。
- GameBanana 页面中的 MOD 名称、作者信息、封面和链接。
- 绝区零及相关游戏名称、角色名称、标志和美术资源。

发布者应在公开仓库前确认自己拥有这些资源的再分发权限。若无法确认，请替换为自制或许可明确的资源，并在本文件中注明来源和许可证。不要因为代码采用 MIT 就把第三方素材一并声明为 MIT。

## 第三方项目与商标

- **绝区零**：相关游戏及美术资源的权利归各自权利人所有。本项目为非官方工具。
- **GameBanana**：用于浏览和下载用户发布的 MOD。使用时请遵守网站条款及各个 MOD 作者的许可。
- **XXMI Launcher**：上游 `SpectrumQT/XXMI-Launcher`，GPL-3.0。本仓库 `assets/xxmi/XXMI-Launcher-Portable-v2.5.0.zip` 是其官方 Release 原包（61,136,855 字节，MD5 `059D3298EF72E8EABC1F2327D4CC4B87`），未做任何修改，仅用于让用户离线安装。GPL-3.0 要求分发时能获取对应源码，源码地址：<https://github.com/SpectrumQT/XXMI-Launcher>，许可全文见同仓库 `LICENSE`。
- **ZZMI 插件**：XXMI 生态里绝区零专用的模型导入器（3DMigoto 系，GPL-3.0）。本仓库 `assets/xxmi/ZZMI-Plugin-1.5.3.zip` 是官方渠道部署到本机的 1.5.3 版本文件（d3d11.dll、d3dcompiler_47.dll、d3dx.ini、Core 目录），去掉用户 MOD、着色器缓存和 ShaderFixes 后打包。上游与许可信息见 <https://github.com/SpectrumQT/XXMI-Launcher> 及其安装的 ZZMI 包。
- **3DMigoto**：ZZMI 的底层注入框架，GPL-3.0，<https://github.com/bo3b/3Dmigoto>。
- **Replace Google CDN（RGC）**：打开 GameBanana 时随包装载的浏览器扩展，版本 0.10.23，GPL-3.0，上游 <https://github.com/justjavac/ReplaceGoogleCDN>，许可全文见 `src/extensions/rgc/LICENSE`。它只在管理器专用的 Edge 配置里把 Google CDN 换成国内镜像，不读取、不上传用户数据，也不影响日常 Edge 配置。
- **webwallgl 3.2.0**：场景壁纸（Wallpaper Engine 的 scene 类型）的 WebGL 实时渲染核，MIT 许可（Copyright (c) 2026 oneincase &lt;462534624@qq.com&gt;）。本仓库 `src/webui/engine/webwallgl.global.min.js` 是上游 3.2.0 构建产物，未做任何修改，许可全文见同目录 `webwallgl.LICENSE.txt`；上游 <https://github.com/oneincase/webwallgl>。它只在本地解包 scene.pkg 并绘制到网页壳的画布里，不联网、不上传任何数据。
- **7-Zip**：可选解压工具，遵循其自身许可证。
- **ffmpeg**：可选视频处理工具，遵循其自身许可证；本仓库不附带 ffmpeg 二进制文件。
- **Microsoft YaHei UI / Noto Sans SC**：仅调用系统或用户机器已有字体，不在本仓库分发字体文件。

`assets/xxmi/` 里的两个压缩包和 `XXMI-Config-Template.json` 会随安装包一起装到程序目录，仅由「一键部署」读取，不会被修改。若你二次分发本项目或其安装包，请一并保留本节说明与上述许可信息。

`mods-catalog.json` 在开源仓库中为空数组，不包含维护者个人 MOD 目录或本机配置。
