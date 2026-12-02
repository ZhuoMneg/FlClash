import 'dart:io';

import 'package:fl_clash/views/sky_ui/view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('composes the bundled Sky UI prototype and host adapter', () async {
    final source = await File('design/sky-ui/app.js').readAsString();
    final adapter = await File('design/sky-ui/host.js').readAsString();
    const token = 'test-token';

    final script = composeSkyUiScript(source, adapter, token);

    expect(script, contains('const skyHostToken = "$token";'));
    expect(script, isNot(contains('const activitySamples =')));
  });
}
