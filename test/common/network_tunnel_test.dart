import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final settings = NetworkTunnelSettings(
    host: '203.0.113.10',
    pin: '0' * 64,
    token: 'test' * 10,
    privateKey: '${'A' * 43}=',
    publicKey: '${'B' * 42}A=',
    ip: '10.11.12.2',
    dns: '10.11.12.1',
    profileId: 7,
  );

  test('Concord keys must be canonical Base64 encoding 32 bytes', () {
    expect(isValidNetworkTunnelSettings(settings), isTrue);
    for (final key in [
      '${'B' * 43}=',
      '\n${settings.publicKey}',
      'not a key',
    ]) {
      expect(
        isValidNetworkTunnelSettings(settings.copyWith(publicKey: key)),
        isFalse,
      );
    }
  });

  test('the relay follows the selected profile and enabled switch', () {
    expect(activeNetworkTunnel(settings, 7), settings);
    expect(activeNetworkTunnel(settings, 8), isNull);
    expect(activeNetworkTunnel(settings.copyWith(enabled: false), 7), isNull);
  });

  test('only disabling the extension removes the WG route', () {
    final stopped = settings.copyWith(enabled: false);
    expect(networkTunnelExtension(stopped, 7), stopped);
    expect(networkTunnelExtension(stopped, 8), isNull);
    expect(networkTunnelExtension(null, 7), isNull);
    expect(
      networkTunnelExtension(stopped.copyWith(extension: false), 7),
      isNull,
    );
    expect(
      activeNetworkTunnel(settings.copyWith(extension: false), 7),
      isNotNull,
    );
  });

  Map<String, dynamic> chained(Map<String, dynamic> group) => {
    'proxies': [
      {'name': 'Node', 'type': 'socks5', 'dialer-proxy': 'Via'},
      {'name': 'Upstream', 'type': 'http'},
    ],
    'proxy-groups': [
      {'name': 'Via', 'type': 'select', ...group},
    ],
  };

  test('Concord key aliases cannot override the checked dialer', () {
    for (final field in ['dialer_proxy', 'Dialer-Proxy', 'DIALER_PROXY']) {
      final raw = <String, dynamic>{
        'proxies': [
          {'name': 'A', 'type': 'http', field: 'DIRECT', 'dialer-proxy': 'A'},
        ],
      };
      applyNetworkTunnel(raw, settings);
      final node = (raw['proxies'] as List).first as Map;
      expect(node.containsKey(field), isFalse);
      expect(node['dialer-proxy'], networkTunnelOutbound);
    }
  });

  test('Concord boolean aliases cannot expand a dialer to a direct node', () {
    for (final flag in ['true', '  YES ', 'On', '1', 't', 'Y', 1, -2, true]) {
      final raw = chained({
        'proxies': ['Upstream'],
        'Include-All-Proxies': flag,
        'filter': r'^D$',
      });
      (raw['proxies'] as List).add({'name': 'D', 'type': 'direct'});
      expect(() => applyNetworkTunnel(raw, settings), throwsFormatException);
    }
  });

  test('Unicode regex differences cannot add an unchecked direct node', () {
    final raw = chained({'include-all': true, 'filter': r'^\w+$'});
    final nodes = raw['proxies'] as List;
    nodes.first['name'] = 'Node-A';
    nodes.add({'name': '直连', 'type': 'direct'});
    applyNetworkTunnel(raw, settings);
    expect((raw['proxy-groups'] as List).single['proxies'], ['Upstream']);
  });

  test('only verified static members are handed to the dialer', () {
    final raw = chained({'include-all': 'yes', 'filter': r'^Upstream$'});
    applyNetworkTunnel(raw, settings);
    final via = (raw['proxy-groups'] as List).single;
    expect(via['proxies'], ['Upstream']);
    expect(via['include-all'], isFalse);
    expect(via['include-all-proxies'], isFalse);
    expect(via['empty-fallback'], 'REJECT');
  });

  test('empty dialer groups cannot fall back to a direct connection', () {
    for (final selection in [
      {'include-all-proxies': true, 'filter': r'^Upstream$'},
      {
        'proxies': ['Upstream'],
        'empty-fallback': 'DIRECT',
      },
    ]) {
      final config = chained(selection);
      (config['proxies'] as List).last['type'] = 'zerotier';
      (config['proxy-groups'] as List).add({
        'name': 'Normal',
        'type': 'select',
        'proxies': ['DIRECT'],
      });
      applyNetworkTunnel(config, settings);
      final groups = config['proxy-groups'] as List;
      expect(groups.first['empty-fallback'], 'REJECT');
      expect(groups.last.containsKey('empty-fallback'), isFalse);
    }
  });

  test('direct, missing, empty and recursive dialer groups are rejected', () {
    for (final members in [
      ['DIRECT', 'Upstream'],
      ['Node'],
      ['missing'],
      <String>[],
    ]) {
      final raw = chained({'proxies': members});
      expect(() => applyNetworkTunnel(raw, settings), throwsFormatException);
      expect(raw.toString(), isNot(contains(settings.privateKey)));
    }
  });

  test(
    'a filtered dialer group still routes through its original upstream',
    () {
      for (final options in <Map<String, dynamic>>[
        {'include-all': true, 'filter': r'^Upstream$'},
        {'include-all-proxies': true, 'exclude-type': 'socks5'},
        {'include-all': true, 'exclude-filter': r'^Node$`^Unused$'},
        {
          'proxies': ['Upstream', 'DIRECT'],
          'exclude-filter': r'^DIRECT$',
        },
      ]) {
        final raw = chained(options);
        applyNetworkTunnel(raw, settings);
        final nodes = raw['proxies'] as List;
        expect(nodes.first['dialer-proxy'], 'Via');
        expect(nodes[1]['dialer-proxy'], networkTunnelOutbound);
      }
    },
  );

  test('adds the Concord peer and leaves existing outbound chains intact', () {
    final config = <String, dynamic>{
      'proxies': [
        {'name': 'Hop', 'type': 'socks5', 'server': '192.0.2.2', 'port': 1080},
        {
          'name': 'Chained',
          'type': 'http',
          'server': '192.0.2.3',
          'port': 8080,
          'dialer-proxy': 'Hop',
        },
        {'name': 'Direct', 'type': 'direct'},
      ],
      'proxy-groups': [
        {
          'name': 'All',
          'type': 'select',
          'include-all': true,
          'exclude-filter': r'^Old$',
        },
      ],
      'rules': ['MATCH,All'],
    };

    applyNetworkTunnel(config, settings);

    final proxies = config['proxies'] as List;
    expect(proxies[0]['dialer-proxy'], networkTunnelOutbound);
    expect(proxies[1]['dialer-proxy'], 'Hop');
    expect(proxies[2]['dialer-proxy'], isNull);
    expect(proxies.last['peers'], [
      {
        'server': '127.0.0.1',
        'port': networkTunnelPort,
        'public-key': settings.publicKey,
        'allowed-ips': ['0.0.0.0/0'],
      },
    ]);
    expect(
      (config['proxy-groups'] as List).single['exclude-filter'],
      r'^Old$`^__HOME_ROUTER_WG__$',
    );
    expect((config['rules'] as List).last, 'MATCH,All');
  });
}
