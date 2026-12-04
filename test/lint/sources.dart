import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

const sourceRoots = ['lib'];

AstNode? nodeAt(CompilationUnit unit, int offset) {
  final visitor = _NodeAt(offset);
  unit.accept(visitor);
  return visitor.node;
}

class _NodeAt extends GeneralizingAstVisitor<void> {
  _NodeAt(this.offset);
  final int offset;
  AstNode? node;

  @override
  void visitNode(AstNode current) {
    if (current.offset <= offset && offset < current.end) {
      node = current;
      current.visitChildren(this);
    }
  }
}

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

List<FileSystemEntity> sourceEntities() => [
  for (final root in sourceRoots) ...Directory(root).listSync(recursive: true),
];
