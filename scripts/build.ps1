#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Src = Join-Path $Root 'src'
$Assets = Join-Path $Root 'assets'
$Templates = Join-Path $Root 'templates'
$Docs = Join-Path $Root 'docs'
$Build = Join-Path $Root 'build'
$Stage = Join-Path $Build 'stage'
$Dist = Join-Path $Root 'dist'
$Payload = Join-Path $Build 'payload.zip'
$Setup = Join-Path $Dist '绝区零MOD管理器-安装程序-v1.4.8.exe'
$Csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'

function Invoke-Csc([string[]]$Arguments) {
    & $Csc $Arguments
    if ($LASTEXITCODE -ne 0) { throw "C# 编译失败，退出码：$LASTEXITCODE" }
}

foreach ($p in @($Src, $Assets, $Templates, $Docs)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "缺少目录：$p" }
}
if (-not (Test-Path -LiteralPath $Csc)) { throw "未找到 .NET Framework C# 编译器：$Csc" }

# 主程序必须保持 UTF-8 BOM，Windows PowerShell 5.1 才能稳定识别中文。
$tokens = $null
$parseErrors = $null
$mainScript = Join-Path $Src 'ZZZModManager.ps1'
[void][System.Management.Automation.Language.Parser]::ParseFile($mainScript, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    $messages = $parseErrors | ForEach-Object { "第 $($_.Extent.StartLineNumber) 行：$($_.Message)" }
    throw ("主程序语法检查失败：`r`n" + ($messages -join "`r`n"))
}
$bom = [IO.File]::ReadAllBytes($mainScript)
if ($bom.Length -lt 3 -or $bom[0] -ne 239 -or $bom[1] -ne 187 -or $bom[2] -ne 191) {
    throw 'ZZZModManager.ps1 必须使用 UTF-8 BOM 编码。'
}

if (Test-Path -LiteralPath $Build) { Remove-Item -LiteralPath $Build -Recurse -Force }
New-Item -ItemType Directory -Path $Stage -Force | Out-Null
New-Item -ItemType Directory -Path $Dist -Force | Out-Null

Copy-Item -LiteralPath $mainScript -Destination $Stage -Force
foreach ($name in @('bg-default.mp4', 'intro-opening.webm', 'mods-catalog.json', 'zzz_mod_manager.ico')) {
    $path = Join-Path $Assets $name
    if (-not (Test-Path -LiteralPath $path)) { throw "缺少资源：$path" }
    Copy-Item -LiteralPath $path -Destination $Stage -Force
}
Copy-Item -LiteralPath (Join-Path $Docs '使用说明.md') -Destination $Stage -Force
Get-ChildItem -LiteralPath $Templates -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $Stage -Force
}

# 离线部署资源：XXMI Launcher 便携包 + ZZMI 插件包 + 配置模板，随安装包一起落地
$XxmiDir = Join-Path $Assets 'xxmi'
if (-not (Test-Path -LiteralPath $XxmiDir)) { throw "缺少离线资源目录：$XxmiDir" }
$xxmiFiles = @(Get-ChildItem -LiteralPath $XxmiDir -File)
if ($xxmiFiles.Count -lt 3) { throw "离线资源不完整：$XxmiDir 里应有便携包、插件包和配置模板。" }
$portable = $xxmiFiles | Where-Object { $_.Name -like 'XXMI-Launcher-Portable-*.zip' -and $_.Length -gt 20MB } | Select-Object -First 1
if (-not $portable) { throw "缺少 XXMI 便携包（需大于 20MB）：$XxmiDir" }
$plugin = $xxmiFiles | Where-Object { $_.Name -like 'ZZMI-Plugin-*.zip' -and $_.Length -gt 1MB } | Select-Object -First 1
if (-not $plugin) { throw "缺少 ZZMI 插件包（需大于 1MB）：$XxmiDir" }
$libsManifestFile = Get-Item -LiteralPath (Join-Path $XxmiDir 'Manifest.json') -ErrorAction SilentlyContinue
if (-not $libsManifestFile) { throw "缺少 XXMI 运行库清单 Manifest.json：$XxmiDir" }

# 完整性清单：按实际随包的 zip 现算 size / sha256，运行时用它区分「包损坏」与「被杀软隔离」
$xxmiManifest = Join-Path $XxmiDir 'xxmi.manifest.json'
$xxmiRequired = @{}
$xxmiComponents = $null
if (Test-Path -LiteralPath $xxmiManifest) {
    try {
        $oldManifest = Get-Content -LiteralPath $xxmiManifest -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($oldManifest.PSObject.Properties.Name -contains 'components' -and $oldManifest.components) {
            $xxmiComponents = $oldManifest.components
        }
        foreach ($p in @($oldManifest.packages)) {
            $xxmiRequired[[string]$p.id] = @($p.required | ForEach-Object { [string]$_ })
        }
    } catch {
        throw ("完整性清单无法解析：" + $xxmiManifest + "：" + $_.Exception.Message)
    }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$xxmiPackages = @()
foreach ($spec in @(
        [pscustomobject]@{ Id = 'portable'; Kind = 'xxmi-launcher'; Zip = $portable; Json = $null },
        [pscustomobject]@{ Id = 'plugin'; Kind = 'zzmi-plugin'; Zip = $plugin; Json = $null },
        [pscustomobject]@{ Id = 'libsmanifest'; Kind = 'json'; Zip = $libsManifestFile; Json = $true })) {
    $required = @($xxmiRequired[$spec.Id])
    $ver = ''
    if ($spec.Json) {
        # 官方 XXMI-Libs-Package 的 Manifest.json：不是压缩包，只校验 JSON 版本与 SHA-256
        try { $jm = Get-Content -LiteralPath $spec.Zip.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { throw ("Manifest.json 无法解析：" + $_.Exception.Message) }
        if ($spec.Zip.Name -match '(?i)v?(\d+(?:\.\d+){1,3})\.json$') { $ver = $Matches[1] }
        if (-not $ver) { if ($jm.version -match '(\d+(?:\.\d+){1,3})') { $ver = $Matches[1] } }
        foreach ($need in @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')) {
            $sigKeys = @($jm.signatures.PSObject.Properties.Name)
            if ($sigKeys -notcontains $need) { throw ("Manifest.json 缺少运行库签名：" + $need) }
        }
    } else {
        if ($required.Count -eq 0) { throw ("完整性清单缺少 " + $spec.Id + " 的 required 列表：" + $xxmiManifest) }
        $entries = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $zip = [IO.Compression.ZipFile]::OpenRead($spec.Zip.FullName)
        try {
            # 目录条目在 zip 里带结尾斜杠（Locale/Strings/），清单里写的是不带斜杠的路径
            foreach ($en in $zip.Entries) { [void]$entries.Add((([string]$en.FullName -replace '\\', '/').TrimEnd('/'))) }
        } finally { $zip.Dispose() }
        $missing = @()
        foreach ($r in $required) {
            $want = (([string]$r) -replace '\\', '/').TrimEnd('/')
            if (-not $entries.Contains($want)) { $missing += [string]$r }
        }
        if ($missing.Count -gt 0) {
            throw ("离线包 " + $spec.Zip.Name + " 缺少清单要求的关键文件：" + ($missing -join '、'))
        }
        if ($spec.Zip.Name -match '(?i)v?(\d+(?:\.\d+){1,3})\.zip$') { $ver = $Matches[1] }
        if ($spec.Id -eq 'portable') { $portableVer = $ver }
        if ($spec.Id -eq 'plugin') { $pluginVer = $ver }
    }
    $xxmiPackages += [pscustomobject]@{
        id       = $spec.Id
        kind     = $spec.Kind
        file     = $spec.Zip.Name
        version  = $ver
        size     = [long]$spec.Zip.Length
        sha256   = (Get-FileHash -LiteralPath $spec.Zip.FullName -Algorithm SHA256).Hash.ToLower()
        required = $required
    }
}
$libsManifestVer = [string](($xxmiPackages | Where-Object { $_.id -eq 'libsmanifest' } | Select-Object -First 1).version)
if ($xxmiComponents) {
    $compLauncher = [string]$xxmiComponents.launcher
    $compLibs = [string]$xxmiComponents.libs
    $compZzmi = [string]$xxmiComponents.zzmi
    if (-not $compLauncher -or -not $compLibs -or -not $compZzmi) { throw '完整性清单 components 必须包含 launcher、libs、zzmi 三个版本。' }
    if ($compLauncher -ne $portableVer) { throw ("完整性清单 components.launcher=" + $compLauncher + " 与便携包版本 " + $portableVer + " 不一致。") }
    if ($compZzmi -ne $pluginVer) { throw ("完整性清单 components.zzmi=" + $compZzmi + " 与插件包版本 " + $pluginVer + " 不一致。") }
    if ($compLibs -ne $libsManifestVer) { throw ("完整性清单 components.libs=" + $compLibs + " 与 Manifest.json 版本 " + $libsManifestVer + " 不一致。") }
}
$manifestFields = [ordered]@{
    schema      = 1
    generatedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
    note        = '内置离线包的完整性基线。sha256 与 size 由发布构建生成，运行时用于判断「下载/解压损坏」还是「杀软隔离」。'
}
if ($xxmiComponents) {
    $manifestFields.components = [pscustomobject]@{
        launcher = [string]$xxmiComponents.launcher
        libs     = [string]$xxmiComponents.libs
        zzmi     = [string]$xxmiComponents.zzmi
    }
}
$manifestFields.packages = $xxmiPackages
$xxmiManifestObject = [pscustomobject]$manifestFields
[IO.File]::WriteAllText($xxmiManifest, ($xxmiManifestObject | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
Write-Host ("完整性清单：{0}（{1} / {2}）" -f $xxmiManifest, $xxmiPackages[0].sha256.Substring(0, 12), $xxmiPackages[1].sha256.Substring(0, 12))

New-Item -ItemType Directory -Path (Join-Path $Stage 'xxmi') -Force | Out-Null
foreach ($f in $xxmiFiles) {
    Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $Stage 'xxmi') -Force
}
if (-not (Test-Path -LiteralPath (Join-Path $Stage 'xxmi\xxmi.manifest.json'))) { throw '离线资源缺少完整性清单 xxmi.manifest.json。' }
Write-Host ("离线资源：{0}（{1:N0} MB）+ {2}（{3:N1} MB）" -f $portable.Name, ($portable.Length / 1MB), $plugin.Name, ($plugin.Length / 1MB))

# 一条龙安装包：随管理器内置，点击头像面板即可打开安装向导，无需代理下载
$OdDir = Join-Path $Assets 'onedragon'
$OdInstaller = Join-Path $OdDir 'OneDragon-Installer.exe'
if (-not (Test-Path -LiteralPath $OdInstaller)) { throw "缺少一条龙内置安装包：$OdInstaller" }
if ((Get-Item -LiteralPath $OdInstaller).Length -lt 90MB) { throw "一条龙内置安装包不完整：$OdInstaller" }
New-Item -ItemType Directory -Path (Join-Path $Stage 'onedragon') -Force | Out-Null
Copy-Item -LiteralPath $OdInstaller -Destination (Join-Path $Stage 'onedragon\OneDragon-Installer.exe') -Force
Write-Host ("一条龙内置安装包：{0:N1} MB" -f ((Get-Item -LiteralPath $OdInstaller).Length / 1MB))

$WebViewDir = Join-Path $Root 'vendor\webview2'
$webviewCore = Join-Path $WebViewDir 'Microsoft.Web.WebView2.Core.dll'
$webviewForms = Join-Path $WebViewDir 'Microsoft.Web.WebView2.WinForms.dll'
$webviewLoader = Join-Path $WebViewDir 'WebView2Loader.dll'
foreach ($p in @($webviewCore, $webviewForms, $webviewLoader)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "缺少 WebView2 依赖：$p" }
}
$webui = Join-Path $Src 'webui\index.html'
if (-not (Test-Path -LiteralPath $webui)) { throw "缺少网页界面：$webui" }

$commonRefs = @('/r:System.dll', '/r:System.Core.dll', '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll')
$icon = Join-Path $Assets 'zzz_mod_manager.ico'
$manifest = Join-Path $Src 'setup.manifest'

Invoke-Csc (@('/nologo', '/target:library', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage 'zzzhelpers.dll')") + $commonRefs + @(
    (Join-Path $Src 'helpers.cs'), (Join-Path $Src 'modern-folder-dialog.cs')
))

Invoke-Csc (@('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage '绝区零MOD管理器.exe')", "/win32icon:$icon") + $commonRefs + (Join-Path $Src 'launcher.cs'))

# WebView2 网页外壳（64 位）与它的 .NET / 原生加载器
Invoke-Csc (@('/nologo', '/target:winexe', '/optimize+', '/platform:x64',
    "/out:$(Join-Path $Stage 'ZzzWebShell.exe')", "/win32icon:$icon") + $commonRefs + @(
    '/r:System.Web.Extensions.dll',
    '/r:System.Net.Http.dll',
    "/r:$webviewCore",
    "/r:$webviewForms",
    (Join-Path $Src 'webshell.cs'),
    (Join-Path $Src 'modern-folder-dialog.cs')
))
foreach ($dep in @($webviewCore, $webviewForms, $webviewLoader)) {
    Copy-Item -LiteralPath $dep -Destination $Stage -Force
}
New-Item -ItemType Directory -Path (Join-Path $Stage 'webui') -Force | Out-Null
Copy-Item -LiteralPath $webui -Destination (Join-Path $Stage 'webui\index.html') -Force
$webIcon = Join-Path $Src 'webui\app-icon.png'
if (-not (Test-Path -LiteralPath $webIcon)) { throw "缺少网页图标：$webIcon" }
Copy-Item -LiteralPath $webIcon -Destination (Join-Path $Stage 'webui\app-icon.png') -Force
$odIcon = Join-Path $Src 'webui\onedragon-icon.png'
if (-not (Test-Path -LiteralPath $odIcon)) { throw "缺少一条龙图标：$odIcon" }
Copy-Item -LiteralPath $odIcon -Destination (Join-Path $Stage 'webui\onedragon-icon.png') -Force
$animDir = Join-Path $Src 'webui\animations'
if (-not (Test-Path -LiteralPath $animDir)) { throw "缺少启动动画目录：$animDir" }
New-Item -ItemType Directory -Path (Join-Path $Stage 'webui\animations') -Force | Out-Null
Get-ChildItem -LiteralPath $animDir -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Stage 'webui\animations') -Force
}

# 场景实时渲染（4K 场景壁纸）：scene-bg.js 与 webwallgl 渲染核
$sceneBg = Join-Path $Src 'webui\scene-bg.js'
if (-not (Test-Path -LiteralPath $sceneBg)) { throw "缺少场景壁纸加载器：$sceneBg" }
Copy-Item -LiteralPath $sceneBg -Destination (Join-Path $Stage 'webui\scene-bg.js') -Force
$engineDir = Join-Path $Src 'webui\engine'
if (-not (Test-Path -LiteralPath $engineDir)) { throw "缺少场景渲染引擎目录：$engineDir" }
New-Item -ItemType Directory -Path (Join-Path $Stage 'webui\engine') -Force | Out-Null
Get-ChildItem -LiteralPath $engineDir -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Stage 'webui\engine') -Force
}
$engineJs = Join-Path $Stage 'webui\engine\webwallgl.global.min.js'
if (-not (Test-Path -LiteralPath $engineJs)) { throw "缺少场景渲染引擎：$engineJs" }

# 创意工坊直连下载组件：DepotDownloader（含许可证）
$ToolsDir = Join-Path $Src 'tools'
if (Test-Path -LiteralPath $ToolsDir) {
    New-Item -ItemType Directory -Path (Join-Path $Stage 'tools') -Force | Out-Null
    Get-ChildItem -LiteralPath $ToolsDir -File | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Stage 'tools') -Force
    }
    $depot = Join-Path $Stage 'tools\DepotDownloader.exe'
    if (-not (Test-Path -LiteralPath $depot)) { throw "缺少创意工坊直连组件：$depot" }
}

# 随包 RGC 扩展：打开 GameBanana 时用独立 Edge 配置通过命令行加载（不依赖扩展页的开发者模式开关）
$RgcDir = Join-Path $Src 'extensions\rgc'
if (-not (Test-Path -LiteralPath (Join-Path $RgcDir 'manifest.json'))) { throw "缺少随包 RGC 扩展：$RgcDir" }
$StageExt = Join-Path $Stage 'extensions'
New-Item -ItemType Directory -Path $StageExt -Force | Out-Null
Copy-Item -LiteralPath $RgcDir -Destination $StageExt -Recurse -Force
$rgcCount = @(Get-ChildItem -LiteralPath (Join-Path $StageExt 'rgc') -Recurse -File).Count
if ($rgcCount -lt 20) { throw "随包 RGC 扩展文件不完整：只有 $rgcCount 个文件。" }
Write-Host ("随包 RGC 扩展：{0} 个文件" -f $rgcCount)

Invoke-Csc (@('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage '卸载绝区零MOD管理器.exe')", "/win32icon:$icon", "/win32manifest:$manifest",
    '/r:System.Management.dll') + $commonRefs + (Join-Path $Src 'uninstall.cs'))

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$fs = [IO.File]::Open($Payload, [IO.FileMode]::CreateNew)
try {
    $zip = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $stagePrefix = $Stage.TrimEnd('\') + '\'
        foreach ($file in (Get-ChildItem -LiteralPath $Stage -Recurse -File | Sort-Object FullName)) {
            $rel = $file.FullName.Substring($stagePrefix.Length).Replace('\', '/')
            $entry = $zip.CreateEntry($rel, [IO.Compression.CompressionLevel]::NoCompression)
            $stream = $entry.Open()
            try {
                $bytes = [IO.File]::ReadAllBytes($file.FullName)
                $stream.Write($bytes, 0, $bytes.Length)
            } finally { $stream.Dispose() }
        }
    } finally { $zip.Dispose() }
} finally { $fs.Dispose() }

$gac = Join-Path $env:WINDIR 'Microsoft.NET\assembly'
$wpfRefs = @(
    (Join-Path $gac 'GAC_MSIL\PresentationFramework\v4.0_4.0.0.0__31bf3856ad364e35\PresentationFramework.dll'),
    (Join-Path $gac 'GAC_64\PresentationCore\v4.0_4.0.0.0__31bf3856ad364e35\PresentationCore.dll'),
    (Join-Path $gac 'GAC_MSIL\WindowsBase\v4.0_4.0.0.0__31bf3856ad364e35\WindowsBase.dll'),
    (Join-Path $gac 'GAC_MSIL\System.Xaml\v4.0_4.0.0.0__b77a5c561934e089\System.Xaml.dll')
)
foreach ($ref in $wpfRefs) { if (-not (Test-Path -LiteralPath $ref)) { throw "缺少 WPF 引用：$ref" } }

$setupBg = Join-Path $Assets 'setup-bg.mp4'
if (-not (Test-Path -LiteralPath $setupBg)) { throw "缺少安装器背景：$setupBg" }
$installerArgs = @('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$Setup", "/win32icon:$icon", "/win32manifest:$manifest",
    "/resource:$Payload,payload.zip", "/resource:$setupBg,setup-bg.mp4", "/resource:$icon,app.ico",
    '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll') + $commonRefs
$installerArgs += $wpfRefs | ForEach-Object { "/r:$_" }
$installerArgs += Join-Path $Src 'modern-folder-dialog.cs'
$installerArgs += Join-Path $Src 'installer.cs'
Invoke-Csc $installerArgs

$stageCount = @(Get-ChildItem -LiteralPath $Stage -Recurse -File).Count
$expectCount = 29 + $xxmiFiles.Count + $rgcCount
if ($stageCount -ne $expectCount) { throw "安装载荷应为 $expectCount 个文件（含网页壳、RGC 扩展与离线资源），实际为 $stageCount 个。" }
$setupSize = (Get-Item -LiteralPath $Setup).Length
if ($setupSize -lt 150MB) { throw "安装包只有 $([math]::Round($setupSize/1MB,1)) MB，离线资源没打进去。" }
$hash = Get-FileHash -Algorithm MD5 -LiteralPath $Setup
Write-Host "构建完成：$Setup"
Write-Host "文件大小：$((Get-Item -LiteralPath $Setup).Length) 字节"
Write-Host "MD5：$($hash.Hash)"
