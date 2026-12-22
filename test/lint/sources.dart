import 'dart:io';

import 'package:path/path.dart' as p;

const sourceRoots = ['lib'];
const uiSourceRoots = [...sourceRoots, 'plugins/prism_ui/lib'];

String repositoryPath(String path) =>
    p.posix.normalize(p.relative(path).replaceAll(r'\', '/'));

String resolveRepositoryImport(String uri, String from) {
  if (uri.startsWith('package:fl_clash/')) {
    return 'lib/${uri.substring('package:fl_clash/'.length)}';
  }
  if (uri.startsWith('dart:') || uri.startsWith('package:')) return uri;
  return p.posix.normalize(
    p.posix.join(p.posix.dirname(repositoryPath(from)), uri),
  );
}

List<FileSystemEntity> sourceEntities([List<String> roots = sourceRoots]) => [
  for (final root in roots) ...Directory(root).listSync(recursive: true),
];
