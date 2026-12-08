# Run from WatchfaceMaker-main. Software checks only; dependencies remain fixed.
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = '127.0.0.1,localhost'
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$evidence = 'docs/evidence/editor-0.9.16'
$results = @()
$failed = $false
function Invoke-Checked {
 param([string]$Name, [string]$Executable, [string[]]$Arguments)
 $logPath = Join-Path $evidence ($Name + '.utf8.log')
 if (Test-Path -LiteralPath $logPath) { throw ('Refuse to overwrite log: ' + $logPath) }
 $started = [datetime]::UtcNow.ToString('o')
 '' | Set-Content -Encoding UTF8 -LiteralPath $logPath
 $savedPreference = $ErrorActionPreference
 $ErrorActionPreference = 'Continue'
 try {
  & $Executable @Arguments 2>&1 | ForEach-Object { $_.ToString() | Out-File -Encoding UTF8 -Append -LiteralPath $logPath -ErrorAction Stop }
  $code = $LASTEXITCODE
 } finally { $ErrorActionPreference = $savedPreference }
 $script:results += [pscustomobject]@{name=$Name; executable=$Executable; arguments=$Arguments; log=$logPath; startedAtUtc=$started; finishedAtUtc=[datetime]::UtcNow.ToString('o'); exitCode=$code}
 $script:results | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $evidence 'clean-command-results.json')
 Write-Output ($Name + ': exit ' + $code + ', log ' + $logPath)
 if ($code -ne 0) { $script:failed = $true }
}
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart = 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
Invoke-Checked -Name 'format-final-clean' -Executable $dart -Arguments @('format','test/features/maker/maker_unit_image_test.dart')
Invoke-Checked -Name 'analyze-final-clean' -Executable $flutter -Arguments @('analyze','--no-pub','lib/src/features/maker','test/features/maker')
Invoke-Checked -Name 'format-final-clean-check' -Executable $dart -Arguments @('format','--output=none','--set-exit-if-changed','lib/src/features/maker','test/features/maker')
if ($failed) { exit 1 }