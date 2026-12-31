# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Checks the app's own service inside the MSIX package (protocol.md 6.7):
# the app, run inside its package, starts the service it brings as its
# child process, speaks to it over standard input and output, finds the
# in-app lock and no endpoint, and ends it. Run by hand after
# `buildkit :pipeline ci -- :release`, from this folder:
#
#   .\in_app_msix_check.ps1 [-Layout <the release's msix layout>]
#                           [-Signing <signing.properties>]
#
# It leaves the installed Tom Secrets Manager alone: it packs a copy of the
# release's layout under its own identity (TomSecretsManagerCheck, without
# the passkey plugin's COM server), signs it with the release's
# certificate (TSM_WINDOWS_SIGNING), installs it for this user, runs the
# app's self-check (`--check-service`) inside it over a scratch data
# directory with a demo bootstrap, and removes the package and the scratch
# folder again. Exit code 0 when every check holds.
param(
  [string]$Layout,
  [string]$Signing = $env:TSM_WINDOWS_SIGNING
)
$ErrorActionPreference = 'Stop'
$build = Split-Path -Parent $PSScriptRoot
if (-not $Layout) {
  $Layout = Get-ChildItem "$build\release\*\stage-windows-*\msix" -Directory |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Layout -or -not (Test-Path "$Layout\AppxManifest.xml")) {
  Write-Output 'No release layout: run buildkit :pipeline ci -- :release first, or pass -Layout.'
  exit 2
}
if (-not $Signing -or -not (Test-Path $Signing)) {
  Write-Output 'No signing properties: set TSM_WINDOWS_SIGNING or pass -Signing.'
  exit 2
}

# The signing properties (never printed).
$props = @{}
foreach ($line in Get-Content $Signing) {
  if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*)$') { $props[$Matches[1]] = $Matches[2].Trim() }
}

# The Windows SDK's newest makeappx and signtool.
function Find-SdkTool([string]$Name) {
  Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\$Name" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
$makeappx = Find-SdkTool 'makeappx.exe'
$signtool = Find-SdkTool 'signtool.exe'
if (-not $makeappx -or -not $signtool) {
  Write-Output 'The Windows SDK (makeappx, signtool) is not installed.'
  exit 2
}

$scratch = Join-Path ([IO.Path]::GetTempPath()) ("tsm-in-app-check-" + [Guid]::NewGuid().ToString('N'))
$checkLayout = Join-Path $scratch 'layout'
$data = Join-Path $scratch 'data'
New-Item -ItemType Directory -Force $data | Out-Null
$package = $null
try {
  # A copy of the layout under the check's identity, without the COM
  # server the installed app registers.
  Copy-Item -Recurse $Layout $checkLayout
  $manifest = Join-Path $checkLayout 'AppxManifest.xml'
  $xml = Get-Content -Raw $manifest
  $xml = $xml -replace 'Name="TomSecretsManager"', 'Name="TomSecretsManagerCheck"'
  $xml = $xml -replace '<DisplayName>Tom Secrets Manager</DisplayName>', '<DisplayName>Tom Secrets Manager (check)</DisplayName>'
  $xml = [regex]::Replace($xml, '(?s)\s*<Extensions>.*?</Extensions>', '')
  Set-Content -NoNewline -Encoding UTF8 $manifest $xml
  $msix = Join-Path $scratch 'check.msix'
  & $makeappx pack /o /d $checkLayout /p $msix | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "makeappx failed ($LASTEXITCODE)" }
  & $signtool sign /fd SHA256 /f $props['certificateFile'] /p $props['certificatePassword'] $msix | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "signtool failed ($LASTEXITCODE)" }
  Add-AppxPackage -Path $msix
  $package = Get-AppxPackage -Name 'TomSecretsManagerCheck'
  if (-not $package) { throw 'the check package did not install' }

  # A demo bootstrap: the service starts over it locked; nothing real.
  Set-Content -Encoding UTF8 (Join-Path $data 'bootstrap.yaml') @(
    "primary: file:$data\primary.kdbx",
    'device_key: keyfile',
    'identity_key: file',
    'host: in-app-check'
  )
  $app = Join-Path $package.InstallLocation 'tom_secrets_app.exe'
  Invoke-CommandInDesktopPackage -PackageFamilyName $package.PackageFamilyName `
    -AppId 'TomSecretsManager' -Command $app -Args "--check-service `"$data`""
  $resultFile = Join-Path $data 'check-service.json'
  for ($i = 0; $i -lt 120 -and -not (Test-Path $resultFile); $i++) { Start-Sleep -Milliseconds 500 }
  if (-not (Test-Path $resultFile)) { throw 'the app wrote no check result' }
  $raw = Get-Content -Raw $resultFile
  Write-Output $raw
  $result = $raw | ConvertFrom-Json
  $ok = $result.started -and $result.inApp -and $result.inAppLock -and
    ($result.endpoints.Count -eq 0) -and $result.stopped -and
    ($result.executable -like "$($package.InstallLocation)*")
  if ($ok) {
    Write-Output 'The app''s own service works inside the MSIX package.'
    exit 0
  }
  Write-Output 'The check failed: see the result above.'
  exit 1
} finally {
  if ($package) { Remove-AppxPackage -Package $package.PackageFullName }
  Remove-Item -Recurse -Force $scratch -ErrorAction SilentlyContinue
}
