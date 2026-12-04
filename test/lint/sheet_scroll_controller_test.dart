import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';

import 'sources.dart';

final _plainController = RegExp(r'\bScrollController\(');

final _primaryOptOut = RegExp(r'\bprimary:\s*false\b');

const _allowed = {
  // A drag on the editor's completion overlay must never move a sheet.
  'lib/features/editor/completion_popup.dart',
  // Nor a drag along the proxies group chips, which run across the sheet.
  'lib/views/proxies/group_tabs.dart',
};

int _lineOf(String source, int offset) =>
    '\n'.allMatches(source.substring(0, offset)).length + 1;

bool _ownedSkyController(String path, CompilationUnit unit, int offset) {
  final node = nodeAt(unit, offset);
  final field = node?.thisOrAncestorOfType<VariableDeclaration>();
  final declaration = node?.thisOrAncestorOfType<FieldDeclaration>();
  final owner = node?.thisOrAncestorOfType<ClassDeclaration>();
  if (field == null || declaration == null || owner == null) return false;
  final key = '$path#${owner.namePart.typeName.lexeme}#${field.name.lexeme}';
  return const {
        'lib/views/sky_ui/flutter/pages/sky_activity_page.dart#_AnchoredActivityListState#_scroll',
        'lib/views/sky_ui/flutter/pages/sky_activity_page.dart#_LogsDrawerState#_scroll',
        'lib/views/sky_ui/flutter/pages/sky_profiles_page.dart#_YamlDrawerState#_vertical',
        'lib/views/sky_ui/flutter/pages/sky_profiles_page.dart#_YamlDrawerState#_horizontal',
      }.contains(key) &&
      field.initializer?.offset == offset;
}

void main() {
  test('owned Sky fields do not exempt other controllers or sheets', () {
    const source = '''
class _LogsDrawerState {
  final _scroll = ScrollController(keepScrollOffset: false);
  final other = ScrollController();
  void build() { SingleChildScrollView(primary: false); }
}''';
    final unit = parseString(content: source).unit;
    const path = 'lib/views/sky_ui/flutter/pages/sky_activity_page.dart';
    expect(
      _ownedSkyController(path, unit, source.indexOf('ScrollController(')),
      isTrue,
    );
    expect(
      _ownedSkyController(path, unit, source.lastIndexOf('ScrollController(')),
      isFalse,
    );
    expect(_primaryOptOut.hasMatch(source), isTrue);
    expect(
      _ownedSkyController(
        'lib/views/other.dart',
        unit,
        source.indexOf('ScrollController('),
      ),
      isFalse,
    );
  });

  test('scroll views in lib let a bottom sheet take their drags', () {
    final offenders = <String>[];

    for (final entity in sourceEntities()) {
      if (entity is! File ||
          !entity.path.endsWith('.dart') ||
          repositoryPath(entity.path).contains('/generated/')) {
        continue;
      }
      final path = repositoryPath(entity.path);
      if (_allowed.contains(path)) {
        continue;
      }
      final source = entity.readAsStringSync();
      final unit = path.startsWith('lib/views/sky_ui/flutter/pages/')
          ? parseString(content: source).unit
          : null;
      for (final match in _plainController.allMatches(source)) {
        if (unit != null && _ownedSkyController(path, unit, match.start)) {
          continue;
        }
        offenders.add(
          '$path:${_lineOf(source, match.start)} — a plain ScrollController '
          'never hands a drag to the bottom sheet around it; use '
          'sheetScrollController(context).',
        );
      }
      for (final match in _primaryOptOut.allMatches(source)) {
        offenders.add(
          '$path:${_lineOf(source, match.start)} — primary: false scrolls '
          'with a controller of its own, which never hands a drag to the '
          'bottom sheet around it; pass sheetScrollController(context).',
        );
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
