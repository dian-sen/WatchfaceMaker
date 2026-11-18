import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';

void main() {
  final root = Platform.environment['BAND9PRO_FIXTURE_DIR'];
  test(
    'both private Band9Pro BINs: every image/frame matches reference RGBA hash',
    () {
      final fixtureRoot = root;
      if (fixtureRoot == null) return;
      for (var sample = 1; sample <= 2; sample++) {
        final sampleDir = '$fixtureRoot/sample$sample';
        final decodedDir = '$fixtureRoot/decoded-sample$sample';
        final bin = File('$sampleDir/resource.bin').readAsBytesSync();
        final report = jsonDecode(
          File('$decodedDir/decoded-manifest.json').readAsStringSync(),
        );
        final data = ByteData.sublistView(bin);
        var imageCount = 0, listCount = 0, frameCount = 0;
        for (var fi = 0; fi < (report['faces'] as List).length; fi++) {
          final face = report['faces'][fi];
          final sections = face['face']['sections'];

          List<int> block(int type, int id) {
            final section = sections['$type'];
            final count = section['count'] as int;
            final table = section['offset'] as int;
            for (var slot = 0; slot < count; slot++) {
              final definition = table + slot * 16;
              if (data.getUint16(definition, Endian.little) == id) {
                final offset = data.getUint32(definition + 8, Endian.little);
                final length = data.getUint32(definition + 12, Endian.little);
                if (offset > bin.length || length > bin.length - offset) {
                  throw StateError('type$type id$id exceeds BIN');
                }
                return bin.sublist(offset, offset + length);
              }
            }
            throw StateError(
              'sample$sample face$fi type$type definition id$id missing',
            );
          }

          final images = (face['elements'] as List).where(
            (e) => e['type'] == 'image',
          );
          for (final meta in images) {
            final id = meta['index'] as int;
            final decoded = SmartBandImageCodec.decodeImage(block(2, id));
            expect(
              sha256.convert(decoded.rgba).toString(),
              meta['sha256'],
              reason: 'sample$sample face$fi image$id',
            );
            imageCount++;
          }

          final lists = (face['elements'] as List).where(
            (e) => e['type'] == 'image-list',
          );
          for (final meta in lists) {
            final id = meta['index'] as int;
            final frames = (() {
              try {
                return SmartBandImageCodec.decodeList(block(3, id));
              } catch (e) {
                throw StateError('sample$sample face$fi list$id: $e');
              }
            })();
            final refs = meta['frames'] as List;
            expect(
              frames.length,
              refs.length,
              reason: 'sample$sample face$fi list$id frame count',
            );
            for (var i = 0; i < frames.length; i++) {
              expect(
                sha256.convert(frames[i].rgba).toString(),
                refs[i]['sha256'],
                reason: 'sample$sample face$fi list$id frame$i',
              );
            }
            final roundtrip = SmartBandImageCodec.decodeList(
              SmartBandImageCodec.encodeList(
                frames,
                lengthConvention: SmartBandListLengthConvention.excludesTable,
              ).bytes,
            );
            expect(
              roundtrip.map((f) => f.rgba).toList(),
              frames.map((f) => f.rgba).toList(),
            );
            listCount++;
            frameCount += frames.length;
          }
        }
        expect(
          imageCount,
          sample == 1 ? 11 : 2,
          reason: 'sample$sample images',
        );
        expect(listCount, sample == 1 ? 15 : 16, reason: 'sample$sample lists');
        expect(
          frameCount,
          sample == 1 ? 128 : 132,
          reason: 'sample$sample frames',
        );
      }
    },
    skip: root == null ? 'private fixture not configured' : false,
  );
}
