import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final settings = NetworkTunnelSettings(
    host: '203.0.113.10',
    pin: '0' * 64,
    token: 'test' * 10,
    privateKey: '${'A' * 43}=',
    publicKey: '${'B' * 43}=',
    ip: '10.11.12.2',
    dns: '10.11.12.1',
    profileId: 7,
  );

  test('the relay follows the selected profile and enabled switch', () {
    expect(activeNetworkTunnel(settings, 7), settings);
    expect(activeNetworkTunnel(settings, 8), isNull);
    expect(activeNetworkTunnel(settings.copyWith(enabled: false), 7), isNull);
  });

  test('adds the Concord peer and leaves existing outbound chains intact', () {
    final config = <String, dynamic>{
      'proxies': [
        {'name': 'Hop', 'type': 'socks5'},
        {'name': 'Chained', 'type': 'http', 'dialer-proxy': 'Hop'},
        {'name': 'Direct', 'type': 'direct'},
      ],
      'proxy-groups': [
        {'name': 'All', 'include-all': true, 'exclude-filter': r'^Old$'},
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
