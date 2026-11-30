param([string]$Project = 'danentang-f803c', [switch]$Apply)
$ErrorActionPreference = 'Stop'
& npx --yes firebase-tools --version
if ($LASTEXITCODE -ne 0) { throw 'Khong tim thay Firebase CLI.' }
$cache = Join-Path $env:LOCALAPPDATA 'npm-cache/_npx'
$cli = Get-ChildItem -LiteralPath $cache -Directory | ForEach-Object {
  $candidate = Join-Path $_.FullName 'node_modules/firebase-tools'
  if (Test-Path -LiteralPath (Join-Path $candidate 'lib/auth.js')) { $candidate }
} | Select-Object -First 1
if (-not $cli) { throw 'Khong tim thay Firebase CLI.' }
$mode = if ($Apply) { '--apply' } else { '--dry-run' }
& node (Join-Path $PSScriptRoot 'organize-sync-data.cjs') $cli $Project $mode
if ($LASTEXITCODE -ne 0) { throw 'Kiem tra sap xep du lieu that bai.' }
