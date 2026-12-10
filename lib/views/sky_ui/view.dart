import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

@visibleForTesting
String composeSkyUiScript(String source, String adapter, String token) {
  const cut = '  const activitySamples =';
  const open = '/* sky-source\n';
  const close = '\n*/';
  final prototype = source.replaceAll('\r\n', '\n');
  final host = adapter.replaceAll('\r\n', '\n');
  final start = prototype.indexOf(cut);
  final end = host.indexOf(close);
  if (start < 0 || !host.startsWith(open) || end < 0) {
    throw const FormatException('Unexpected Sky UI source layout');
  }
  var script = prototype.substring(0, start);
  final replacements = jsonDecode(host.substring(open.length, end)) as List;
  for (final entry in replacements.cast<List>()) {
    final from = entry[0] as String;
    if (!script.contains(from)) {
      throw const FormatException('Sky UI source and adapter differ');
    }
    script = script.replaceAll(from, entry[1] as String);
  }
  return '$script  const skyHostToken = ${jsonEncode(token)};\n$host';
}
