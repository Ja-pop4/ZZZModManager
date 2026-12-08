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
$Setup = Join-Path $Dist '绝区零MOD管理器-安装程序.exe'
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

$commonRefs = @('/r:System.dll', '/r:System.Core.dll', '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll')
$icon = Join-Path $Assets 'zzz_mod_manager.ico'
$manifest = Join-Path $Src 'setup.manifest'

Invoke-Csc (@('/nologo', '/target:library', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage 'zzzhelpers.dll')") + $commonRefs + (Join-Path $Src 'helpers.cs'))

Invoke-Csc (@('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage '绝区零MOD管理器.exe')", "/win32icon:$icon") + $commonRefs + (Join-Path $Src 'launcher.cs'))

Invoke-Csc (@('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$(Join-Path $Stage '卸载绝区零MOD管理器.exe')", "/win32icon:$icon", "/win32manifest:$manifest",
    '/r:System.Management.dll') + $commonRefs + (Join-Path $Src 'uninstall.cs'))

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$fs = [IO.File]::Open($Payload, [IO.FileMode]::CreateNew)
try {
    $zip = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in (Get-ChildItem -LiteralPath $Stage -File | Sort-Object Name)) {
            $entry = $zip.CreateEntry($file.Name, [IO.Compression.CompressionLevel]::NoCompression)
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
$installerArgs += Join-Path $Src 'installer.cs'
Invoke-Csc $installerArgs

$stageCount = @(Get-ChildItem -LiteralPath $Stage -File).Count
if ($stageCount -ne 12) { throw "安装载荷应为 12 个文件，实际为 $stageCount 个。" }
$hash = Get-FileHash -Algorithm MD5 -LiteralPath $Setup
Write-Host "构建完成：$Setup"
Write-Host "文件大小：$((Get-Item -LiteralPath $Setup).Length) 字节"
Write-Host "MD5：$($hash.Hash)"
