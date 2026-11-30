# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Checks, in your own desktop session, that a value the manager app copies
# does not reach the Windows clipboard history (Win+V), and so is not
# uploaded to the cloud clipboard either (Windows syncs history items).
# Run by hand, from a PowerShell window on the desktop (not over SSH: a
# remote session has no clipboard history):
#
#   .\check_clipboard_history.ps1 [-Exe <clipboard_windows_test.exe>]
#
# It copies two demo texts and so replaces what your clipboard holds:
#   1. a plain copy, which must appear in the history (the control: it
#      shows the history works);
#   2. a concealed copy, placed as the app places a password
#      (tom_secrets_desktop/native/clipboard_windows.cpp), which must not.
# Both are removed again. Without -Exe the test program is built from
# ..\..\tom_secrets_desktop\native with CMake.
param([string]$Exe)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.ApplicationModel.DataTransfer.Clipboard, Windows.ApplicationModel.DataTransfer, ContentType = WindowsRuntime]

# Waits for a WinRT IAsyncOperation<T> (Windows PowerShell has no await).
function Wait-Operation($Operation, [Type]$ResultType) {
  $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() |
    Where-Object {
      $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
      $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    } | Select-Object -First 1
  $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
  $null = $task.Wait(10000)
  $task.Result
}

$clipboard = [Windows.ApplicationModel.DataTransfer.Clipboard]

# The texts of the clipboard history, with their items.
function Get-History {
  $resultType = [Windows.ApplicationModel.DataTransfer.ClipboardHistoryItemsResult]
  $result = Wait-Operation ($clipboard::GetHistoryItemsAsync()) $resultType
  foreach ($item in $result.Items) {
    $text = ''
    if ($item.Content.Contains('Text')) {
      $text = Wait-Operation ($item.Content.GetTextAsync()) ([string])
    }
    [pscustomobject]@{ Text = $text; Item = $item }
  }
}

if (-not $clipboard::IsHistoryEnabled()) {
  Write-Output 'Clipboard history is off: press Win+V and turn it on, then run this again.'
  exit 2
}

if (-not $Exe) {
  $source = Join-Path $PSScriptRoot '..\..\tom_secrets_desktop\native'
  $build = Join-Path $env:TEMP 'tsm_clipboard_check'
  cmake -S $source -B $build | Out-Null
  cmake --build $build --config Release | Out-Null
  $Exe = Join-Path $build 'Release\clipboard_windows_test.exe'
}
if (-not (Test-Path $Exe)) {
  Write-Output "No test program at $Exe"
  exit 2
}

$stamp = [guid]::NewGuid().ToString('N').Substring(0, 8)
$plain = "tsm-demo-plain-$stamp"
$concealed = "tsm-demo-concealed-$stamp"

Set-Clipboard -Value $plain
Start-Sleep -Milliseconds 1500
$null = & $Exe place $concealed
if ($LASTEXITCODE -ne 0) {
  Write-Output 'The concealed copy could not be placed.'
  exit 2
}
Start-Sleep -Milliseconds 1500
$live = Get-Clipboard -Raw

$history = @(Get-History)
$plainThere = @($history | Where-Object { $_.Text -eq $plain }).Count -gt 0
$concealedThere = @($history | Where-Object { $_.Text -eq $concealed }).Count -gt 0

# The demo texts go again.
foreach ($entry in $history) {
  if ($entry.Text -eq $plain -or $entry.Text -eq $concealed) {
    $null = $clipboard::DeleteItemFromHistory($entry.Item)
  }
}
$clipboard::Clear()

Write-Output "plain copy in the history (the control):  $plainThere"
Write-Output "concealed copy on the live clipboard:     $($live -eq $concealed)"
Write-Output "concealed copy in the history:            $concealedThere"
if (-not $plainThere) {
  Write-Output 'INCONCLUSIVE: the plain copy did not reach the history either.'
  exit 2
}
if ($concealedThere -or $live -ne $concealed) {
  Write-Output 'FAILED'
  exit 1
}
Write-Output 'PASSED: a concealed copy can be pasted and stays out of the clipboard history.'
