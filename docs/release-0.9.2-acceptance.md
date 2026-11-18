# Watchface Maker 0.9.2+17 test APK acceptance

## Build and artifact

- APK source/signing workflow commit: `80a940d` (editor feature `55c9d8b`). Later minimum-clock test/audit additions are offline research only, not included in this APK.
- Full manual workflow `44322381830`, verify job `134864447211`: completed/success. Artifact `14436383003`.
- Flutter checks: **242 passed, 1 explicit private-fixture skip**. Android app/XMS unit tests and Debug lint tasks completed; `BUILD SUCCESSFUL`. ADB-export Python 8, ABI Python 3, identity 2, signing-policy 5 tests passed.
- File: `WatchfaceMaker-0.9.2-17-arm64-debug.apk`, 156475701 bytes.
- APK SHA-256: `9da013c6f53666483d2029921d8398f6aca6b2f906c2ab2abf209ffc34247917`.
- Independent Google apksig 9.0.1: verified=true, v2=true, v3=true. Certificate matches `tool/maker_test_certificate.sha256`: `3f979c004c409c3de0467916a5ba1db8a69ee21b9a4889ae039de266f23f3cdc`.
- ZIP CRC and native ABI verifier: PASS, 13 ARM64 libraries. CI also checks alignment, minSdk26/target36 and version identity. The output is deliberately a debuggable test APK, not a production release.

## Authorized phone check, 2026-11-18

Read-only preflight found no installed `dev.xiaom.watchfacemaker` for user 0; Studio remained installed. The validated APK was transferred over an ephemeral loopback-only endpoint and streamed to Package Manager because PRoot paths and the OEM's `/data/local/tmp` permissions were not usable by the installer. Endpoint was stopped afterwards. No uninstall, data clear or shared storage scan was performed.

- Package Manager install: `Success`.
- Installed identity: `dev.xiaom.watchfacemaker`, versionCode17, versionName0.9.2, minSdk26/targetSdk36.
- Installed `base.apk` SHA-256 matched the downloaded artifact exactly.
- `am start -W` returned `Status: ok`; Maker process and resumed activity were present. Targeted `AndroidRuntime:E` / `flutter:E` log read returned no errors during this observation.
- Accessibility Service was OFF. UIAutomator returned only the Minis overlay hierarchy, not reliable Maker nodes. No first-run agreements were accepted by automation.
- A subsequent read-only screen capture showed the actual 9 Pro photo editor with a selected time component, photograph, date, battery and centering controls. This confirms the editor was reached and visibly rendered, rather than only a successful activity launch. The active design had overlapping time/date; the user's in-progress project was not changed by automation.
- The complete phone new/edit/save/reopen/export flow is **not yet validated**. A screenshot is not evidence of persistence or export success, and CI widget tests do not replace that missing phone evidence.

## Minimum clock research progress

Independent field review found no candidate hour/minute byte error directly proven by the two supplied 9 Pro samples. New tests verify a minimum background+dynamic-time candidate on both canvases, exact widget source/bitfield/list references and decoded glyph/static RGBA equality. Local Maker non-UI suite: 61 passed; read-only audit synthetic tests: 4 passed. See `minimal-clock-research.md`.

These experiments do not enable device BIN export or installation. The tested samples and generated candidates still differ in face/style naming and image compression. No watch face was sent to a band and no firmware operation was performed. Signed APK delivery and app launch do not establish watch-face compatibility.
