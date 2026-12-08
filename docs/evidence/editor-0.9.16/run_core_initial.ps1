# Run from WatchfaceMaker-main. Software checks only; dependencies remain fixed.
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = '127.0.0.1,localhost'
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$evidence = 'docs/evidence/editor-0.9.16'
$results = @()
function Invoke-Checked {
 param([string]$Name, [string]$Executable, [string[]]$Arguments)
 $logPath = Join-Path $evidence ($Name + '.utf8.log')
 if (Test-Path -LiteralPath $logPath) { throw ('Refuse to overwrite log: ' + $logPath) }
 $started = [datetime]::UtcNow.ToString('o')
 '' | Set-Content -Encoding UTF8 -LiteralPath $logPath
 & $Executable @Arguments 2>&1 | ForEach-Object { $_.ToString() | Out-File -Encoding UTF8 -Append -LiteralPath $logPath }
 $code = $LASTEXITCODE
 $script:results += [pscustomobject]@{name=$Name; executable=$Executable; arguments=$Arguments; log=$logPath; startedAtUtc=$started; finishedAtUtc=[datetime]::UtcNow.ToString('o'); exitCode=$code}
 $script:results | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $evidence 'core-initial-command-results.json')
 Write-Output ($Name + ': exit ' + $code + ', log ' + $logPath)
 if ($code -ne 0) { throw ($Name + ' failed with exit code ' + $code) }
}
$files = @(
 'lib/src/features/maker/domain/maker_models.dart',
 'lib/src/features/maker/domain/watchface_project.dart',
 'lib/src/features/maker/data/maker_project_repository.dart',
 'lib/src/features/maker/compiler/maker_project_scene_adapter.dart',
 'lib/src/features/maker/compiler/maker_scene_rasterizer.dart',
 'lib/src/features/maker/compiler/maker_project_rasterizer.dart',
 'lib/src/features/maker/presentation/maker_text_metrics.dart',
 'lib/src/features/maker/presentation/maker_image_plan.dart',
 'test/features/maker/maker_unit_image_repository_test.dart'
)
Invoke-Checked -Name 'format-core-initial' -Executable 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe' -Arguments (@('format') + $files)
Invoke-Checked -Name 'repository-initial' -Executable 'D:/WatchfaceTools/flutter/bin/flutter.bat' -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_unit_image_repository_test.dart')
