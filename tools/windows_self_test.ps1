<#
Runs a built Chess Auto Prep with --self-test-bughouse and checks what it
reports: the bughouse engine installed into this user's AppData from the
app's own bundle, started, and answered a search.

  -Fresh   remove the engine folder an earlier run installed, first
  -Damage  overwrite 4 KiB in the middle of the installed engine first, then
           require the app to have written it back to the bundled hash

Reports land in $env:RUNNER_TEMP (or the temp folder) as self-test-<Name>.json.
Used by .github/workflows/windows-check.yml; runs on any Windows 10/11 PC too.
#>
param(
  [Parameter(Mandatory)] [string] $Exe,
  [Parameter(Mandatory)] [string] $Name,
  [switch] $Fresh,
  [switch] $Damage,
  [int] $TimeoutSeconds = 600
)
$ErrorActionPreference = 'Stop'
$temp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }

function Last-EngineFolder {
  $reports = Get-ChildItem $temp -Filter 'self-test-*.json' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending
  foreach ($report in $reports) {
    $folder = (Get-Content $report.FullName -Raw | ConvertFrom-Json).engineFolder
    if ($folder) { return $folder }
  }
  return $null
}

$engine = $null
if ($Fresh) {
  $folder = Last-EngineFolder
  if ($folder -and (Test-Path $folder)) {
    Write-Host "Removing $folder"
    Remove-Item -Recurse -Force $folder
  }
}
if ($Damage) {
  $folder = Last-EngineFolder
  if (-not $folder) { throw 'No earlier report says where the engine is' }
  $engine = Join-Path $folder 'hivemind3-windows.exe'
  $bytes = [IO.File]::ReadAllBytes($engine)
  $middle = [int]($bytes.Length / 2)
  for ($i = 0; $i -lt 4096; $i++) { $bytes[$middle + $i] = 0x5A }
  [IO.File]::WriteAllBytes($engine, $bytes)
  Write-Host "Damaged $engine (same size, wrong bytes)"
}

$report = Join-Path $temp "self-test-$Name.json"
if (Test-Path $report) { Remove-Item $report }
$started = Get-Date
$proc = Start-Process -FilePath $Exe -ArgumentList "--self-test-bughouse=`"$report`"" -PassThru
if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
  Stop-Process -Id $proc.Id -Force
  throw "${Name}: no answer in $TimeoutSeconds s"
}
$seconds = [int]((Get-Date) - $started).TotalSeconds
if (-not (Test-Path $report)) { throw "${Name}: exited $($proc.ExitCode) without a report" }
$result = Get-Content $report -Raw | ConvertFrom-Json
Get-Content $report
if (-not $result.ok) { throw "${Name} failed after $seconds s: $($result.failure)" }
Write-Host "${Name} passed in $seconds s: best $($result.best)"

$names = $result.files.PSObject.Properties.Name | ForEach-Object { $_.ToLower() }
if ($names -notcontains 'hivemind3-windows.exe') {
  throw "${Name}: hivemind3-windows.exe is not in the engine folder"
}
foreach ($former in @('hypebeast-windows.exe', 'bughouse-cd8cceab93fe.nnue',
                      'hivemind-windows.exe', 'hivemind_ort.dll', 'hivemind.onnx')) {
  if ($names -contains $former) { throw "${Name}: the former engine's $former was not removed" }
}

if ($Damage) {
  $manifest = Join-Path (Split-Path $Exe) 'data\flutter_assets\assets\bughouse\manifest.json'
  $want = (Get-Content $manifest -Raw | ConvertFrom-Json).'hivemind3-windows.exe'.sha256
  $have = (Get-FileHash $engine -Algorithm SHA256).Hash.ToLower()
  if ($have -ne $want) { throw "${Name}: the damaged engine was not written back ($have)" }
  Write-Host 'The damaged engine was written back from the bundle'
}
