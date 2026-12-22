import 'package:test/test.dart';

import 'sources.dart';

void main() {
  test('repository paths and imports agree across separators', () {
    expect(repositoryPath(r'lib\common\window.dart'), 'lib/common/window.dart');
    expect(repositoryPath('lib/common/window.dart'), 'lib/common/window.dart');
    for (final from in [r'lib\common\common.dart', 'lib/common/common.dart']) {
      expect(
        resolveRepositoryImport('../views/example.dart', from),
        'lib/views/example.dart',
      );
      expect(
        resolveRepositoryImport('package:fl_clash/common/window.dart', from),
        'lib/common/window.dart',
      );
      expect(resolveRepositoryImport('dart:io', from), 'dart:io');
    }
  });
}
