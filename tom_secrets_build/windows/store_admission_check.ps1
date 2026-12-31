# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Checks, before the Microsoft Store certifies it, that the service admits
# the app under the Store's package family name
# (PeterKyaw.TomSecretsManager_9gpmp480srycc). Run by hand after
# `buildkit :pipeline ci -- :release` and `buildkit :pipeline ci -- :store`, from this folder, in an elevated
# Windows PowerShell (it trusts a certificate for the machine):
#
#   .\store_admission_check.ps1 [-Store <the store .msix>] [-Work <scratch>]
#
# The Store signs the package itself, so the check signs a copy with a
# throwaway certificate whose subject is the Store's publisher: the copy
# installs with the Store's exact package family name. Then, over a scratch
# data directory with a demo bootstrap (nothing real):
#
#   1. the manifest: identity, publisher, runFullTrust, the passkey
#      plugin's COM server;
#   2. `tsm install --no-login` from the package's tsm\bin into a scratch
#      install folder: install.json names the app and that tsm;
#   3. the app, run inside its package (`--check-installed-service`),
#      starts the installed service and is admitted as its admin; the
#      service runs from the install folder, in no job;
#   4. the passkey plugin in the package's tsm\bin is admitted
#      (`--check-service`), a copy of it elsewhere is refused;
#   5. a copy with a raised version installed over it (a Store update): the
#      service kept running, the updated app is admitted with the admin key
#      the first one kept, and so is the updated plugin.
#
# Then it stops that service, removes the package, the certificate and the
# scratch folder, and any Credential Manager entry the check added. It never
# touches another package, the user's data or start at login: it refuses to
# run when the Store's package is installed (a real Store install).
# Prints PASS / FAIL lines; exits 1 on a FAIL.
param(
  [string]$Store,
  [string]$Work = (Join-Path ([IO.Path]::GetTempPath()) ("tsm-store-check-" + [Guid]::NewGuid().ToString('N')))
)
# Native tools write their progress to standard error: every step is checked.
$ErrorActionPreference = 'Continue'
$script:pass = 0
$script:fail = 0
function Ok([string]$what) { "PASS: $what"; $script:pass++ }
function Bad([string]$what) { "FAIL: $what"; $script:fail++ }
function Check([string]$what, [bool]$good, [string]$detail = '') {
  if ($good) { Ok $what } else { Bad "$what $detail".Trim() }
}

$identityName = 'PeterKyaw.TomSecretsManager'
$publisher = 'CN=4421D297-1007-4750-8443-0D40DFCB06EF'
$familyName = 'PeterKyaw.TomSecretsManager_9gpmp480srycc'

$build = Split-Path -Parent $PSScriptRoot
if (-not $Store) {
  $Store = Get-ChildItem "$build\release\*\store\*.msix" -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Store -or -not (Test-Path $Store)) {
  'No store package: run buildkit :pipeline ci -- :release and buildkit :pipeline ci -- :store first, or pass -Store.'
  exit 2
}
$admin = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { 'Run it in an elevated PowerShell.'; exit 2 }
if (Get-AppxPackage -Name $identityName) {
  "The Store's package $identityName is installed: the check never replaces it; run it elsewhere."
  exit 2
}
function Find-SdkTool([string]$Name) {
  Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\$Name" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
$makeappx = Find-SdkTool 'makeappx.exe'
$signtool = Find-SdkTool 'signtool.exe'
if (-not $makeappx -or -not $signtool) { 'The Windows SDK (makeappx, signtool) is not installed.'; exit 2 }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TsmStoreCheckJob {
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool result);
  [DllImport("kernel32.dll")]
  static extern bool CloseHandle(IntPtr handle);
  // 1: in a job, 0: in none, -1: unreadable.
  public static int InJob(int pid) {
    IntPtr h = OpenProcess(0x1000, false, pid);
    if (h == IntPtr.Zero) return -1;
    try {
      bool inJob;
      if (!IsProcessInJob(h, IntPtr.Zero, out inJob)) return -1;
      return inJob ? 1 : 0;
    } finally { CloseHandle(h); }
  }
}
'@

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
function Get-RunValues { (Get-Item $runKey).Property -join ',' }
function Get-Credentials {
  cmdkey /list | Where-Object { $_ -match '^\s*(Target|Ziel):' } |
    ForEach-Object { ($_ -split ':', 2)[1].Trim() }
}
$runBefore = Get-RunValues
$credentialsBefore = @(Get-Credentials)

$data = Join-Path $Work 'data'
$installDir = Join-Path $data 'install'
$cert = $null
$trusted = $null
$package = $null
$servicePid = $null
try {
  New-Item -ItemType Directory -Force $data | Out-Null

  # ── 1. the manifest ─────────────────────────────────────────────────────
  "== the store package $Store"
  $layout = Join-Path $Work 'layout'
  & $makeappx unpack /o /p $Store /d $layout | Out-Null
  Check 'makeappx unpacks the store package' ($LASTEXITCODE -eq 0)
  [xml]$manifest = Get-Content -Raw (Join-Path $layout 'AppxManifest.xml')
  $identity = $manifest.Package.Identity
  Check "identity $identityName" ($identity.Name -eq $identityName) $identity.Name
  Check "publisher $publisher" ($identity.Publisher -eq $publisher) $identity.Publisher
  Check 'publisher display name Peter Kyaw' ($manifest.Package.Properties.PublisherDisplayName -eq 'Peter Kyaw')
  Check 'the fourth version number is 0' ($identity.Version -match '^\d+\.\d+\.\d+\.0$') $identity.Version
  $raw = Get-Content -Raw (Join-Path $layout 'AppxManifest.xml')
  Check 'runFullTrust' ($raw -match 'Name="runFullTrust"')
  Check 'the passkey plugin''s COM server (tsm\bin\tsm-passkey-plugin.exe)' (
    $raw -match 'com:ExeServer[^>]*Executable="tsm\\bin\\tsm-passkey-plugin\.exe"')
  Check 'unsigned (the Store signs it)' (-not (Test-Path (Join-Path $layout 'AppxSignature.p7x')))

  # ── a throwaway certificate with the Store's publisher ──────────────────
  # In the machine's store: its key is the machine's, which an elevated
  # session reaches even over key-based SSH (no DPAPI user key there).
  $cert = New-SelfSignedCertificate -Type Custom -Subject $publisher `
    -FriendlyName 'Tom Secrets Manager store admission check (throwaway)' `
    -KeyUsage DigitalSignature -CertStoreLocation 'Cert:\LocalMachine\My' `
    -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
  $cer = Join-Path $Work 'check.cer'
  Export-Certificate -Cert $cert -FilePath $cer | Out-Null
  $trusted = Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\TrustedPeople'
  Check 'a throwaway certificate of the Store''s publisher, trusted for the check' ($null -ne $trusted)

  # Two signed copies: the store package as built, and one version higher.
  function New-SignedCopy([string]$name, [string]$version) {
    $dir = Join-Path $Work $name
    Copy-Item -Recurse $layout $dir
    Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $dir 'AppxBlockMap.xml'),
      (Join-Path $dir '[Content_Types].xml'), (Join-Path $dir 'AppxSignature.p7x')
    $file = Join-Path $dir 'AppxManifest.xml'
    $text = Get-Content -Raw $file
    $text = $text -replace "(<Identity[^>]*Version=)`"[^`"]*`"", "`$1`"$version`""
    Set-Content -NoNewline -Encoding UTF8 $file $text
    $msix = Join-Path $Work "$name.msix"
    & $makeappx pack /o /d $dir /p $msix | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "makeappx pack $name failed ($LASTEXITCODE)" }
    & $signtool sign /fd SHA256 /sm /s My /sha1 $cert.Thumbprint $msix | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "signtool $name failed ($LASTEXITCODE)" }
    $msix
  }
  $v = [version]$identity.Version
  $raised = "$($v.Major).$($v.Minor).$($v.Build + 1).0"
  $first = New-SignedCopy 'first' $identity.Version
  $update = New-SignedCopy 'update' $raised

  Add-AppxPackage -Path $first
  $package = Get-AppxPackage -Name $identityName
  Check "the copy installs as $familyName" (
    $package -and $package.PackageFamilyName -eq $familyName) "$($package.PackageFamilyName)"
  if (-not $package) { throw 'the copy did not install' }
  $location = $package.InstallLocation
  $app = Join-Path $location 'tom_secrets_app.exe'
  $tsm = Join-Path $location 'tsm\bin\tsm.exe'
  $plugin = Join-Path $location 'tsm\bin\tsm-passkey-plugin.exe'

  # A demo bootstrap: the service starts over it locked; nothing real.
  Set-Content -Encoding UTF8 (Join-Path $data 'bootstrap.yaml') @(
    "primary: file:$data\primary.kdbx",
    'device_key: keyfile',
    'identity_key: file',
    'host: store-check'
  )
  $env:TSM_DATA_DIR = $data
  $env:TSM_RUNTIME_DIR = Join-Path $data 'run'
  $env:TSM_CONFIG_DIR = Join-Path $data 'config'
  $env:TSM_INSTALL_DIR = $installDir

  # A command line run inside the package, as Windows runs the package's
  # programs (they are not started by their path from outside it), with
  # the check's environment: its output and exit code.
  function Invoke-InPackage([string]$line) {
    $tag = [Guid]::NewGuid().ToString('N')
    $o = Join-Path $Work "$tag.out"
    $code = Join-Path $Work "$tag.code"
    $set = (('TSM_DATA_DIR', 'TSM_RUNTIME_DIR', 'TSM_CONFIG_DIR', 'TSM_INSTALL_DIR') |
      ForEach-Object { "set `"$_=$((Get-Item "Env:$_").Value)`"" }) -join ' & '
    $pkg = Get-AppxPackage -Name $identityName
    Invoke-CommandInDesktopPackage -PackageFamilyName $pkg.PackageFamilyName `
      -AppId 'TomSecretsManager' -Command "$env:SystemRoot\System32\cmd.exe" `
      -Args "/d /s /c `"$set & $line > `"$o`" 2>&1 & call echo %^ERRORLEVEL% > `"$code`"`""
    for ($i = 0; $i -lt 240 -and -not (Test-Path $code); $i++) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Milliseconds 300
    [pscustomobject]@{
      code = if (Test-Path $code) { [int]((Get-Content -Raw $code).Trim()) } else { -1 }
      text = (Get-Content -Raw $o -ErrorAction SilentlyContinue | Out-String).Trim()
    }
  }

  # ── 2. tsm install from the package ─────────────────────────────────────
  "== tsm install from $tsm"
  $ti = Invoke-InPackage "`"$tsm`" install --app `"$app`" --no-login"
  Check 'tsm install --no-login from the package''s tsm\bin' ($ti.code -eq 0) "$($ti.code) $($ti.text)"
  if ($ti.text) { $ti.text }
  $record = Get-Content -Raw (Join-Path $installDir 'install.json') | ConvertFrom-Json
  Check 'install.json names the app in its package' ($record.apps -contains $app) ($record.apps -join ', ')
  Check 'install.json names the package''s tsm' ($record.apps -contains $tsm) ($record.apps -join ', ')
  Check 'start at login untouched (no Run value written)' ((Get-RunValues) -eq $runBefore)

  # The app's self-check, run inside its package; its result as JSON.
  function Invoke-AppCheck([string]$appPath, [string]$extra = '') {
    $result = Join-Path $data 'check-installed-service.json'
    Remove-Item -Force -ErrorAction SilentlyContinue $result
    $pkg = Get-AppxPackage -Name $identityName
    Invoke-CommandInDesktopPackage -PackageFamilyName $pkg.PackageFamilyName `
      -AppId 'TomSecretsManager' -Command $appPath -Args "--check-installed-service `"$data`" $extra"
    for ($i = 0; $i -lt 240 -and -not (Test-Path $result); $i++) { Start-Sleep -Milliseconds 500 }
    if (-not (Test-Path $result)) { return $null }
    $text = Get-Content -Raw $result
    Write-Output $text | Out-Host
    $text | ConvertFrom-Json
  }
  # The plugin's check: the package's plugin inside its package, as
  # Windows starts it; a copy elsewhere by its path.
  function Invoke-PluginCheck([string]$exe) {
    if ($exe -like "$env:ProgramFiles\WindowsApps\*") {
      return Invoke-InPackage "`"$exe`" --check-service"
    }
    $o = Join-Path $Work 'plugin.out'
    $e = Join-Path $Work 'plugin.err'
    $p = Start-Process -FilePath $exe -ArgumentList '--check-service' -Wait -PassThru `
      -NoNewWindow -RedirectStandardOutput $o -RedirectStandardError $e
    [pscustomobject]@{
      code = $p.ExitCode
      text = ((Get-Content -Raw $o -ErrorAction SilentlyContinue) + (Get-Content -Raw $e -ErrorAction SilentlyContinue)).Trim()
    }
  }

  # ── 3. the app, admitted as the installed service's admin ───────────────
  "== the app in its package"
  $r = Invoke-AppCheck $app
  Check 'the app wrote its check' ($null -ne $r)
  Check 'the installed service is started and admits the app' ($r.attached -eq $true) "$($r.answer)$($r.error)"
  Check 'it is the installed service, not the app''s own' (
    ($r.executable -like "$installDir\*") -and ($r.inApp -eq $false)) $r.executable
  $servicePid = [int]$r.pid
  $proc = Get-Process -Id $servicePid -ErrorAction SilentlyContinue
  Check 'its process runs from the install folder' (
    $proc -and $proc.Path -like "$installDir\*") "$($proc.Path)"
  Check 'its process runs in no job (outside the package)' ([TsmStoreCheckJob]::InJob($servicePid) -eq 0) "$([TsmStoreCheckJob]::InJob($servicePid))"

  # ── 4. the passkey plugin in the package's tsm\bin ──────────────────────
  "== the passkey plugin"
  $pr = Invoke-PluginCheck $plugin
  Check 'the service admits the package''s passkey plugin' (
    $pr.code -eq 0 -and $pr.text -like 'admitted:*') $pr.text
  $stray = Join-Path $Work 'stray\tsm-passkey-plugin.exe'
  New-Item -ItemType Directory -Force (Split-Path $stray) | Out-Null
  Copy-Item (Join-Path $layout 'tsm\bin\tsm-passkey-plugin.exe') $stray
  $sr = Invoke-PluginCheck $stray
  Check 'a copy of the plugin outside the package is refused' (
    $sr.code -ne 0 -and $sr.text -like '*refused*') $sr.text

  # ── 5. a Store update ───────────────────────────────────────────────────
  "== the update to $raised"
  Add-AppxPackage -Path $update
  $updated = Get-AppxPackage -Name $identityName
  Check "the update installs ($raised)" ($updated -and $updated.Version -eq $raised) "$($updated.Version)"
  $newLocation = $updated.InstallLocation
  Check 'the update has a new folder' ($newLocation -ne $location) $newLocation
  Check 'the installed service kept running through the update' (
    $null -ne (Get-Process -Id $servicePid -ErrorAction SilentlyContinue))
  $r2 = Invoke-AppCheck (Join-Path $newLocation 'tom_secrets_app.exe')
  Check 'the updated app is admitted by the same service' (
    $r2 -and $r2.attached -eq $true -and [int]$r2.pid -eq $servicePid) "$($r2.answer)$($r2.error) pid $($r2.pid)"
  $pr2 = Invoke-PluginCheck (Join-Path $newLocation 'tsm\bin\tsm-passkey-plugin.exe')
  Check 'the updated passkey plugin is admitted' (
    $pr2.code -eq 0 -and $pr2.text -like 'admitted:*') $pr2.text

  # The service ends through the updated app.
  $r3 = Invoke-AppCheck (Join-Path $newLocation 'tom_secrets_app.exe') '--stop'
  Check 'the updated app stops the installed service' ($r3 -and $r3.stopped -eq $true) "$($r3.answer)$($r3.error)"
} catch {
  Bad "the check stopped: $_"
} finally {
  "== cleanup"
  foreach ($name in 'TSM_DATA_DIR', 'TSM_RUNTIME_DIR', 'TSM_CONFIG_DIR', 'TSM_INSTALL_DIR') {
    Remove-Item "Env:$name" -ErrorAction SilentlyContinue
  }
  # Only the service the check started, by its path in the scratch folder.
  if ($servicePid) {
    $left = Get-Process -Id $servicePid -ErrorAction SilentlyContinue
    if ($left -and $left.Path -like "$installDir\*") { Stop-Process -Id $servicePid -Force }
  }
  $p = Get-AppxPackage -Name $identityName
  if ($p) { Remove-AppxPackage -Package $p.PackageFullName }
  if ($trusted) { Remove-Item -Force "Cert:\LocalMachine\TrustedPeople\$($trusted.Thumbprint)" -ErrorAction SilentlyContinue }
  if ($cert) {
    # The certificate and its private key (Windows PowerShell's provider
    # keeps the key when it removes a certificate).
    $key = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
    if ($key -is [Security.Cryptography.RSACng]) { $key.Key.Delete() }
    # New-SelfSignedCertificate also puts a copy of a self-signed
    # certificate into the intermediate store.
    foreach ($store in 'My', 'CA') {
      Remove-Item -Force "Cert:\LocalMachine\$store\$($cert.Thumbprint)" -ErrorAction SilentlyContinue
    }
  }
  # Credential Manager entries the check added (the scratch service's).
  $added = @(Get-Credentials | Where-Object { $credentialsBefore -notcontains $_ })
  foreach ($target in $added) { cmdkey /delete:$target | Out-Null }
  Check 'nothing of the check is left: package, certificate, credentials' (
    -not (Get-AppxPackage -Name $identityName) -and
    -not (Test-Path "Cert:\LocalMachine\TrustedPeople\$($trusted.Thumbprint)") -and
    -not (Test-Path "Cert:\LocalMachine\My\$($cert.Thumbprint)") -and
    -not (Test-Path "Cert:\LocalMachine\CA\$($cert.Thumbprint)") -and
    @(Get-Credentials | Where-Object { $credentialsBefore -notcontains $_ }).Count -eq 0) "credentials added: $($added -join ', ')"
  Check 'start at login untouched' ((Get-RunValues) -eq $runBefore)
  for ($i = 0; $i -lt 20 -and (Test-Path $Work); $i++) {
    Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
    if (Test-Path $Work) { Start-Sleep -Milliseconds 500 }
  }
  Check 'the scratch folder is removed' (-not (Test-Path $Work))
}
"$script:pass passed, $script:fail failed"
if ($script:fail -gt 0) { exit 1 }
exit 0
