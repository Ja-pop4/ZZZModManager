# 绝区零 MOD 管理器 v1.2.0

## 本次更新

- **一键部署 XXMI 改成完全离线**：安装包内直接带 XXMI Launcher 2.5.0 便携版（约 58 MB）和 ZZMI 插件 1.5.3（约 3.6 MB），点一下本地解压，全程不访问 GitHub。
- 断网、没代理、GitHub 被墙的机器也能一次装好，不再卡在「正在连接 GitHub …」。
- 部署顺序：本地离线包 → 镜像 → 直连 GitHub，三级回退；本地包在就不走网络。
- **安装位置可自选**：部署面板新增「安装位置」输入框和「选择…」，客户可以把 XXMI 放到 E 盘等任意目录，不需要管理员权限；已检测到本机装过 XXMI 时自动锁定该位置，避免装出第二份。
- 部署后自动写入 XXMI 配置，把 ZZMI 标记为已部署，XXMI 打开就是 Launch，不会再弹 Install 去联网下载。
- 插件目录跟随 XXMI 现有配置（`importer_folder`），已有 MOD 库（如 `E:\zzmi\Mods`）不会被打乱。

## 安装

下载 `ZZZModManager-Setup-1.2.0.exe` 并运行。安装器会请求管理员权限，安装目录可在安装界面自行选择。

安装完成后：「一键装 XXMI」→「开始部署」，不需要开代理。

## 校验

- 文件大小：`205389824` 字节
- MD5：`37D2FB34C387BFAE53496CBBE72E9F72`

源码使用 MIT License；随包附带的 XXMI Launcher / ZZMI 遵循其自身的 GPL-3.0 许可，来源与说明见 `docs/ASSETS.md`。
