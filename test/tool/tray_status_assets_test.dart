import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import '../../tool/generate_status_icons.dart' as generator;
import '../../tool/src/icons/ico.dart';

int _u16(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32(Uint8List bytes, int offset) =>
    _u16(bytes, offset) | (_u16(bytes, offset + 2) << 16);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows tray sources preserve the approved two-ring paths', () {
    final path = RegExp(r'<path\s+d="([^"]+)"');
    List<String> paths(String file) => path
        .allMatches(File(file).readAsStringSync())
        .map((match) => match.group(1)!)
        .toList();
    final original = paths(generator.windowsStatusIconSources['status_2']!);
    expect(original.length, 4);
    for (final status in ['status_1', 'status_3']) {
      expect(paths(generator.windowsStatusIconSources[status]!), [
        original[0],
        original[2],
      ]);
    }
  });

  test('Windows status ICOs contain distinct transparent frames', () async {
    final signatures = <List<int>>[];
    for (final status in ['status_1', 'status_2', 'status_3']) {
      final bytes = File(
        '${generator.icoOutputDir}/$status.ico',
      ).readAsBytesSync();
      expect(_u16(bytes, 2), 1);
      expect(_u16(bytes, 4), trayIcoSizes.length);
      for (var i = 0; i < trayIcoSizes.length; i++) {
        final at = 6 + i * 16;
        final size = trayIcoSizes[i];
        expect(bytes[at], size);
        expect(bytes[at + 1], size);
        final length = _u32(bytes, at + 8);
        final offset = _u32(bytes, at + 12);
        final codec = await ui.instantiateImageCodec(
          bytes.sublist(offset, offset + length),
        );
        final frame = await codec.getNextFrame();
        final image = frame.image;
        expect((image.width, image.height), (size, size));
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        expect(pixels[3], 0);
        expect([
          for (var p = 3; p < pixels.length; p += 4) pixels[p],
        ], contains(greaterThan(0)));
        if (size == 16) signatures.add(List<int>.from(pixels));
        image.dispose();
        codec.dispose();
      }
    }
    expect(signatures[0], isNot(signatures[1]));
    expect(signatures[1], isNot(signatures[2]));
    expect(signatures[0], isNot(signatures[2]));
  });
}
