# Run the reviewed command body from the project root. This does not change execution policy.
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = '127.0.0.1,localhost'
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$log = 'docs/evidence/editor-0.9.14/rotation-samples-current.utf8.log'
$samples = 'docs/evidence/editor-0.9.14/text-rotation-samples'
if (Test-Path -LiteralPath $log) { throw ('Refuse to overwrite ' + $log) }
if (Test-Path -LiteralPath $samples) { throw ('Refuse to regenerate published samples in ' + $samples) }
$env:MAKER_TEXT_ROTATION_EVIDENCE_DIR = (Join-Path (Get-Location) $samples)
'' | Set-Content -Encoding UTF8 -LiteralPath $log
$startedAt = [datetime]::UtcNow.ToString('o')
$ErrorActionPreference = 'Continue'
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_text_rotation_test.dart 2>&1 | ForEach-Object {
  $line = $_.ToString()
  $line | Out-File -Encoding UTF8 -Append -LiteralPath $log -ErrorAction Stop
  Write-Output $line
}
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
[pscustomobject]@{name='rotation-samples-current'; startedAtUtc=$startedAt; finishedAtUtc=[datetime]::UtcNow.ToString('o'); exitCode=$code; log=$log; sampleParent=$samples; environmentVariable='MAKER_TEXT_ROTATION_EVIDENCE_DIR'; executable='D:/WatchfaceTools/flutter/bin/flutter.bat'; arguments=@('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_text_rotation_test.dart')} | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 -LiteralPath 'docs/evidence/editor-0.9.14/sample-command-result.json'
Remove-Item Env:MAKER_TEXT_ROTATION_EVIDENCE_DIR
if ($code -ne 0) { throw ('Sample generation failed with exit code ' + $code) }
