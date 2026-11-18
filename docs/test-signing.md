# Maker fixed test signing

The manually triggered `release.yml` continues to build a **debug test APK**, not a production release. After the full existing checks pass, a narrowly scoped step re-signs that debug APK with the independent Maker test key and verifies the pinned certificate, APK v2 signature, ZIP alignment, package/version and ARM64 contents. Signing credentials are not available to the preceding build/test steps.

Public certificate SHA-256:

`3f979c004c409c3de0467916a5ba1db8a69ee21b9a4889ae039de266f23f3cdc`

The certificate pin is checked in at `tool/maker_test_certificate.sha256`. A mismatch, missing key, extra signer, or missing v2 signature fails closed. Repository Actions Secrets `MAKER_TEST_KEYSTORE_B64` and `MAKER_TEST_STORE_PASSWORD` hold the dedicated test material; neither is in source, logs, artifacts, or this document. A restricted backup is kept outside the repository in the operator's shared project storage. Do not rotate/regenerate this key silently or reuse another app's release key.

This provides continuity for subsequent builds using this pin; it does **not** match earlier 0.9.0/0.9.1 ephemeral CI debug certificates. Do not automatically uninstall an existing Maker app or clear its data to bypass Android signature checks. Export existing projects before any user-approved migration. The original Studio identity and signing material remain untouched.

The application remains debuggable. This is not a production signing commitment or device watch-face compatibility certification. APK files do not install a watch face automatically, and the Maker editor's device BIN export remains disabled until separately verified.
