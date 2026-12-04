import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';

import 'sources.dart';

const _typography = 'package:prism_ui/typography.dart';

// The code editor sizes its text from the editor font-size setting.
const _editorSizes = ['lib/pages/editor.dart', 'lib/features/editor/'];

final _textTheme = RegExp(r'\btextTheme\b');
final _fontSize = RegExp(r'\bfontSize:');
final _fontWeight = RegExp(r'\bfontWeight:');

bool _isGenerated(String path) =>
    path.contains('/generated/') ||
    path.endsWith('.g.dart') ||
    path.startsWith('lib/l10n/');

bool _skyFactoryProperty(String path, CompilationUnit unit, int offset) {
  if (path != 'lib/views/sky_ui/flutter/tokens/sky_theme.dart') return false;
  final node = nodeAt(unit, offset);
  final named = node?.thisOrAncestorOfType<NamedArgument>();
  final method = node?.thisOrAncestorOfType<MethodDeclaration>();
  final owner = node?.thisOrAncestorOfType<ClassDeclaration>();
  if (named == null ||
      method == null ||
      owner?.namePart.typeName.lexeme != 'SkyThemeData') {
    return false;
  }
  final constructor = named.parent?.parent;
  final isTextStyle = switch (constructor) {
    InstanceCreationExpression() =>
      constructor.constructorName.toSource() == 'TextStyle',
    MethodInvocation() =>
      constructor.target == null && constructor.methodName.name == 'TextStyle',
    _ => false,
  };
  if (!isTextStyle ||
      (constructor?.parent is! ReturnStatement &&
          constructor?.parent is! ExpressionFunctionBody)) {
    return false;
  }
  final allowed = switch (method.name.lexeme) {
    'textStyle' => {
      'fontSize: resolvedSize',
      'fontWeight: _fontWeight(weight)',
    },
    'monoTextStyle' => {
      'fontSize: size < 13 ? 13.0 : size',
      'fontWeight: _fontWeight(weight)',
    },
    _ => <String>{},
  };
  return allowed.contains(named.toSource());
}

void main() {
  test('Sky factory exceptions do not exempt other methods or pages', () {
    const source = '''
class SkyThemeData {
  void textStyle() { return TextStyle(fontSize: resolvedSize, fontWeight: _fontWeight(weight)); }
  void other() { TextStyle(fontSize: 99, fontWeight: FontWeight.w900); }
}''';
    final unit = parseString(content: source).unit;
    const path = 'lib/views/sky_ui/flutter/tokens/sky_theme.dart';
    expect(
      _skyFactoryProperty(path, unit, source.indexOf('fontSize:')),
      isTrue,
    );
    expect(
      _skyFactoryProperty(path, unit, source.lastIndexOf('fontSize:')),
      isFalse,
    );
    expect(
      _skyFactoryProperty(path, unit, source.lastIndexOf('fontWeight:')),
      isFalse,
    );
    expect(
      _skyFactoryProperty(
        'lib/views/other.dart',
        unit,
        source.indexOf('fontSize:'),
      ),
      isFalse,
    );
    const mixed = '''
class SkyThemeData {
  void textStyle() { return TextStyle(fontSize: resolvedSize, fontWeight: _fontWeight(weight)); Foo(fontSize: resolvedSize); TextStyle(fontSize: 99, fontWeight: FontWeight.w900); }
}''';
    final mixedUnit = parseString(content: mixed).unit;
    final sizes = _fontSize.allMatches(mixed).toList();
    final weights = _fontWeight.allMatches(mixed).toList();
    expect(sizes.map((m) => _skyFactoryProperty(path, mixedUnit, m.start)), [
      true,
      false,
      false,
    ]);
    expect(weights.map((m) => _skyFactoryProperty(path, mixedUnit, m.start)), [
      true,
      false,
    ]);
  });

  test('lib takes its text sizes from AppTextStyle', () {
    final offenders = <String>[];

    for (final entity in sourceEntities()) {
      final path = repositoryPath(entity.path);
      if (entity is! File || !path.endsWith('.dart') || _isGenerated(path)) {
        continue;
      }
      final checksSize = !_editorSizes.any(path.startsWith);
      final source = entity.readAsStringSync().replaceAll('\r\n', '\n');
      final lines = source.split('\n');
      final unit = path == 'lib/views/sky_ui/flutter/tokens/sky_theme.dart'
          ? parseString(content: source).unit
          : null;
      var offset = 0;
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (path != _typography && _textTheme.hasMatch(line)) {
          offenders.add(
            '$path:${i + 1} — reads a Material TextTheme slot; use an '
            'AppTextStyle from $_typography.',
          );
        }
        final invalidSize = _fontSize
            .allMatches(line)
            .any(
              (match) =>
                  unit == null ||
                  !_skyFactoryProperty(path, unit, offset + match.start),
            );
        if (checksSize && invalidSize) {
          offenders.add(
            '$path:${i + 1} — sets a font size outside prism_ui; use an '
            'AppTextStyle, or AppTextStyle.custom for a size off the scale.',
          );
        }
        final invalidWeight = _fontWeight
            .allMatches(line)
            .any(
              (match) =>
                  unit == null ||
                  !_skyFactoryProperty(path, unit, offset + match.start),
            );
        if (checksSize && invalidWeight) {
          offenders.add(
            '$path:${i + 1} — sets a font weight outside prism_ui; pass '
            'emphasized to AppTextStyle.of.',
          );
        }
        offset += line.length + 1;
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
