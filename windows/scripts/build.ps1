# Builds the Snake app for Windows into build\Snake (a folder that runs
# by itself: .NET and the Windows App SDK are inside).
#
#   .\scripts\build.ps1 [-Arch x64|arm64] [-Helper <snaked.exe>] [-Wintun <wintun.dll>] [-Cli <snake.exe>] [-NoOpenVPN] [-Build <number>]
#
# With -Helper the folder also carries the helper, wintun.dll next to it
# (downloaded from wintun.net unless -Wintun gives one) and OpenVPN's
# signed installer in helper\openvpn\OpenVPN.msi, for the helper's
# OpenVPN server (scripts\get-openvpn.ps1; -NoOpenVPN leaves it out). With -Cli it
# carries the snake command for terminals (build\Snake\cli\snake.exe).
# -Build is the number of a published build (20270101.0331): only an app
# that has one updates itself.
param(
    [ValidateSet('x64', 'arm64')] [string] $Arch = 'x64',
    [string] $Helper = '',
    [string] $Wintun = '',
    [string] $Cli = '',
    [switch] $NoOpenVPN,
    [string] $Build = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'build\Snake'
$platform = if ($Arch -eq 'arm64') { 'ARM64' } else { 'x64' }

if (Test-Path $out) { Remove-Item -Recurse -Force $out }
# A build, not a publish: the build's folder is complete (it is a
# self-contained app) and holds Snake.pri, the app's compiled resources,
# which a publish to another folder left out.
dotnet build (Join-Path $root 'Snake\Snake.csproj') -c Release -r "win-$Arch" "-p:Platform=$platform" "-p:SnakeBuild=$Build"
if ($LASTEXITCODE -ne 0) { throw 'the build failed' }
$built = Join-Path $root "Snake\bin\$platform\Release\net10.0-windows10.0.19041.0\win-$Arch"
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item (Join-Path $built '*') $out -Recurse -Exclude 'publish'
if (-not (Test-Path (Join-Path $out 'Snake.pri'))) { throw 'the build has no Snake.pri' }

if ($Helper) {
    $dir = Join-Path $out 'helper'
    New-Item -ItemType Directory -Force $dir | Out-Null
    Copy-Item $Helper (Join-Path $dir 'snaked.exe')
    if ($Wintun) {
        Copy-Item $Wintun (Join-Path $dir 'wintun.dll')
    } else {
        $version = '0.14.1'
        $hash = '07C256185D6EE3652E09FA55C0B673E2624B565E02C4B9091C79CA7D2F24EF51'
        $zip = Join-Path $env:TEMP "wintun-$version.zip"
        Invoke-WebRequest "https://www.wintun.net/builds/wintun-$version.zip" -OutFile $zip
        if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $hash) { throw 'the wintun download is not the expected file' }
        $unpacked = Join-Path $env:TEMP "wintun-$version"
        if (Test-Path $unpacked) { Remove-Item -Recurse -Force $unpacked }
        Expand-Archive $zip $unpacked
        $folder = if ($Arch -eq 'arm64') { 'arm64' } else { 'amd64' }
        Copy-Item (Join-Path $unpacked "wintun\bin\$folder\wintun.dll") (Join-Path $dir 'wintun.dll')
    }
    $signature = Get-AuthenticodeSignature (Join-Path $dir 'wintun.dll')
    if ($signature.Status -ne 'Valid') { throw "wintun.dll is not signed: $($signature.Status)" }
    if (-not $NoOpenVPN) {
        & (Join-Path $PSScriptRoot 'get-openvpn.ps1') -Arch $Arch -Out (Join-Path $dir 'openvpn\OpenVPN.msi')
    }
}
# Not next to Snake.exe under the same name: Windows would start the
# app for "snake" typed in that folder. It gets a folder of its own.
if ($Cli) {
    $dir = Join-Path $out 'cli'
    New-Item -ItemType Directory -Force $dir | Out-Null
    Copy-Item $Cli (Join-Path $dir 'snake.exe')
}
Write-Host "built $out\Snake.exe"
