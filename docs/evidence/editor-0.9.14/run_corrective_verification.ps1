# Run from the WatchfaceMaker-main project directory. No pub, Android, install or publish step.
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = '127.0.0.1,localhost'
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart = 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
$python = 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
$evidence = 'docs/evidence/editor-0.9.14'
$results = @()
function Invoke-Checked {
  param([string]$Name, [string]$Executable, [string[]]$Arguments)
  $logPath = Join-Path $evidence ($Name + '.utf8.log')
  if (Test-Path -LiteralPath $logPath) { throw ('Refuse to overwrite log: ' + $logPath) }
  $started = [datetime]::UtcNow.ToString('o')
  '' | Set-Content -Encoding UTF8 -LiteralPath $logPath
  $savedPreference = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $Executable @Arguments 2>&1 | ForEach-Object {
      $line = $_.ToString()
      $line | Out-File -Encoding UTF8 -Append -LiteralPath $logPath -ErrorAction Stop
      Write-Output $line
    }
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $savedPreference
  }
  $script:results += [pscustomobject]@{name=$Name; executable=$Executable; arguments=$Arguments; log=$logPath; startedAtUtc=$started; finishedAtUtc=[datetime]::UtcNow.ToString('o'); exitCode=$code}
  $script:results | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $evidence 'corrective-command-results.json')
  if ($code -ne 0) { throw ($Name + ' failed with exit code ' + $code) }
}

Invoke-Checked -Name 'format-after-lint-current' -Executable $dart -Arguments @('format','test/features/maker/maker_text_rotation_test.dart','test/features/maker/maker_text_rotation_ui_test.dart')
Invoke-Checked -Name 'analyze-corrected-current' -Executable $flutter -Arguments @('analyze','--no-pub','lib/src/features/maker','test/features/maker')
Invoke-Checked -Name 'rotation-targeted-corrected-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_text_rotation_test.dart','test/features/maker/maker_text_rotation_ui_test.dart')
Invoke-Checked -Name 'format-current' -Executable $dart -Arguments @('format','--output=none','--set-exit-if-changed','lib/src/features/maker','test/features/maker')
