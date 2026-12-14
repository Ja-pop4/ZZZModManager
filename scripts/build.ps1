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
$Setup = Join-Path $Dist '绝区零MOD管理器-安装程序-v1.4.1.exe'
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
New-Item -ItemType Directory -Path (Join-Path $Stage 'xxmi') -Force | Out-Null
foreach ($f in $xxmiFiles) {
    Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $Stage 'xxmi') -Force
}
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
$expectCount = 32 + $rgcCount
if ($stageCount -ne $expectCount) { throw "安装载荷应为 $expectCount 个文件（含网页壳、RGC 扩展与离线资源），实际为 $stageCount 个。" }
$setupSize = (Get-Item -LiteralPath $Setup).Length
if ($setupSize -lt 150MB) { throw "安装包只有 $([math]::Round($setupSize/1MB,1)) MB，离线资源没打进去。" }
$hash = Get-FileHash -Algorithm MD5 -LiteralPath $Setup
Write-Host "构建完成：$Setup"
Write-Host "文件大小：$((Get-Item -LiteralPath $Setup).Length) 字节"
Write-Host "MD5：$($hash.Hash)"
