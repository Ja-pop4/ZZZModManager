# XXMI 离线部署报「缺少 d3d11.dll」——杀软误报三分类与修复

适用版本：管理器 **v1.4.4** 及以后；内置离线包为 XXMI Launcher Portable **2.5.0** + ZZMI 插件 **1.5.3**。

## 一、现象

典型反馈（B 站评论区）：

> 什么杀毒都关了，从 1.4.3 管理器里下的 XXMI 说缺少文件启动不了。

管理器弹窗原文：

> XXMI Libraies 软件包已经被杀毒软件损坏。错误：XXMI 软件包缺少关键文件：`d3d11.dll`。

涉及路径：

- `%LOCALAPPDATA%\Programs\XXMI Launcher\Resources\Packages\XXMI`（便携包解压结果）
- `%LOCALAPPDATA%\Programs\XXMI Launcher\ZZMI\d3d11.dll`（ZZMI 插件包解压结果，实际报错的位置）

先明确一件事：**`d3d11.dll` 是 XXMI / ZZMI 自带的转发库，不是 Windows 系统 DirectX 文件。**
Windows 自己的 `d3d11.dll` 一直在 `C:\Windows\System32` 和 `C:\Windows\SysWOW64`，不需要装 DirectX 运行库，也**不要**从网上单独下载一个 DLL 丢进 XXMI 目录——版本对不上会让 XXMI 直接闪退，比缺文件更难查。

## 二、为什么「关了杀毒」还是缺文件

按发生概率排序，以下六种情况都会表现为「目录还在，但关键文件没了」：

1. **实时保护会自动重启**：Defender 的「篡改防护」会让实时保护在被关闭后几十秒内自己恢复；用户以为自己关掉了，实际解压那一刻又开着。
2. **受控文件夹访问**：`Documents`、`Desktop` 等受保护目录被拦截时，写入直接失败（不是隔离），表现为解压到一半中断。
3. **云保护/提交样本延迟生效**：第一次运行时文件先落地，几秒后特征到齐，再由后台扫描清掉——用户看到的是「装的时候都在，启动就没了」。
4. **启发式把 MINHOOK / 注入型 DLL 判成 HackTool**：XXMI/ZZMI 用 MinHook 和 `d3d11.dll` 代理做进程内渲染注入，这个组合在多数杀软的启发式规则里就是「注入器」，签名再干净也会被拦。
5. **下载缓存先被吃掉**：管理器内置的 zip 在解压前就被隔离，日志里通常是「解压失败」「0x8007000E」之类，而不是缺文件；这种情况重下也没用，必须加排除项。
6. **旧版管理器不校验**：1.4.3 及以前只判断「解压命令返回码」，杀软中途删文件时返回码仍然是 0，于是显示部署成功，直到 XXMI 启动才报缺文件——这是这次反馈里最常见的一条。

## 三、玩家侧怎么修（按顺序做）

### 1. 先把被删的文件找回来

1. 打开「Windows 安全中心 → 病毒和威胁防护 → 保护历史记录」。
2. 找到最近 24 小时内与 `XXMI`、`ZZMI`、`d3d11.dll`、`MinHook` 相关的记录。
3. 每条都点「操作 → 还原」，并选择「允许在设备上运行」。

### 2. 加排除项（关键一步，别只关实时保护）

「病毒和威胁防护 → 管理设置 → 排除项 → 添加或删除排除项」，把这几个**目录**加进去：

```
%LOCALAPPDATA%\Programs\XXMI Launcher
%LOCALAPPDATA%\Programs\XXMI Launcher\ZZMI
解压目录（管理器自带「打开所在文件夹」按钮）
下载目录（浏览器/管理器下载 zip 的位置）
```

再补一条**进程**排除：

```
%LOCALAPPDATA%\Programs\XXMI Launcher\Resources\Bin\XXMI Launcher.exe
```

装了火绒/360/腾讯管家时，同样在它们自己的「信任区」里加一遍；只在一个杀软里加白名单，另一个照样会删。

### 3. 用内置离线包重新部署

管理器 →「XXMI 启动器」→ 点「一键部署」。v1.4.4 的路径不再依赖网络：

1. 先校验内置 zip 的大小与 SHA-256；
2. 解压到临时 staging 目录，解完先核对关键文件清单；
3. 全部通过才合入正式目录，中途被杀软删文件会自动重试一次；
4. 仍然缺文件时，弹窗会直接写明是「被杀毒软件拦截」还是「内置离线包不完整」。

如果弹窗给的是「被杀毒软件拦截」，说明排除项还没生效（最容易被忽略的是受控文件夹访问），回到第 2 步；
如果给的是「内置离线包不完整」，说明安装包本身在下载途中被截断，**重新下载安装包**，别反复点部署。

### 4. 兜底

- 目录里已经半套文件时，先删掉 `%LOCALAPPDATA%\Programs\XXMI Launcher\ZZMI`（MOD 在 `ZZMI\Mods` 里，删之前先备份），再点一次「一键修复」。
- 把管理器整个目录加白名单后，**重装一遍管理器**再部署，避免旧版留下半套目录。
- 不要用「从别的机器拷贝 d3d11.dll」的办法，XXMI 自带的转发库与插件版本绑定。

## 四、管理器侧做了什么（v1.4.4）

### 1. 完整性基线

安装包随带 `xxmi\xxmi.manifest.json`，构建时按实际 zip 现算：

```json
{
  "schema": 1,
  "packages": [
    {
      "id": "portable",
      "kind": "xxmi-launcher",
      "file": "XXMI-Launcher-Portable-v2.5.0.zip",
      "version": "2.5.0",
      "size": 61136855,
      "sha256": "b519f223…30493",
      "required": ["Resources/Bin/XXMI Launcher.exe", "Resources/Bin/python313.dll"]
    },
    {
      "id": "plugin",
      "kind": "zzmi-plugin",
      "file": "ZZMI-Plugin-1.5.3.zip",
      "version": "1.5.3",
      "size": 3813086,
      "sha256": "d0a1bd56…3cb88f",
      "required": ["d3d11.dll", "d3dcompiler_47.dll", "d3dx.ini", "Core/ZZMI/help.ini"]
    }
  ]
}
```

`required` 是关键文件清单：**只要 `d3d11.dll` 不在包里，构建就会失败**，不会等到用户机器上才发现。

### 2. 部署流程改成「校验 → staging → 核对 → 合入」

| 阶段 | 失败码 | 含义 | 网页端处理 |
| --- | --- | --- | --- |
| 校验大小/哈希 | `ASSET_CORRUPT` | 内置 zip 被截断或被改写 | 提示「内置离线包不完整」，建议重新下载安装包 |
| 找离线包 | `ASSET_MISSING` | 安装包里根本没带离线资源（程序目录下的 `xxmi\` 被清空或打包漏拷） | 提示重新下载安装包 |
| 校验 key 文件 | `ASSET_MISSING_ENTRY` | 压缩包能打开，但清单要求的关键文件不在里面（缺 `d3d11.dll` 等） | 提示包被改写过，给还原 + 重下指引 |
| 文件存在但体积异常 | `ASSET_CORRUPT` | 包被截断成几十 KB（下载中断），也会走哈希校验失败 | 同上「内置离线包不完整」 |
| 解压 | `EXTRACT_FAILED` | 磁盘满、权限、7z 失败 | 提示检查磁盘/权限，可重试 |
| 解压后核对 | `AV_QUARANTINE` | 落地缺文件且找到 Defender 记录 | 直接给「还原 + 排除项」指引 |
| 解压后核对 | `MISSING_FILES` | 落地缺文件但没找到杀软记录 | 提示「一键修复」重解或换目录 |
| 其他 | `INSTALL_FAILED` | 配置写入、快捷方式等 | 显示原始异常 |

### 3. 安装器也校验一次

安装结束前按 `xxmi.manifest.json` 校验随包落地的两个 zip；不一致时状态栏直接写「内置 XXMI 离线包校验没通过（…）；打开管理器点『一键修复』即可补齐」，并记进 `zzzsetup.log`。

### 4. 界面

- 部署前：如果检测到 Defender 动过 XXMI 文件，先弹红框提示还原与加白名单；目录不完整时弹黄框并给「一键修复」按钮。
- 部署失败：按失败码分诊，主按钮固定是「一键修复」，不会只丢一句英文错误。

## 五、三分类判定：杀软 / 下载损坏 / 运行库缺失

| 判据 | 杀软拦截 | 下载/解压损坏 | 系统运行库缺失 |
| --- | --- | --- | --- |
| 管理器失败码 | `AV_QUARANTINE`，偶尔 `MISSING_FILES` | `ASSET_CORRUPT` / `ASSET_MISSING_ENTRY` | 部署成功但启动报 `0xc000007b`、`VCRUNTIME140.dll` 缺失 |
| 内置 zip 哈希 | 与清单一致 | **不一致** | 一致 |
| 解压后目录 | 只有个别 dll 消失，`d3dx.ini` 之类文本文件都在 | 整批文件缺失或 zip 打不开 | 目录完整 |
| 时间特征 | 装完十几秒内消失（后台扫描） | 每次结果都一样 | 首次启动就报错 |
| 系统证据 | `Get-MpThreatDetection` 有记录，Defender 事件 1116/1117 | 无 | 事件查看器无相关记录 |
| 系统 d3d11.dll | `C:\Windows\System32\d3d11.dll` 存在 | 存在 | 存在（缺的是 VC++ 运行库，不是 d3d11） |
| 处理 | 还原 + 加排除项 + 一键修复 | 重新下载安装包 | 装 VC++ 2015-2022 x64 运行库 |

一句话判别：**哈希对得上、目录缺文件、Defender 有记录 = 杀软；哈希对不上 = 包坏了；两样都对、但 XXMI 启动报 0xc000007b = 运行库。**

## 六、自己动手验证（PowerShell）

```powershell
$dir = "$env:LOCALAPPDATA\Programs\XXMI Launcher"
$man = Get-Content "$dir\xxmi\xxmi.manifest.json" -Raw | ConvertFrom-Json
foreach ($p in $man.packages) {
  $f = Join-Path "$dir\xxmi" $p.file
  if (-not (Test-Path $f)) { "$($p.file): 文件不存在"; continue }
  $h = (Get-FileHash $f -Algorithm SHA256).Hash.ToLower()
  "$($p.file): size=$((Get-Item $f).Length)/$($p.size) hashOk=$($h -eq $p.sha256)"
}
```

查 Defender 是否动过手：

```powershell
Get-MpThreatDetection | Where-Object { ($_.Resources -join ' ') -match 'xxmi|zzmi|d3d11' } |
  Select-Object InitialDetectionTime, ThreatID, Resources, ActionSuccess | Format-List
Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational'; Id=1116,1117} -MaxEvents 20 |
  Where-Object { $_.Message -match 'xxmi|zzmi|d3d11' } | Select-Object TimeCreated, Id, @{n='Msg';e={($_.Message -replace '\s+',' ').Substring(0,160)}}
```

看落地目录还缺什么：

```powershell
$zzmi = "$env:LOCALAPPDATA\Programs\XXMI Launcher\ZZMI"
foreach ($f in 'd3d11.dll','d3dcompiler_47.dll','d3dx.ini','Core\ZZMI\help.ini') {
  "$f : " + (Test-Path (Join-Path $zzmi $f))
}
```

预期结果：修复成功的机器上三条都是 `True`，且部署弹窗返回 `code = OK`。

## 七、回滚

- 排除项可以随时在「病毒和威胁防护 → 管理设置 → 排除项」里删除，不影响系统安全。
- 内置离线包是纯静态 zip，不联网、不写系统目录；部署只动 `%LOCALAPPDATA%\Programs\XXMI Launcher`，删掉该目录即可完全还原。
- MOD 位于 `ZZMI\Mods`，重新部署不会覆盖；卸载插件时管理器会把它们保留下来。

## 八、v1.4.5：部署面板秒开（2026-12-15）

**现象**：v1.4.4 点「更多功能 → 部署 XXMI」后要等一阵面板才出现，慢的机器像完全没反应；退回 v1.4.3 则秒开。

**原因**：v1.4.4 在 `xxmiInfo` 里同步调用了 `Get-XxmiDiagnostics`——每次打开面板都会计算 61MB 便携包的 SHA-256、检查 zip 内文件、查询 Defender 威胁检测与事件日志。管理器的界面桥单线程处理命令，这些查询期间面板不会弹出；前端 `xxmiInfo` 默认 20 秒超时，慢机器就会表现为无响应。v1.4.3 的 `xxmiInfo` 只读状态，所以正常。

**修复**：
- `xxmiInfo` 改为调用 `Get-XxmiDeployInfo`：只查 Launcher / ZZMI 是否存在、离线包是否存在且大小与清单一致、已安装时逐项 `Test-Path` 关键文件；不读哈希、不读 Defender、不解压。
- 新增 `xxmiDiag` 命令，仅当用户点面板里的「检查离线包与杀软记录」时执行完整校验；Defender 查询在带 3 秒超时的独立 runspace 里运行，超时返回「已跳过」，不影响部署。
- 未安装 XXMI 时 `treeOk` 返回 `true`，不再误报「安装目录缺少关键文件」；只有已安装且缺文件才显示黄色警告和「一键修复」。
- 点击后先提示「正在读取 XXMI 状态…」并防重复点击；读取失败直接提示原因，不弹空面板。

**验证**：
1. 打开管理器 → 更多功能 → 部署 XXMI：面板应在 1 秒内出现，`webui-bridge.log` 里 `cmd=xxmiInfo` 耗时小于 1000 ms（v1.4.4 实测约 1314 ms，慢机器更久）。
2. 点「检查离线包与杀软记录」：应在 6 秒内显示结果；成功时绿色「离线包校验通过」，损坏时显示失败码与说明。
3. 之前没装过 XXMI 的机器打开面板：不应出现「安装目录缺少关键文件」或「一键修复」。

**实测（2026-12-15，stage 构建）**：`cmd=xxmiInfo` 冷启动 654 ms、热态 8–55 ms（v1.4.4 旧路径 1314 ms）；点检查后 `cmd=xxmiDiag` 746 ms 返回绿色「离线包校验通过，安装目录关键文件齐全，未发现内置包损坏或文件缺失。」；部署 `cmd=xxmiInstall` 855 ms。

## 九、v1.4.4 自测记录（2026-12-14）

| 项 | 结果 |
| --- | --- |
| 构建 | `scripts\build.ps1` exit 0；产物 `绝区零MOD管理器-安装程序-v1.4.4.exe`，476,918,784 字节；SHA-256 `750FB7AD5892B7EE399BB04B43E83FC613F66511DDBA041DB091FF6BD452D8E1`；MD5 `2B80A22E38C41C51B7A33DDECF7B6BEC` |
| 清单哈希 | portable `b519f223c8fa…30493`，plugin `d0a1bd5609b9…cb88f`，与 assets 内 zip 实测一致 |
| 函数自测（10/10 PASS） | 两个包完整性 OK；截断 zip → `ASSET_CORRUPT`；zip 缺 `d3d11.dll` → `ASSET_MISSING_ENTRY`；解压插件后文件落地、`Test-XxmiTree` OK；删掉 `d3d11.dll` 后 tree 检出；截断包走 `Install-XxmiPackage` 抛 `ASSET_*`；`Split-XxmiError` 正常 |
| 安装器 `VerifyXxmi`（反射调用） | 干净安装 → 空串；截断 → `ZZMI-Plugin-1.5.3.zip 大小不符`；删除 → `… 缺失`；等长改写 → `… 校验值不符` |
| 端到端部署 `Install-XxmiOffline` | Launcher 与 ZZMI 落地、`d3d11.dll` 存在、无 `.xxmi-stage-*` 残留；二次运行幂等；截断插件 → `ASSET_CORRUPT`（内置离线包与发布校验值不一致）；目录里没有离线资源 → `ASSET_MISSING`（安装包里没有内置的 XXMI 离线资源） |
| 静默安装冒烟 | `--silent=临时目录` exit 0；落地 `ZZZModManager.ps1` 的 SHA-256 与源码一致；`xxmi.manifest.json` 与两个 zip 就位；webui 含 `xxmiInstall: 180000`；安装器自检返回空串。测试后注册表安装项与桌面快捷方式已还原到 `E:\绝区零MOD管理器`，临时目录已删除 |
