# Run from the WatchfaceMaker-main project directory. No pub, Android, install or publish step.
param([string]$EvidenceDirectory = 'docs/evidence/editor-0.9.15/recheck')
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = '127.0.0.1,localhost'
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart = 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
$python = 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
$evidence = $EvidenceDirectory
if (-not (Test-Path -LiteralPath $evidence)) { New-Item -ItemType Directory -Path $evidence -Force | Out-Null }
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
  $script:results | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $evidence 'regression-command-results.json')
  if ($code -ne 0) { throw ($Name + ' failed with exit code ' + $code) }
}
$nonUi = @(
  'test/device/core/watchface_install_payload_test.dart',
  'test/device/xiaomi/xiaomi_mass_install_safety_test.dart',
  'test/device/xiaomi/xiaomi_mass_packet_test.dart',
  'test/device/xiaomi/xiaomi_spp_mass_install_safety_test.dart',
  'test/device/xiaomi/xiaomi_watchface_install_system_test.dart',
  'test/features/maker/asset_image_rasterizer_test.dart',
  'test/features/maker/band9pro_candidate_research_test.dart',
  'test/features/maker/band9pro_private_fixture_test.dart',
  'test/features/maker/maker_alignment_bin_test.dart',
  'test/features/maker/maker_alignment_test.dart',
  'test/features/maker/maker_bin_compiler_test.dart',
  'test/features/maker/maker_bin_export_service_test.dart',
  'test/features/maker/maker_compiler_test.dart',
  'test/features/maker/maker_crop_test.dart',
  'test/features/maker/maker_diagnostics_test.dart',
  'test/features/maker/maker_digit_spacing_test.dart',
  'test/features/maker/maker_digit_images_test.dart',
  'test/features/maker/maker_domain_test.dart',
  'test/features/maker/maker_export_capability_test.dart',
  'test/features/maker/maker_layer_operations_test.dart',
  'test/features/maker/maker_layer_rendering_test.dart',
  'test/features/maker/maker_letter_spacing_test.dart',
  'test/features/maker/maker_number_options_test.dart',
  'test/features/maker/maker_project_adaptation_test.dart',
  'test/features/maker/maker_project_duplicate_test.dart',
  'test/features/maker/maker_project_rasterizer_test.dart',
  'test/features/maker/maker_project_restore_test.dart',
  'test/features/maker/maker_render_consistency_test.dart',
  'test/features/maker/maker_scene_geometry_test.dart',
  'test/features/maker/maker_scene_rasterizer_test.dart',
  'test/features/maker/maker_seconds_test.dart',
  'test/features/maker/maker_templates_test.dart',
  'test/features/maker/maker_text_rotation_test.dart',
  'test/features/maker/native_candidate_compiler_test.dart',
  'test/features/maker/native_candidate_preflight_test.dart',
  'test/features/maker/native_minimal_clock_test.dart',
  'test/features/maker/native_scene_compiler_test.dart',
  'test/features/maker/native_scene_renderer_test.dart',
  'test/features/maker/smart_band_image_codec_test.dart',
  'test/features/maker/smart_band_image_codec_vectors_test.dart',
  'test/features/resources/services/research_watchface_install_guard_test.dart',
  'test/features/resources/services/resource_payload_analyzer_test.dart',
  'test/features/resources/services/watchface_queue_target_test.dart'
)
Invoke-Checked -Name 'nonui-regression-current' -Executable $flutter -Arguments (@('test','--no-pub','--concurrency=1','--reporter=expanded') + $nonUi)
Invoke-Checked -Name 'legacy-ui-shard-0-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','--total-shards=2','--shard-index=0','test/features/maker/maker_ui_test.dart')
Invoke-Checked -Name 'legacy-ui-shard-1-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','--total-shards=2','--shard-index=1','test/features/maker/maker_ui_test.dart')
Invoke-Checked -Name 'adaptation-ui-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_adaptation_ui_test.dart')
Invoke-Checked -Name 'style-gesture-ui-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_snap_ui_test.dart','test/features/maker/maker_snap_interruption_ui_test.dart','test/features/maker/maker_letter_spacing_ui_test.dart','test/features/maker/maker_digit_spacing_ui_test.dart','test/features/maker/maker_number_options_ui_test.dart')
Invoke-Checked -Name 'text-rotation-ui-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_text_rotation_ui_test.dart')
Invoke-Checked -Name 'digit-images-ui-current' -Executable $flutter -Arguments @('test','--no-pub','--concurrency=1','--reporter=expanded','test/features/maker/maker_digit_images_ui_test.dart')
Invoke-Checked -Name 'python-tool-current' -Executable $python -Arguments @('-B','-m','unittest','discover','-s','test/tool','-p','*_test.py','-v')
Invoke-Checked -Name 'analyze-current' -Executable $flutter -Arguments @('analyze','--no-pub','lib/src/features/maker','test/features/maker')
Invoke-Checked -Name 'format-current' -Executable $dart -Arguments @('format','--output=none','--set-exit-if-changed','lib/src/features/maker','test/features/maker')
