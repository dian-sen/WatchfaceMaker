# Image codec format investigation

This is a research-only codec subset. It is not connected to watch-face export, BIN packaging, installation, or device flashing. Passing these checks does not establish that newly generated watch faces install or work on Band 9 / Band 9 Pro.

## What is implemented

- Palette-indexed sign `0x10`, BGRA sign `0`, RGB565 sign `3`, and RGB565+alpha sign `6` decoding; RLE-v2 palette packets and RLE-v1 true-color repeat and literal packets.
- Single-image compressed flags in byte 1; compressed-list mode/count fields in their separate header bytes.
- Compressed lists can be encoded explicitly with either observed length convention: `includesTable` matches the pinned reference encoder; `excludesTable` matches both locally supplied Band 9 Pro sample files. Decoding accepts either only when the isolated block length and frame lengths agree exactly. No claim is made that the two conventions are interchangeable in a device runtime.
- Per-image 1 MP limit, 8 MiB block limit, and 16 MiB aggregate decoded RGBA budget.

Other image-sign variants are not supported. Preserve the source resources and do not use this subset to rewrite user BINs.

## Verification

The pinned `band10-toolkit` reference is commit `015545f7cacfe8904812da438b950933e3937b9a` (MIT; see `LICENSE.band10-toolkit` and `NOTICE`). Its `tests/rle.test.ts` and `tests/imageCodec.test.ts` pass (18 tests). Local fixed-vector tests compare exact encoded lengths, header bytes and SHA-256 output against that reference encoder, in addition to synthetic RLE1 BPP/literal and memory-budget cases.

With the two user-provided archives retained outside the repository, run:

```sh
BAND9PRO_FIXTURE_DIR=/var/minis/workspace/band9pro-user-samples \
  /opt/flutter-3.47.9/bin/flutter test --no-pub \
  test/features/maker/smart_band_image_codec_test.dart \
  test/features/maker/smart_band_image_codec_vectors_test.dart \
  test/features/maker/band9pro_private_fixture_test.dart
```

The private fixture test skips explicitly when `BAND9PRO_FIXTURE_DIR` is absent. It locates each definition by its stored ID within that face's type table (ID is not a slot number), checks reference RGBA hashes for every static image and every list frame, asserts inventory counts, and round-trips list pixels. On the current two local samples, this covered 13 static images, 31 lists, and 260 frames with matching hashes. Raw archives, resource BIN contents, and decoded images are not checked into this repository.

No APK, package, device write, or install was produced or attempted as part of this investigation.
