import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/views/sky_ui/bridge.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Sky logs retain URL origins without subscription details', () {
    const redact = SkyUiBridge.publicLogMessage;
    expect(
      redact('read https://name:pass@example.org:8443/sub?key=private failed'),
      'read https://example.org:8443 failed',
    );
    expect(
      redact('GET HTTPS://[2001:db8::2]:8443/sub?key=private'),
      'GET https://[2001:db8::2]:8443',
    );
    expect(redact('resolver 192.0.2.1:53'), 'resolver 192.0.2.1:53');
  });

  test('Sky logs omit malformed URLs and tokens after punctuation', () {
    for (final url in [
      'https://[2001:db8::1]/private',
      'https://example.org:bad/private',
      'https://example.org/a,b)/private',
      'https:///private',
    ]) {
      expect(
        SkyUiBridge.publicLogMessage('GET $url failed'),
        isNot(contains('private')),
      );
    }
  });

  test('script changes apply only to the active supported profile', () {
    var profile = const Profile(id: 1, autoUpdateDuration: Duration.zero, scriptId: 3);
    var active = 1;
    var applies = 0;
    var writes = 0;
    bool set(int? id) => setSkyProfileScript(
      profile: profile,
      scriptId: id,
      currentProfileId: () => active,
      update: (_, value) { writes++; profile = profile.copyWith(scriptId: value); },
      apply: () => applies++,
    );
    expect(set(4), isTrue);
    expect(set(null), isTrue);
    expect(set(null), isTrue);
    expect((writes, applies), (2, 2));
    active = 2;
    expect(set(5), isTrue);
    expect((writes, applies), (3, 2));
    profile = profile.copyWith(type: ProfileType.custom);
    expect(set(6), isFalse);
    expect((writes, applies), (3, 2));
  });

  test('takeover dispatch preserves requested target when state changes', () async {
    final current = {'sysProxy': true, 'tun': true};
    final calls = <(String, bool)>[];
    Future<Object?> dispatch(String action, Map<String, Object?> args) async {
      expect(action, 'takeover');
      final key = args['key']! as String;
      final enabled = args['enabled']! as bool;
      calls.add((key, enabled));
      current[key] = enabled;
      return null;
    }
    for (final action in ['toggleSysProxy', 'toggleTun']) {
      await dispatchSkyTakeover(action, {'enabled': true}, dispatch);
      await dispatchSkyTakeover(action, {'enabled': true}, dispatch);
    }
    expect(current, {'sysProxy': true, 'tun': true});
    expect(calls, [('sysProxy', true), ('sysProxy', true), ('tun', true), ('tun', true)]);
  });

  test('interface refresh replaces removed devices and ignores older results', () async {
    final first = Completer<List<String>>();
    final second = Completer<List<String>>();
    var count = 0;
    final cache = SkyInterfaceCache(() => count++ == 0 ? first.future : second.future);
    final old = cache.refresh(mounted: () => true);
    final fresh = cache.refresh(mounted: () => true);
    second.complete(['USB']);
    await fresh;
    first.complete(['Ethernet']);
    await old;
    expect(cache.value, ['USB']);
  });

  test('superseded validation never uses an old cached device list', () async {
    final first = Completer<List<String>>();
    final second = Completer<List<String>>();
    var count = 0;
    final cache = SkyInterfaceCache(() {
      count++;
      if (count == 1) return Future.value(['removed']);
      return count == 2 ? first.future : second.future;
    });
    await cache.refresh(mounted: () => true);
    final validation = cache.refresh(mounted: () => true);
    final newer = cache.refresh(mounted: () => true);
    first.complete(['USB']);
    expect(await validation, isNull);
    expect(cache.value, ['removed']);
    second.complete(['USB']);
    expect(await newer, ['USB']);
    expect(cache.value, ['USB']);
  });
}
