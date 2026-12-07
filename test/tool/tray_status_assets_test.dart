import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import '../../tool/generate_status_icons.dart' as generator;

const _statuses = ['status_1', 'status_2', 'status_3', 'status_4'];
const _ring1 =
    'M 246,312 H 274 A 52,52 0 0 0 326,260 V 138 '
    'A 52,52 0 0 0 274,86 H 100 A 52,52 0 0 0 48,138 '
    'V 260 A 52,52 0 0 0 100,312 H 126';
const _ring2 =
    'M 386,200 H 412 A 52,52 0 0 1 464,252 V 374 '
    'A 52,52 0 0 1 412,426 H 238 A 52,52 0 0 1 186,374 '
    'V 252 A 52,52 0 0 1 238,200 H 266';

String _pngPath(String directory, String status, int scale) {
  final variant = scale == 1 ? '' : '$scale.0x/';
  return '$directory/$variant$status.png';
}

Future<Uint8List> _readPixels(Uint8List png, int size, String label) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      expect((image.width, image.height), (size, size), reason: label);
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
      final pixels = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      for (final corner in [0, size - 1, size * (size - 1), size * size - 1]) {
        expect(pixels[4 * corner + 3], 0, reason: '$label corner $corner');
      }
      expect(
        [for (var alpha = 3; alpha < pixels.length; alpha += 4) pixels[alpha]],
        contains(greaterThan(0)),
        reason: label,
      );
      return pixels;
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tray SVGs use the same small-size ring geometry', () {
    final path = RegExp(r'<path\s+d="([^"]+)"[^>]*>');
    final circle = RegExp(r'<circle\b[^>]*>');
    for (final name in ['glyph', ..._statuses]) {
      final svg = File('${generator.sourceDir}/$name.svg').readAsStringSync();
      expect(svg, contains('viewBox="0 0 512 512"'), reason: name);
      expect(svg, isNot(contains('<mask')), reason: name);
      final paths = path.allMatches(svg).toList();
      expect(
        paths.map((match) => match[1]),
        name == 'glyph' ? [_ring1, _ring2] : [_ring1, _ring1, _ring2, _ring2],
        reason: name,
      );
      for (final match in paths) {
        expect(match[0], contains('fill="none"'), reason: name);
        expect(match[0], contains('stroke-width="64"'), reason: name);
        expect(match[0], contains('stroke-linecap="butt"'), reason: name);
      }
      expect(circle.allMatches(svg).map((match) => match[0]), [
        if (name == 'status_4')
          '<circle cx="426" cy="426" r="76" fill="url(#dot)"/>',
      ], reason: name);
    }
  });

  test('Windows status ICOs contain all seven transparent frames', () async {
    const sizes = [16, 20, 24, 32, 40, 48, 64];
    final signatures = <String>{};
    for (final status in _statuses) {
      final path = '${generator.icoOutputDir}/$status.ico';
      final bytes = File(path).readAsBytesSync();
      final header = ByteData.sublistView(bytes);
      expect(header.getUint16(0, Endian.little), 0, reason: path);
      expect(header.getUint16(2, Endian.little), 1, reason: path);
      expect(header.getUint16(4, Endian.little), sizes.length, reason: path);
      for (final (index, size) in sizes.indexed) {
        final entry = 6 + index * 16;
        final label = '$path ${size}px';
        expect((bytes[entry], bytes[entry + 1]), (size, size), reason: label);
        final length = header.getUint32(entry + 8, Endian.little);
        final offset = header.getUint32(entry + 12, Endian.little);
        final pixels = await _readPixels(
          Uint8List.sublistView(bytes, offset, offset + length),
          size,
          label,
        );
        if (size == 16) {
          expect(signatures.add(base64Encode(pixels)), isTrue, reason: label);
        }
      }
    }
  });

  test('Unix status PNGs have four scales and distinct 1x pixels', () async {
    final signatures = <String>{};
    for (final status in _statuses) {
      for (final (index, size) in [18, 36, 54, 72].indexed) {
        final path = _pngPath(generator.pngOutputDir, status, index + 1);
        final pixels = await _readPixels(
          File(path).readAsBytesSync(),
          size,
          path,
        );
        if (index == 0) {
          expect(signatures.add(base64Encode(pixels)), isTrue, reason: path);
        }
      }
    }
  });

  test(
    'macOS templates are black, omit highlights and have distinct pixels',
    () async {
      for (final (index, size) in [18, 36, 54, 72].indexed) {
        final idlePath = _pngPath(
          generator.macosOutputDir,
          'status_1',
          index + 1,
        );
        final safePath = _pngPath(
          generator.macosOutputDir,
          'status_4',
          index + 1,
        );
        final idle = await _readPixels(
          File(idlePath).readAsBytesSync(),
          size,
          idlePath,
        );
        final safe = await _readPixels(
          File(safePath).readAsBytesSync(),
          size,
          safePath,
        );
        for (final (path, pixels) in [(idlePath, idle), (safePath, safe)]) {
          final colors = <int>{
            for (var p = 0; p < pixels.length; p += 4)
              if (pixels[p + 3] != 0) pixels[p] | pixels[p + 1] | pixels[p + 2],
          };
          expect(colors, {0}, reason: path);
        }
        final topHalf = (size ~/ 2) * size * 4;
        expect(
          Uint8List.sublistView(safe, 0, topHalf),
          Uint8List.sublistView(idle, 0, topHalf),
        );
        expect(safe, isNot(idle), reason: safePath);
      }
    },
  );
}
