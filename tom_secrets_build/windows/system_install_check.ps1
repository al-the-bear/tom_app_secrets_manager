# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Checks the Windows system install (`tsm install --system`) end to end,
# as an administrator, on a scratch user it makes and removes again:
#
#   .\system_install_check.ps1 [-Manager <tom_secrets_manager>]
#                              [-Clients <tom_secrets_clients>]
#                              [-Work <scratch folder>]
#
# It builds the service, tsm and the service host from the working trees,
# makes a local standard user with a random password and its profile,
# installs that user's service, pairs it (as the administrator, with a
# demo giver on the loopback), then as that user starts it through the
# service control manager, compares its words (tsm trust), unlocks it
# (the claim), asks for a demo secret (which waits for an approver, none
# being paired: the two sides accepted each other), checks where its
# identity key is kept (sealed to the TPM where one is ready), and tries to
# read the service's identity key and key store, which must fail; taken
# over by the administrators, the identity file holds no plain secret
# key; then it stops, uninstalls with --purge, and removes the user, its
# profile and every scratch file. Demo data only.
# Prints PASS / FAIL lines; exits 1 on a FAIL. Started by a person, in an
# elevated PowerShell (over SSH an administrator's session is elevated).
param(
  [string]$Manager = (Join-Path $PSScriptRoot '..\..\..\tom_ai\secrets_manager'),
  [string]$Clients = (Join-Path $PSScriptRoot '..\..\..\tom_ai\secrets_clients'),
  [string]$Work = (Join-Path $env:ProgramData 'TomSecretsCheck')
)

# Native tools write their progress to standard error, which PowerShell 5
# would turn into terminating errors under 'Stop': every step is checked.
$ErrorActionPreference = 'Continue'
$script:pass = 0
$script:fail = 0
function Ok([string]$what) { "PASS: $what"; $script:pass++ }
function Bad([string]$what) { "FAIL: $what"; $script:fail++ }
function Check([string]$what, [bool]$good, [string]$detail = '') {
  if ($good) { Ok $what } else { Bad "$what $detail".Trim() }
}

$admin = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'run it in an elevated PowerShell' }
$record = Join-Path $env:ProgramData 'Tom Secrets Manager\system.json'
if (Test-Path $record) {
  # The check installs and removes the programs; it never touches a real
  # system install.
  throw "a system install is on this machine ($record): run it elsewhere"
}
# Profiles an earlier run left loaded (they unload when Windows restarts):
# its scratch users' and their services' accounts, none of which exists
# without a system install.
Get-CimInstance Win32_UserProfile | Where-Object {
  -not $_.Loaded -and ($_.LocalPath -like '*\Users\tsmcheck*' -or
    $_.LocalPath -like '*\ServiceProfiles\TomSecrets-S-1-5-*')
} | ForEach-Object {
  Remove-CimInstance $_ -ErrorAction SilentlyContinue
  "removed an earlier run's profile $($_.LocalPath)"
}
$Manager = (Resolve-Path $Manager).Path
$Clients = (Resolve-Path $Clients).Path

# The SID of the virtual account NT SERVICE\<name>.
function Get-ServiceSid([string]$name) {
  $bytes = [Text.Encoding]::Unicode.GetBytes($name.ToUpperInvariant())
  $hash = [Security.Cryptography.SHA1]::Create().ComputeHash($bytes)
  $parts = 0..4 | ForEach-Object { [BitConverter]::ToUInt32($hash, 4 * $_) }
  'S-1-5-80-' + ($parts -join '-')
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class TsmCheckProfile {
  [DllImport("userenv.dll", CharSet = CharSet.Unicode)]
  public static extern int CreateProfile(
    string sid, string name, StringBuilder path, uint size);
}
'@

if (Test-Path $Work) { Remove-Item -Recurse -Force $Work }
New-Item -ItemType Directory "$Work\out" | Out-Null
$user = 'tsmcheck' + (Get-Random -Minimum 1000 -Maximum 9999)
$userPassword = [guid]::NewGuid().ToString('N') + 'Aa1!'
$master = 'demo-master-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
$sid = $null
$installed = $false
$giver = $null
$tools = "$Work\svc\bundle\bin"
$prefix = Join-Path $env:ProgramFiles 'Tom Secrets Manager'
$tsm = "$prefix\bin\tsm.exe"

try {
  # ── build ──────────────────────────────────────────────────────────────
  "== build"
  Push-Location "$Manager\tom_secrets_service"
  dart pub get | Out-Null
  dart build cli -t bin/tom_secrets_service.dart -o "$Work\svc" | Out-Null
  Pop-Location
  Push-Location "$Clients\clients\dart\tsm"
  dart pub get | Out-Null
  dart compile exe bin/tsm.dart -o "$tools\tsm.exe" | Out-Null
  Pop-Location
  cmake -S "$Manager\tom_secrets_service_host" -B "$Work\host" -DTSM_WERROR=ON | Out-Null
  cmake --build "$Work\host" --config Release | Out-Null
  Copy-Item "$Work\host\Release\tom-secrets-service-host.exe" $tools
  Check 'the service, tsm and the host are built' (
    (Test-Path "$tools\tom_secrets_service.exe") -and
    (Test-Path "$tools\tsm.exe") -and
    (Test-Path "$tools\tom-secrets-service-host.exe"))

  # ── a scratch user ─────────────────────────────────────────────────────
  "== the user $user"
  New-LocalUser -Name $user -PasswordNeverExpires -AccountNeverExpires `
    -Password (ConvertTo-SecureString $userPassword -AsPlainText -Force) |
    Out-Null
  $sid = (New-Object Security.Principal.NTAccount($user)).Translate(
    [Security.Principal.SecurityIdentifier]).Value
  # Performance Log Users hold the batch logon right the one-off tasks
  # below need; the user stays a standard user.
  Add-LocalGroupMember -SID 'S-1-5-32-559' -Member $user
  $profilePath = New-Object Text.StringBuilder 260
  $null = [TsmCheckProfile]::CreateProfile($sid, $user, $profilePath, 260)
  $service = "TomSecrets-$sid"
  $account = Get-ServiceSid $service
  $data = Join-Path $env:ProgramData "Tom Secrets Manager\$sid"
  icacls $Work /grant "*${sid}:(OI)(CI)M" | Out-Null
  $credential = New-Object Management.Automation.PSCredential(
    $user, (ConvertTo-SecureString $userPassword -AsPlainText -Force))

  function Read-Text([string]$path) {
    if (-not (Test-Path $path)) { return '' }
    $text = Get-Content $path -Raw
    if ($null -eq $text) { return '' }
    $text.Trim()
  }

  # A command line run as the scratch user: exit code, output, errors.
  # Over SSH there is no desktop a process of another user could start
  # on (Start-Process -Credential fails with STATUS_DLL_INIT_FAILED), so
  # it runs as a one-off task under the user's password, removed after.
  function As-UserLine([string]$line, [string]$stdin = $null) {
    $id = [guid]::NewGuid().ToString('N')
    $base = "$Work\out\$id"
    if ($stdin) {
      Set-Content -Path "$base.in" -Value $stdin -Encoding ascii
    } else {
      Set-Content -Path "$base.in" -Value '' -Encoding ascii
    }
    Set-Content -Path "$base.cmd" -Encoding ascii -Value @(
      '@echo off'
      "$line <`"$base.in`" >`"$base.out`" 2>`"$base.err`""
      ">`"$base.code`" echo %ERRORLEVEL%"
    )
    $task = "TomSecretsCheck-$id"
    $action = New-ScheduledTaskAction -Execute 'cmd.exe' `
      -Argument "/c `"$base.cmd`"" -WorkingDirectory "$Work\out"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
      -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
    Register-ScheduledTask -TaskName $task -Action $action `
      -Settings $settings -User $user -Password $userPassword `
      -RunLevel Limited | Out-Null
    try {
      Start-ScheduledTask -TaskName $task
      for ($i = 0; $i -lt 360 -and -not (Test-Path "$base.code"); $i++) {
        Start-Sleep -Milliseconds 500
      }
      Start-Sleep -Milliseconds 300
      $info = Get-ScheduledTaskInfo -TaskName $task
      $taskResult = $info.LastTaskResult
    } finally {
      Unregister-ScheduledTask -TaskName $task -Confirm:$false
    }
    $code = (Read-Text "$base.code")
    [pscustomobject]@{
      Code = if ($code) { [int]$code } else { -1 }
      Out = Read-Text "$base.out"
      Err = (Read-Text "$base.err") + $(if (-not $code) {
          " (no exit code; the task's result $taskResult)" })
    }
  }
  # tsm (the installed one) as the scratch user.
  function As-User([string[]]$arguments, [string]$stdin = $null) {
    As-UserLine ("`"$tsm`" " + ($arguments -join ' ')) $stdin
  }

  # ── install ────────────────────────────────────────────────────────────
  "== install"
  $plan = & "$tools\tsm.exe" install --system --user $user --plan
  Check 'the plan lists the service and its account' (
    ($plan -join "`n") -match [regex]::Escape("sc.exe create $service"))
  $out = & "$tools\tsm.exe" install --system --user $user --accept-admin-risk 2>&1
  $installed = $true
  Check 'tsm install --system' ($LASTEXITCODE -eq 0) ($out -join ' ')
  $qc = (sc.exe qc $service) -join "`n"
  Check 'the service runs as its own account' (
    $qc -match [regex]::Escape("NT SERVICE\$service"))
  Check 'the service SID is the one derived from the user' (
    ((sc.exe showsid $service) -join ' ') -match [regex]::Escape($account))
  Check 'the record is there' (
    Test-Path (Join-Path $env:ProgramData 'Tom Secrets Manager\system.json'))

  # ── pair (the administrator) ───────────────────────────────────────────
  "== pair"
  New-Item -ItemType Directory "$Work\vault" | Out-Null
  icacls "$Work\vault" /grant "*${account}:(OI)(CI)M" | Out-Null
  $giver = Start-Process -FilePath dart -PassThru -NoNewWindow `
    -WorkingDirectory "$Clients\clients\dart\tsm" `
    -ArgumentList @('run', 'tool/pairing_giver.dart', "$Work\vault", $master) `
    -RedirectStandardOutput "$Work\giver.out" -RedirectStandardError "$Work\giver.err"
  $window = $null
  for ($i = 0; $i -lt 120 -and -not $window; $i++) {
    Start-Sleep -Milliseconds 500
    $line = Get-Content "$Work\giver.out" -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ($line) { $window = $line | ConvertFrom-Json }
  }
  Check 'the demo giver opened its pairing window' ($null -ne $window)
  $paired = $master | & $tsm pair --system "127.0.0.1:$($window.port)" `
    $window.code --user $user --device check --password-stdin 2>&1
  Check 'tsm pair --system' ($LASTEXITCODE -eq 0) ($paired -join ' ')

  # ── the user ───────────────────────────────────────────────────────────
  "== as $user"
  $r = As-User @('start')
  Check 'tsm start (the service control manager)' (
    $r.Code -eq 0 -and $r.Out -match 'started') "(exit $($r.Code)) $($r.Out) $($r.Err)"
  $r = As-User @('status')
  $words = [regex]::Match($r.Err + $r.Out, '[a-z]+(-[a-z]+){7}').Value
  Check 'tsm status names an unpinned identity by its words' (
    $r.Code -eq 12 -and $words) "(exit $($r.Code)) $($r.Out) $($r.Err)"
  $given = [regex]::Match(($paired -join "`n"), 'identity ([a-z]+(-[a-z]+){7})').Groups[1].Value
  Check 'the words are those the pairing showed the administrator' (
    $words -and $words -eq $given) "status: $words, pair: $given"
  if (-not $words) { throw 'no words to compare' }
  $r = As-User @('trust', $words)
  Check 'tsm trust <words>' ($r.Code -eq 0) "(exit $($r.Code)) $($r.Out) $($r.Err)"
  $r = As-User @('unlock', '--password-stdin') $master
  Check 'tsm unlock claims it with the master password' (
    $r.Code -eq 0 -and $r.Out -match 'unlocked') "(exit $($r.Code)) $($r.Out) $($r.Err)"
  # The identity key is sealed to the TPM where one is ready, else it stays
  # in the account's data folder.
  $tpm = [bool](Get-Tpm -ErrorAction SilentlyContinue).TpmReady
  $expectedKept = if ($tpm) { 'tpm' } else { 'system' }
  $r = As-User @('status', '--json')
  $kept = try { ($r.Out | ConvertFrom-Json).identity.kept } catch { $null }
  Check "status says the identity key is kept: $expectedKept" (
    $kept -eq $expectedKept) "(kept $kept) $($r.Err)"
  # A program's first read waits for an approver (none is paired here):
  # the client accepted the service's account and the service measured
  # the program as the user's, or neither would have got that far.
  # One task runs both: the get waiting in the background, then
  # `tsm approvals` listing it.
  $getErr = "$Work\out\get.err"
  $r = As-UserLine ("start `"`" /b `"$tsm`" get primary/Db/Main --timeout 20 " +
    "2>`"$getErr`" & ping -n 8 127.0.0.1 >nul & `"$tsm`" approvals")
  $code = [regex]::Match((Read-Text $getErr), 'approve code ([A-Z2-7]{10})').Groups[1].Value
  Check 'tsm get reaches the system service and waits for an approval' (
    [bool]$code) (Read-Text $getErr)
  Check 'the waiting request names the installed tsm as its program' (
    $code -and $r.Code -eq 0 -and $r.Out -match [regex]::Escape($code) -and
    $r.Out -match [regex]::Escape('primary/Db/Main') -and
    $r.Out -match [regex]::Escape($tsm)) "(exit $($r.Code)) $($r.Out) $($r.Err)"
  Start-Sleep -Seconds 15
  foreach ($secret in @('service-identity.json', 'keys.json')) {
    $r = As-UserLine "type `"$data\$secret`""
    Check "$user cannot read $secret" (
      $r.Code -ne 0 -and -not $r.Out) "(exit $($r.Code)) $($r.Err)"
  }
  $readable = $true
  try { [IO.File]::ReadAllText("$data\service-identity.json") | Out-Null }
  catch { $readable = $false }
  Check 'an administrator cannot read the identity key without taking it over' (
    -not $readable)
  $r = As-User @('stop')
  Check 'tsm stop' ($r.Code -eq 0) "(exit $($r.Code)) $($r.Out) $($r.Err)"
  Start-Sleep -Seconds 3
  Check 'the service has stopped' (
    ((sc.exe query $service) -join ' ') -match ':\s*1\s+STOPPED')
  # Copied by an administrator with the backup privilege (as anyone who
  # takes the key away would): the file holds no plain secret key where a
  # TPM sealed it. Only its field names are printed, never its content.
  if ($tpm) {
    $copy = "$Work\identity-copy"
    robocopy $data $copy service-identity.json /B /NJH /NJS /NFL /NDL 2>&1 |
      Out-Null
    $stored = try {
      Get-Content "$copy\service-identity.json" -Raw | ConvertFrom-Json
    } catch { $null }
    Remove-Item -Recurse -Force $copy -ErrorAction SilentlyContinue
    Check 'service-identity.json holds the key sealed to the TPM, no plain secret' (
      $stored -and -not $stored.secretKey -and $stored.secret.store -eq 'tpm' -and
      $stored.secret.wrapped) "(its fields: $(@($stored.PSObject.Properties.Name) -join ', '))"
  }


  # ── uninstall ──────────────────────────────────────────────────────────
  "== uninstall"
  $out = & "$tools\tsm.exe" uninstall --system --user $user --purge 2>&1
  Check 'tsm uninstall --system --purge' ($LASTEXITCODE -eq 0) ($out -join ' ')
  $installed = $LASTEXITCODE -ne 0
  sc.exe query $service | Out-Null
  Check 'the service is gone' ($LASTEXITCODE -eq 1060)
  Check 'its data folder is gone' (-not (Test-Path $data))
  Check 'the programs, the record and the install''s folder are gone (the last user)' (
    -not (Test-Path $prefix) -and -not (Test-Path (Split-Path $data)))
}
catch {
  Bad "the check stopped: $_ $($_.InvocationInfo.PositionMessage)"
}
finally {
  "== clean up"
  if ($script:fail -gt 0 -and $sid) {
    $log = Join-Path $env:ProgramData "Tom Secrets Manager\logs\TomSecrets-$sid.log"
    if (Test-Path $log) { "-- the service's log"; Get-Content $log -Tail 30 }
  }
  if ($giver -and -not $giver.HasExited) { Stop-Process -Id $giver.Id -Force }
  if ($installed) {
    & "$tools\tsm.exe" uninstall --system --user $user --purge 2>&1 | Out-Null
  }
  if ($sid) {
    Remove-LocalUser -Name $user -ErrorAction SilentlyContinue
    # Windows keeps a profile loaded for a while after its last logon (a
    # service account's until it restarts): what stays is said, not failed.
    $left = Get-CimInstance Win32_UserProfile | Where-Object {
      $_.SID -eq $sid -or $_.LocalPath -like "*\TomSecrets-$sid"
    }
    foreach ($p in $left) {
      try { Remove-CimInstance $p -ErrorAction Stop }
      catch { "left until Windows restarts: the profile $($p.LocalPath)" }
    }
  }
  Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
  "PASSED $script:pass, FAILED $script:fail"
}
if ($script:fail -gt 0) { exit 1 }
