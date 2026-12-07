import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';

import 'src/icons/ico.dart';

const sourceDir = 'assets_source/images/icon';
const pngOutputDir = 'assets/images/tray/unix';
const icoOutputDir = 'assets/images/tray/windows';
const macosOutputDir = 'assets/images/tray/macos';
const statusIconNames = ['status_1', 'status_2', 'status_3', 'status_4'];
const macosStatusIconSources = {
  'status_1': '$sourceDir/glyph.svg',
  'status_4': '$sourceDir/status_4.svg',
};
const trayBaseSize = 18;
const trayScales = [1, 2, 3, 4];
const appIconSource = 'assets/images/icon.png';
const appIconOutput = 'windows/runner/resources/app_icon.ico';

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addFlag('tray-only', negatable: false)
    ..addFlag('windows-only', negatable: false)
    ..addOption('resvg');
  final ArgResults options;
  try {
    options = parser.parse(args);
    if (options.rest.isNotEmpty || options.option('resvg') == '') {
      throw const FormatException('Invalid icon generator arguments');
    }
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(
        'Usage: dart tool/generate_status_icons.dart '
        '[--tray-only | --windows-only] [--resvg <path>]',
      );
    exitCode = 1;
    return;
  }
  final windowsOnly = options.flag('windows-only');
  final resvgPath = options.option('resvg');
  final rsvgConvert = resvgPath == null
      ? await _findExecutable('rsvg-convert')
      : null;
  final executable = resvgPath ?? rsvgConvert ?? await _findExecutable('resvg');
  if (executable == null) {
    stderr.writeln('Install rsvg-convert or resvg, or pass --resvg <path>.');
    exitCode = 1;
    return;
  }

  final tempDir = await Directory.systemTemp.createTemp('status_icons_');
  final renderer = _Renderer(executable, tempDir, resvg: rsvgConvert == null);
  try {
    for (final name in statusIconNames) {
      final source = File('$sourceDir/$name.svg');
      if (!source.existsSync()) {
        stderr.writeln('Missing source SVG: ${source.path}');
        exitCode = 1;
        return;
      }
      if (!windowsOnly) {
        await _writeTrayVariants(renderer, source, name, pngOutputDir);
      }
      await _writeIco(
        renderer,
        source,
        File('$icoOutputDir/$name.ico'),
        sizes: trayIcoSizes,
      );
    }
    if (windowsOnly) return;
    for (final MapEntry(key: name, value: path)
        in macosStatusIconSources.entries) {
      final source = File(path);
      if (!source.existsSync()) {
        stderr.writeln('Missing source SVG: ${source.path}');
        exitCode = 1;
        return;
      }
      await _writeTrayVariants(
        renderer,
        await renderer.monochrome(source),
        name,
        macosOutputDir,
      );
    }
    if (!options.flag('tray-only')) {
      final appIcon = await renderer.wrapRaster(File(appIconSource));
      await _writeIco(renderer, appIcon, File(appIconOutput));
    }
  } on ProcessException catch (error) {
    stderr.writeln(error.message);
    exitCode = error.errorCode == 0 ? 1 : error.errorCode;
  } finally {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

Future<void> _writeTrayVariants(
  _Renderer renderer,
  File source,
  String name,
  String outputDir,
) async {
  for (final scale in trayScales) {
    final directory = scale == 1 ? outputDir : '$outputDir/$scale.0x';
    await Directory(directory).create(recursive: true);
    final output = File('$directory/$name.png');
    await output.writeAsBytes(
      await renderer.render(source, trayBaseSize * scale),
    );
    stdout.writeln('Generated ${output.path}');
  }
}

Future<void> _writeIco(
  _Renderer renderer,
  File source,
  File output, {
  List<int> sizes = icoSizes,
}) async {
  final entries = [
    for (final size in sizes)
      IcoEntry(size: size, png: await renderer.render(source, size)),
  ];
  await output.parent.create(recursive: true);
  await output.writeAsBytes(buildIco(entries));
  stdout.writeln('Generated ${output.path}');
}

Future<String?> _findExecutable(String executable) async {
  final result = await Process.run(Platform.isWindows ? 'where.exe' : 'which', [
    executable,
  ]);
  if (result.exitCode != 0) {
    return null;
  }
  return (result.stdout as String).trim().split(RegExp(r'\r?\n')).first;
}

class _Renderer {
  _Renderer(this.executable, this.tempDir, {required this.resvg});

  final String executable;
  final Directory tempDir;
  final bool resvg;
  int _sequence = 0;

  Future<Uint8List> render(File source, int size) async {
    final output = File('${tempDir.path}/${_sequence++}-$size.png');
    final args = [
      '-w',
      '$size',
      '-h',
      '$size',
      if (!resvg) ...['-o', output.path],
      source.path,
      if (resvg) output.path,
    ];
    final result = await Process.run(executable, args);
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        args,
        'Failed to render ${source.path} at ${size}px\n${result.stderr}',
        result.exitCode,
      );
    }
    return output.readAsBytes();
  }

  // librsvg only follows image references inside the SVG's own directory, so
  // the raster is copied next to its wrapper before rendering.
  Future<File> wrapRaster(File raster) async {
    final copy = await raster.copy('${tempDir.path}/${_basename(raster)}');
    final wrapper = File('${tempDir.path}/${_basename(raster)}.svg');
    await wrapper.writeAsString(
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'xmlns:xlink="http://www.w3.org/1999/xlink" '
      'width="256" height="256" viewBox="0 0 256 256">'
      '<image xlink:href="${_basename(copy)}" width="256" height="256"/>'
      '</svg>',
    );
    return wrapper;
  }

  Future<File> monochrome(File source) async {
    final copy = File('${tempDir.path}/mono-${_basename(source)}');
    await copy.writeAsString(
      (await source.readAsString())
          .replaceAll(
            RegExp(r'<path\b[^>]*\bstroke="url\(#s[12]\)"[^>]*/>'),
            '',
          )
          .replaceAllMapped(
            RegExp(r'\b(fill|stroke)="(?!none")[^"]*"'),
            (match) => '${match[1]}="#000000"',
          ),
    );
    return copy;
  }

  String _basename(File file) => file.uri.pathSegments.last;
}
