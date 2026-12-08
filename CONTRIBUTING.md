# 贡献指南

## 开发环境

- Windows 10 / 11。
- Windows PowerShell 5.1。
- .NET Framework 4.x 自带的 C# 编译器。
- Git 与 Git LFS。

## 修改前

1. 为 Issue 或功能创建独立分支。
2. 不提交 `settings.json`、个人 MOD 目录、日志、缓存、安装包或构建目录。
3. 不在源码中写入个人绝对路径、账号、令牌或本机专用配置。
4. `ZZZModManager.ps1` 必须保存为 **UTF-8 BOM**，否则 Windows PowerShell 5.1 可能误读中文。

## 验证

在仓库根目录运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1
```

至少检查：

- 脚本语法错误为 0，构建成功。
- 浏览页和已安装页可启动。
- 设置可保存，1920×1080 / 2560×1440 / 3840×2160 可连续切换。
- 安装器可点击，桌面名称保持“绝区零mod管理器”。
- 覆盖安装保留已有 `mods-catalog.json`。
- 卸载器支持保留配置和删除配置两种模式，不删除游戏 MOD 文件。

## 提交

- 一个 Pull Request 尽量只处理一个主题。
- 说明修改原因、测试步骤和界面变化。
- 新增或替换素材时，在 `docs/ASSETS.md` 写明来源和许可证。
