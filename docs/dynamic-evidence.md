# Experimental dynamic-source evidence

MIT Band 10 toolkit source pinned at `015545f7cacfe8904812da438b950933e3937b9a`; original LICENSE and NOTICE retained.

The upstream `core/dataSources.ts` labels all relevant IDs as reverse-engineered, not official Xiaomi documentation: hour `0811`, minute `1011`, year `0812`, month `1012`, day `1812`, battery `0841`, steps `0821`. Number properties provide digit count, two-byte source, leading-zero flag, left/center/right alignment and spacing. Unit image-list references are separate single-image references.

The experimental Dart scene subset supports background, static images and dynamic digit-list widgets with the listed sources, but does not certify any Mi Band device. Its uncompressed raw BGRA list blocks are accepted by the pinned toolkit's independent TypeScript `inspectWatchFace` parser without warnings; that parser recognizes year/month/day/battery/steps and their digit counts. Candidate output is not offered to install or written as a normal `.face` product download.

Limitations: no Band 9/9 Pro static-digital golden sample establishes this exact element layout, style flags or firmware acceptance. Lua calculator samples are not equivalent. Font rasterization and dates' two/four-digit layout require project-adapter and pixel validation. Real-firmware import/render and rollback testing are mandatory before changing the UI's `BIN unavailable` status.
