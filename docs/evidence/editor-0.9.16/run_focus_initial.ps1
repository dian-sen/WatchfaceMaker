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
 $script:results | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $evidence 'focus-initial-command-results.json')
 Write-Output ($Name + ': exit ' + $code + ', log ' + $logPath)
 if ($code -ne 0) { $script:failed = $true }
}
$files = @('lib/src/features/maker/presentation/maker_editor_page.dart','lib/src/features/maker/presentation/maker_unit_image_dialog.dart','test/features/maker/maker_unit_image_repository_test.dart','test/features/maker/maker_unit_image_ui_test.dart','docs/evidence/editor-0.9.16/jpeg_orientation_probe_test.dart')
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
Invoke-Checked -Name 'format-focus-initial' -Executable 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe' -Arguments (@('format') + $files)
Invoke-Checked -Name 'jpeg-orientation-probe' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','docs/evidence/editor-0.9.16/jpeg_orientation_probe_test.dart')
Invoke-Checked -Name 'repository-second' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_unit_image_repository_test.dart')
Invoke-Checked -Name 'unit-ui-initial' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_unit_image_ui_test.dart')
if ($failed) { exit 1 }
