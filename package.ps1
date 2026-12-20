param(
    [string]$Target = 'x86_64-windows-gnu',
    [string]$Optimize = 'ReleaseSafe'
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
Set-Location $root

if (-not (Get-Command zig -ErrorAction SilentlyContinue)) {
    throw 'zig not found in PATH.'
}

$icon = Join-Path $root 'resources\icon.ico'
$rc = Join-Path $root 'resources\icon.rc'
if (-not (Test-Path $icon)) { throw "Missing icon: $icon" }
if (-not (Test-Path $rc)) { throw "Missing resource script: $rc" }

# Stop the previous build if it is still running, so zig-out can be overwritten.
Get-Process league-director -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 500

Write-Host "Building $Target ($Optimize)..."
& zig build "-Dtarget=$Target" "-Doptimize=$Optimize"
if ($LASTEXITCODE -ne 0) {
    throw "zig build failed with exit code $LASTEXITCODE"
}

$exe = Join-Path $root 'zig-out\bin\league-director.exe'
if (-not (Test-Path $exe)) { throw "Build output not found: $exe" }

$distRoot = Join-Path $root 'dist'
$distDir = Join-Path $distRoot 'LeagueDirector-Windows-x64'
$zipPath = Join-Path $distRoot 'LeagueDirector-Windows-x64.zip'

if (Test-Path $distDir) { Remove-Item $distDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

Copy-Item $exe (Join-Path $distDir 'league-director.exe') -Force
Copy-Item (Join-Path $root 'zig-out\bin\resources') (Join-Path $distDir 'resources') -Recurse -Force
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $distDir 'LICENSE') -Force
Copy-Item (Join-Path $root 'README.md') (Join-Path $distDir 'README.md') -Force

$docsDir = Join-Path $distDir 'docs'
New-Item -ItemType Directory -Force -Path $docsDir | Out-Null
if (Test-Path (Join-Path $root 'docs\screenshot.png')) {
    Copy-Item (Join-Path $root 'docs\screenshot.png') (Join-Path $docsDir 'screenshot.png') -Force
    Copy-Item (Join-Path $root 'docs\screenshot.png') (Join-Path $distDir 'screenshot.png') -Force
}

Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
Compress-Archive -Path $distDir -DestinationPath $zipPath -Force

Write-Host ''
Write-Host 'Package complete:'
Write-Host "  Directory: $distDir"
Write-Host "  Zip:       $zipPath"
Write-Host "  Binary:    $(Join-Path $distDir 'league-director.exe')"
