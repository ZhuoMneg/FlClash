import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/models/config.dart';

const networkTunnelOutbound = '__HOME_ROUTER_WG__';
const networkTunnelPort = 51832;

NetworkTunnelSettings? activeNetworkTunnel(
  NetworkTunnelSettings? settings,
  int? profileId,
) => settings != null && settings.enabled && settings.appliesTo(profileId)
    ? settings
    : null;

// Turning off the relay alone must leave the subscription behind WG. Only
// turning off the route extension restores the original outbound paths.
NetworkTunnelSettings? networkTunnelExtension(
  NetworkTunnelSettings? settings,
  int? profileId,
) => settings != null && settings.extension && settings.appliesTo(profileId)
    ? settings
    : null;

void applyNetworkTunnel(
  Map<dynamic, dynamic> config,
  NetworkTunnelSettings settings,
) {
  if (!isValidNetworkTunnelSettings(settings)) {
    throw const FormatException('Invalid WireGuard directory settings');
  }
  if (config['proxy-providers'] case Map(isNotEmpty: true)) {
    throw const FormatException(
      'The WG directory tunnel requires static nodes',
    );
  }
  final proxies = (config['proxies'] as List? ?? const [])
      .map((proxy) => _routingFields(proxy as Map, node: true))
      .toList();
  if (proxies.isEmpty ||
      proxies.any((p) => p['name'] == networkTunnelOutbound)) {
    throw const FormatException(
      'Remove the old WG script and select a profile with nodes',
    );
  }
  final directNames = {
    for (final proxy in proxies)
      if (_typeOf(proxy) == 'direct') proxy['name'],
  };
  for (final proxy in proxies) {
    if (_passive.contains(_typeOf(proxy))) continue;
    final upstream = proxy['dialer-proxy'];
    if (upstream == null ||
        upstream == '' ||
        upstream == 'DIRECT' ||
        upstream == 'COMPATIBLE' ||
        directNames.contains(upstream)) {
      proxy['dialer-proxy'] = networkTunnelOutbound;
    }
  }
  final groups = (config['proxy-groups'] as List? ?? const [])
      .map((group) => _routingFields(group as Map, node: false))
      .toList();
  final dialerGroups = _validateDialers(proxies, groups);
  config['proxies'] = [
    ...proxies,
    {
      'name': networkTunnelOutbound,
      'type': 'wireguard',
      'ip': settings.ip,
      if (settings.ipv6.isNotEmpty) 'ipv6': settings.ipv6,
      'private-key': settings.privateKey.trim(),
      'peers': [
        {
          'server': '127.0.0.1',
          'port': networkTunnelPort,
          'public-key': settings.publicKey.trim(),
          'allowed-ips': ['0.0.0.0/0', if (settings.ipv6.isNotEmpty) '::/0'],
        },
      ],
      'persistent-keepalive': 15,
      'mtu': 1280,
      'udp': true,
      'remote-dns-resolve': true,
      'dns': [settings.dns],
    },
  ];
  if (settings.ipv6.isNotEmpty) config['ipv6'] = true;
  if (groups.isNotEmpty) {
    config['proxy-groups'] = [
      for (final group in groups)
        _excludeNetworkTunnel(group, dialerGroups[group['name']]),
    ];
  }
  config['rules'] = [
    'IP-CIDR,${settings.dns}/32,$networkTunnelOutbound,no-resolve',
    'DOMAIN,myip.ipip.net,$networkTunnelOutbound',
    'IP-CIDR,127.0.0.1/32,DIRECT,no-resolve',
    ...(config['rules'] as List? ?? const []),
  ];
}

// Concord's Fields::tracked folds ASCII keys, treats underscores as dashes
// on nodes, and reads the first spelling. Write one unambiguous route.
Map<String, dynamic> _routingFields(Map raw, {required bool node}) {
  const nodeKeys = {'name', 'dialer-proxy'};
  const groupKeys = {
    'name',
    'proxies',
    'include-all',
    'include-all-proxies',
    'filter',
    'exclude-filter',
    'exclude-type',
    'empty-fallback',
  };
  final fields = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key as String;
    var folded = key.toLowerCase();
    if (node) folded = folded.replaceAll('_', '-');
    final canonical = (node ? nodeKeys : groupKeys).contains(folded);
    fields.putIfAbsent(canonical ? folded : key, () => entry.value);
  }
  return fields;
}

bool _includesNodes(Map group) {
  bool enabled(Object? value) => switch (value) {
    bool flag => flag,
    num n => n != 0,
    String s => const {
      'true',
      't',
      '1',
      'yes',
      'y',
      'on',
    }.contains(s.trim().toLowerCase()),
    _ => false,
  };
  return enabled(group['include-all']) || enabled(group['include-all-proxies']);
}

const _passive = {'direct', 'reject', 'pass', 'dns', 'rematch'};

String? _typeOf(Map proxy) => (proxy['type'] as String?)?.toLowerCase();

// Concord checks node-to-node cycles. A node can also dial through a group
// whose selected member would bypass WG or lead straight back to that node.
Map<String, Set<String>> _validateDialers(
  List<Map<String, dynamic>> proxies,
  List groups,
) {
  final nodes = {for (final proxy in proxies) proxy['name'] as String: proxy};
  final selectors = {
    for (final group in groups.whereType<Map>())
      if (group['name'] case final String name) name: group,
  };
  final visited = <String>{networkTunnelOutbound, 'REJECT', 'REJECT-DROP'};
  final path = <String>{};
  final checked = <String, Set<String>>{};

  void visit(String name) {
    if (visited.contains(name)) return;
    if (!path.add(name)) {
      throw const FormatException('Cycle in WireGuard dialer chain');
    }
    if (selectors[name] case final group?) {
      final members = checked[name] = _dialerMembers(group, nodes);
      if (members.isEmpty) {
        throw const FormatException('Empty WireGuard dialer group');
      }
      for (final member in members) {
        visit(member);
      }
    } else {
      final node = nodes[name];
      if (node == null ||
          (_passive.contains(_typeOf(node)) && _typeOf(node) != 'reject')) {
        throw const FormatException('Dialer chain does not lead to WireGuard');
      }
      if (_typeOf(node) != 'reject') visit(node['dialer-proxy'] as String);
    }
    path.remove(name);
    visited.add(name);
  }

  for (final entry in nodes.entries) {
    if (!_passive.contains(_typeOf(entry.value))) visit(entry.key);
  }
  return checked;
}

Set<String> _dialerMembers(Map group, Map<String, Map<String, dynamic>> nodes) {
  List<RegExp> filters(String key) {
    final text = group[key] as String? ?? '';
    if (text.isEmpty) return const [];
    return [
      for (final part in text.split('`'))
        part.startsWith('(?i)')
            ? RegExp(part.substring(4), caseSensitive: false)
            : RegExp(part),
    ];
  }

  final members = {...(group['proxies'] as List? ?? const []).cast<String>()};
  if (_includesNodes(group)) {
    final include = filters('filter');
    members.addAll(
      (nodes.keys.toList()..sort()).where(
        (name) =>
            include.isEmpty || include.any((pattern) => pattern.hasMatch(name)),
      ),
    );
  }
  final exclude = filters('exclude-filter');
  final types = (group['exclude-type'] as String? ?? '').toLowerCase().split(
    '|',
  );
  members.removeWhere(
    (name) =>
        exclude.any((pattern) => pattern.hasMatch(name)) ||
        (nodes[name] != null && types.contains(_typeOf(nodes[name]!))),
  );
  return members;
}

Map _excludeNetworkTunnel(Map group, Set<String>? members) {
  if (members != null) {
    // Keep Concord's regex engine from expanding a dialer beyond the
    // members we checked. Quarantine must not fall back to COMPATIBLE.
    return {
      ...group,
      'proxies': members.toList(),
      'include-all': false,
      'include-all-proxies': false,
      'empty-fallback': 'REJECT',
    };
  }
  if (!_includesNodes(group)) {
    return group;
  }
  final exclude = group['exclude-filter'] as String? ?? '';
  const wg = r'^__HOME_ROUTER_WG__$';
  return {...group, 'exclude-filter': exclude.isEmpty ? wg : '$exclude`$wg'};
}

const networkTunnelImportMaxBytes = 65536;

Object? decodeNetworkTunnelJson(String text) {
  if (text.length > networkTunnelImportMaxBytes ||
      utf8.encode(text).length > networkTunnelImportMaxBytes) {
    throw const FormatException('Invalid tunnel config');
  }
  try {
    return jsonDecode(text);
  } on FormatException catch (error) {
    // Never attach the pasted credentials to a UI error or log message.
    throw FormatException(error.message);
  }
}

NetworkTunnelSettings parseNetworkTunnelImport(String text, int profileId) {
  return decodeNetworkTunnelSettings(
    decodeNetworkTunnelJson(text),
  ).copyWith(profileId: profileId, enabled: true, extension: true);
}

NetworkTunnelSettings decodeNetworkTunnelSettings(
  Object? data, {
  bool allowEmpty = false,
}) {
  if (data is! Map<String, Object?> ||
      data['enabled'] is! bool? ||
      data['extension'] is! bool? ||
      data['port'] is! int? ||
      data['profileId'] is! int? ||
      const [
        'host',
        'pin',
        'token',
        'privateKey',
        'publicKey',
        'ip',
        'ipv6',
        'dns',
        'interface',
      ].any((key) => data[key] is! String?)) {
    throw const FormatException('Invalid tunnel config');
  }
  final fallbacks = data['fallbacks'];
  if (fallbacks != null &&
      (fallbacks is! List<Object?> ||
          !fallbacks.every(
            (directory) =>
                directory is Map<String, Object?> &&
                directory['host'] is String &&
                directory['pin'] is String &&
                directory['port'] is int? &&
                directory['token'] is String?,
          ))) {
    throw const FormatException('Invalid tunnel config');
  }
  final value = NetworkTunnelSettings.fromJson(data);
  if (allowEmpty && isNetworkTunnelEmpty(value)) return value;
  if (!isValidNetworkTunnelSettings(value)) {
    throw const FormatException('Invalid tunnel config');
  }
  return value;
}

bool isNetworkTunnelEmpty(NetworkTunnelSettings value) =>
    value.host.isEmpty &&
    value.port == const NetworkTunnelSettings().port &&
    value.pin.isEmpty &&
    value.token.isEmpty &&
    value.privateKey.isEmpty &&
    value.publicKey.isEmpty &&
    value.ip.isEmpty &&
    value.ipv6.isEmpty &&
    value.dns.isEmpty &&
    value.interfaceName.isEmpty &&
    value.profileId == null &&
    value.fallbacks.isEmpty;

bool isValidNetworkTunnelSettings(NetworkTunnelSettings value) {
  bool address(String text, InternetAddressType type) {
    final ip = InternetAddress.tryParse(text);
    if (ip == null || ip.type != type || ip.isLoopback || ip.isMulticast) {
      return false;
    }
    final bytes = ip.rawAddress;
    if (type == InternetAddressType.IPv6 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 255 &&
        bytes[11] == 255) {
      return address(bytes.skip(12).join('.'), InternetAddressType.IPv4);
    }
    if (type == InternetAddressType.IPv4) {
      return !ip.isLinkLocal &&
          bytes.any((byte) => byte != 0) &&
          !bytes.every((byte) => byte == 255);
    }
    return !(bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) &&
        bytes.any((byte) => byte != 0);
  }

  bool publicHost(String text) {
    if (!address(text, InternetAddressType.IPv4)) return false;
    final bytes = InternetAddress(text).rawAddress;
    return bytes[0] != 0 &&
        bytes[0] != 10 &&
        !(bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) &&
        !(bytes[0] == 192 && bytes[1] == 168) &&
        !(bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127) &&
        !(bytes[0] == 198 && (bytes[1] == 18 || bytes[1] == 19));
  }

  final pinPattern = RegExp(r'^[a-fA-F0-9]{64}$');
  final lineBreak = RegExp(r'[\r\n]');
  bool key(String text) {
    if (text.length != 44) return false;
    try {
      final bytes = base64Decode(text);
      return bytes.length == 32 && base64Encode(bytes) == text;
    } on FormatException {
      return false;
    }
  }

  bool directory(String host, int port, String pin) =>
      publicHost(host) &&
      port >= 1 &&
      port <= 65535 &&
      pinPattern.hasMatch(pin);

  bool token(String text, int length) =>
      length >= 40 && length <= 512 && !text.contains(lineBreak);

  return directory(value.host, value.port, value.pin) &&
      token(value.token, utf8.encode(value.token).length) &&
      value.fallbacks.length <= 4 &&
      value.fallbacks.every(
        (fallback) =>
            directory(fallback.host, fallback.port, fallback.pin) &&
            (fallback.token.isEmpty ||
                token(fallback.token, fallback.token.runes.length)),
      ) &&
      key(value.privateKey) &&
      key(value.publicKey) &&
      address(value.ip, InternetAddressType.IPv4) &&
      address(value.dns, InternetAddressType.IPv4) &&
      (value.ipv6.isEmpty || address(value.ipv6, InternetAddressType.IPv6));
}
