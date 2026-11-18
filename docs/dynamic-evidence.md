# Experimental dynamic-source evidence

MIT Band 10 toolkit pinned at `015545f7cacfe8904812da438b950933e3937b9a`; original LICENSE and NOTICE are retained in `lib/src/features/maker/compiler/`. Reference files: `builder/nativeCore.ts`, `parser/binary.ts`, `parser/imageCodec.ts`, `parser/imageEncode.ts`, `core/dataSources.ts`.

The upstream data sources are reverse-engineered, not official Xiaomi format guarantees: hour `0811`, minute `1011`, year `0812`, month `1012`, day `1812`, battery `0841`, steps `0821`. Their byte order is preserved as shown. Number properties include digit count, leading-zero, alignment, spacing, a type-3 ten-image list reference and optional type-2 single-image unit reference.

## Verified implementation

`NativeSceneInput/Compiler/Inspector` support ordered static-image and dynamic-number elements, independent 0–9 lists per component, percent suffix, metadata validation, reserved-field and resource bounds, RGBA->BGRA conversion, 8MiB budget and corruption rejection. `MakerSceneRasterizer/ProjectSceneAdapter` turn real Band9/9Pro projects into this subset: time, three date formats, percent battery, steps, text, images and saved crop parameters.

Preview uses these same sprites, separators, anchors and painter order; straight-alpha resources are converted into temporary premultiplied RGBA only when compositing with Flutter. Device bytes remain straight BGRA as in the reference. This fixes opaque-black underlays and semi-transparent preview color differences. Unused history assets remain editable but are excluded from native resources.

## Independent reference-parser and decoder check

Executable source is archived at `docs/evidence/cross-check-maker-scene.ts` (run inside the pinned reference checkout, not as a product dependency). `maker_scene_rasterizer_test.dart`, when `MAKER_SCENE_DIR` is set, emits full experimental files plus expected raw RGBA SHA-256 manifests outside the repository and installation paths.

For each of `band9` and `band9pro`, `inspectWatchFace` returns zero warnings and seven dynamic data sources: 0811/1011/0812/1012/1812/0841/0821. Its independent `decodeImageBlock` and `decodeImageListBlock` decode 6 single-image resources, 70 digit frames and the preview; every raw-RGBA SHA-256 equals the Dart rasterizer's expected hash. Number source, x/y anchor and alignment also match. Captured results: `docs/evidence/scene-cross-check.jsonl`.

The focused CI on `1a0d0a3` passed 61 Maker tests and static analysis. It includes a real UI research export decoded by the strict reader, invalid-size rejection before file save, 360px phone layout, crop cancellation/no-write, and diagnostic repairs/undo. No APK/Gradle build was performed in this iteration.

## Limits

These results prove internal layout/resource consistency and agreement with the pinned reference implementation, not Band9/Band9Pro firmware acceptance. Static digital samples from these exact devices, import/render tests, failure recovery, resource limits and durable application signing are still required. Lua calculator samples do not prove static-widget compatibility. The UI exports only an explicitly labeled `.experimental.face` research candidate; device BIN remains unavailable and this code never invokes installation.
