import 'dart:convert';

import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> validConfig() => {
  'host': '192.0.2.10',
  'pin': 'a' * 64,
  'token': 't' * 48,
  'privateKey': base64Encode(List.filled(32, 1)),
  'publicKey': base64Encode(List.filled(32, 2)),
  'ip': '10.203.77.2',
  'ipv6': 'fd42:203:77::2',
  'dns': '10.203.77.1',
};

Map<String, Object> fallbackConfig() => {
  'host': '198.51.100.20',
  'pin': 'b' * 64,
};

void main() {
  test('unconfigured settings never apply', () {
    const settings = NetworkTunnelSettings();
    expect(settings.appliesTo(null), isFalse);
    expect(settings.appliesTo(1), isFalse);
    expect(isNetworkTunnelEmpty(settings), isTrue);
    expect(
      isNetworkTunnelEmpty(settings.copyWith(enabled: false, extension: false)),
      isTrue,
    );
    expect(
      isNetworkTunnelEmpty(settings.copyWith(interfaceName: 'Ethernet')),
      isFalse,
    );
    expect(isNetworkTunnelEmpty(settings.copyWith(profileId: 1)), isFalse);
    expect(isValidNetworkTunnelSettings(settings), isFalse);
  });

  test('strict decoding distinguishes empty settings from port-only data', () {
    expect(
      decodeNetworkTunnelSettings(jsonDecode('{}'), allowEmpty: true),
      const NetworkTunnelSettings(),
    );
    for (final port in [0, 12345]) {
      expect(isNetworkTunnelEmpty(NetworkTunnelSettings(port: port)), isFalse);
      expect(
        () => decodeNetworkTunnelSettings({'port': port}, allowEmpty: true),
        throwsFormatException,
      );
    }
    expect(
      () => decodeNetworkTunnelSettings({
        ...validConfig(),
        'profileId': 1.5,
      }, allowEmpty: true),
      throwsFormatException,
    );
  });

  test('import binds to selected profile and enables switches', () {
    final settings = parseNetworkTunnelImport(
      jsonEncode({
        ...validConfig(),
        'profileId': 999,
        'enabled': false,
        'extension': false,
      }),
      42,
    );
    expect(settings.appliesTo(42), isTrue);
    expect(settings.appliesTo(999), isFalse);
    expect(settings.enabled && settings.extension, isTrue);
    expect(settings.port, 27034);
    expect(isValidNetworkTunnelSettings(settings), isTrue);
    expect(settings.fallbacks, isEmpty);
    expect(settings.toString(), isNot(contains(settings.privateKey)));
    expect(settings.toString(), isNot(contains(settings.token)));
    final disabled = settings.copyWith(enabled: false, extension: false);
    expect(NetworkTunnelSettings.fromJson(disabled.toJson()), disabled);
  });

  test('fallbacks keep their order and defaults through JSON round-trip', () {
    final override = {
      ...fallbackConfig(),
      'host': '203.0.113.20',
      'port': 27035,
      'token': 'f' * 40,
    };
    final settings = parseNetworkTunnelImport(
      jsonEncode({
        ...validConfig(),
        'fallbacks': [fallbackConfig(), override],
      }),
      42,
    );
    final first = settings.fallbacks.first;
    expect(first.host, '198.51.100.20');
    expect(first.port, 27034);
    expect(first.token, isEmpty);
    expect(settings.fallbacks.last.toJson(), override);
    expect(
      settings.fallbacks.last.toString(),
      isNot(contains(override['token'])),
    );
    expect(settings.toJson()['fallbacks'], [first.toJson(), override]);
    expect(NetworkTunnelSettings.fromJson(settings.toJson()), settings);
    expect(
      NetworkTunnelSettings.fromJson(
        jsonDecode(jsonEncode(settings)) as Map<String, dynamic>,
      ),
      settings,
    );
  });

  test('main token bounds are UTF-8 bytes as in the directory protocol', () {
    NetworkTunnelSettings parse(String token) => parseNetworkTunnelImport(
      jsonEncode({...validConfig(), 'token': token}),
      1,
    );
    expect(parse('é' * 20).enabled, isTrue);
    expect(parse('é' * 256).enabled, isTrue);
    expect(() => parse('é' * 19), throwsFormatException);
    expect(() => parse('é' * 257), throwsFormatException);
  });

  test('reject invalid fallbacks with FormatException', () {
    for (final fallbacks in [
      'invalid',
      [null],
      List.filled(5, fallbackConfig()),
      for (final change in [
        {'host': '192.168.1.1'},
        {'host': '198.051.100.20'},
        {'host': 1},
        {'port': 0},
        {'port': 65536},
        {'port': 27034.0},
        {'port': '27034'},
        {'pin': 'x' * 64},
        {'pin': '${'b' * 64}\n'},
        {'token': 'é' * 39},
        {'token': 't' * 513},
        {'token': '${'t' * 40}\r'},
        {'token': false},
      ])
        [
          {...fallbackConfig(), ...change},
        ],
    ]) {
      expect(
        () => parseNetworkTunnelImport(
          jsonEncode({...validConfig(), 'fallbacks': fallbacks}),
          1,
        ),
        throwsFormatException,
      );
    }
  });

  test('malformed tunnel JSON never travels with the exception', () {
    const text = '{"privateKey":"test-marker",';
    expect(
      () => parseNetworkTunnelImport(text, 1),
      throwsA(
        isA<FormatException>()
            .having((error) => error.source, 'source', isNull)
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains('test-marker')),
            ),
      ),
    );
  });

  test('pasted tunnel JSON follows the file limit in UTF-8 bytes', () {
    final config = {...validConfig(), 'interface': '接口'};
    final padding = 65536 - utf8.encode(jsonEncode(config)).length;
    String input(int extra) =>
        jsonEncode({...config, 'interface': '接口${'a' * (padding + extra)}'});
    expect(parseNetworkTunnelImport(input(0), 1).enabled, isTrue);
    expect(() => parseNetworkTunnelImport(input(1), 1), throwsFormatException);
  });

  test('reject malformed imports without exposing their contents', () {
    for (final bad in [
      {'privateKey': 'invalid'},
      {'ipv6': '127.0.0.1'},
      {'port': 0},
      {'port': 27034.5},
      {'pin': 'no'},
      {'token': '${'x' * 48}\n'},
      {'dns': 'example.com'},
      {'ip': '127.0.0.1'},
      {'dns': '169.254.1.1'},
      {'ip': '0.0.0.0'},
      {'dns': '224.0.0.1'},
      {'ipv6': '::'},
      {'ipv6': '::1'},
      {'ipv6': 'fe80::1'},
      {'ipv6': 'fe90::1'},
      {'ipv6': 'ff02::1'},
      {'ipv6': '::ffff:127.0.0.1'},
      {'privateKey': base64Encode(List.filled(32, 1)).replaceAll('=', '')},
    ]) {
      expect(
        () =>
            parseNetworkTunnelImport(jsonEncode({...validConfig(), ...bad}), 1),
        throwsA(isA<FormatException>()),
      );
    }
  });

  test('reject directory addresses the core cannot use', () {
    for (final host in [
      '0.1.1.1',
      '10.0.0.1',
      '100.64.0.1',
      '100.127.255.254',
      '127.0.0.1',
      '169.254.1.1',
      '172.16.0.1',
      '192.168.6.1',
      '198.18.0.1',
      '198.19.255.254',
      '224.0.0.1',
      '255.255.255.255',
    ]) {
      expect(
        () => parseNetworkTunnelImport(
          jsonEncode({...validConfig(), 'host': host}),
          1,
        ),
        throwsA(isA<FormatException>()),
        reason: host,
      );
    }
    for (final host in ['100.63.255.254', '100.128.0.1', '172.32.0.1']) {
      expect(
        parseNetworkTunnelImport(
          jsonEncode({...validConfig(), 'host': host}),
          1,
        ).host,
        host,
      );
    }
  });
}
