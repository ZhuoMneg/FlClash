import 'dart:math' as math;

enum SkyOutboundMode {
  rule('规则', '按分流规则匹配请求，未单独指定时使用主策略组。'),
  global('全局', '所有请求使用 GLOBAL 策略组当前选择的节点。'),
  direct('直连', '所有请求直接连接目的地址。');

  const SkyOutboundMode(this.label, this.description);

  final String label;
  final String description;
}

enum SkyExitPhase { empty, probing, fresh, failed }

enum SkyLatencyTone { good, warn, bad, none }

class SkySnapshotData {
  static const _defaultRuleTargets = ['DIRECT', 'REJECT'];

  const SkySnapshotData._({
    this.actions = const [],
    this.version = '',
    this.coreStatus = '',
    this.safeMode = false,
    this.running = false,
    this.startedAt,
    this.mode = SkyOutboundMode.rule,
    this.sysProxy = false,
    this.tun = false,
    this.mixedPort = 7890,
    this.dnsMode = 'inherit',
    this.ipv6 = true,
    this.ipv6ForcedByTunnel = false,
    this.hideIp = false,
    this.openLogs = false,
    this.up = 0,
    this.down = 0,
    this.totalUp = 0,
    this.totalDown = 0,
    this.memMb,
    this.exitIp,
    this.exitNode,
    this.exitPhase = SkyExitPhase.empty,
    this.groupName,
    this.favorites = const [],
    this.groups = const [],
    this.hiddenGroups = const [],
    this.profiles = const [],
    this.activeProfileId,
    this.rules = const [],
    this.conns = const [],
    this.history = const [],
    this.dnsList = const [],
    this.logs = const [],
    this.profileRuleTargets = _defaultRuleTargets,
    this.tunnel = const SkyTunnelSnapshot._(),
  });

  factory SkySnapshotData.fromMap(Map<String, Object?> map) {
    final data = _SnapshotFields(map);
    return SkySnapshotData._(
      actions: data.strings('actions'),
      version: data.string('version') ?? '',
      coreStatus: data.string('coreStatus') ?? '',
      safeMode: data.flag('safeMode'),
      running: data.flag('running'),
      startedAt: _epochMilliseconds(data.value('startedAt')),
      mode: SkyOutboundMode.values.firstWhere(
        (mode) => mode.name == data.string('mode'),
        orElse: () => SkyOutboundMode.rule,
      ),
      sysProxy: data.flag('sysProxy'),
      tun: data.flag('tun'),
      mixedPort: data.number('mixedPort')?.toInt() ?? 7890,
      dnsMode: data.string('dnsMode') ?? 'inherit',
      ipv6: data.value('ipv6') != false,
      ipv6ForcedByTunnel: data.flag('ipv6ForcedByTunnel'),
      hideIp: data.flag('hideIp'),
      openLogs: data.flag('openLogs'),
      up: data.number('up') ?? 0,
      down: data.number('down') ?? 0,
      totalUp: data.number('totalUp') ?? 0,
      totalDown: data.number('totalDown') ?? 0,
      memMb: data.number('memMb'),
      exitIp: data.string('exitIp'),
      exitNode: data.string('exitNode'),
      exitPhase: SkyExitPhase.values.firstWhere(
        (phase) => phase.name == data.string('exitPhase'),
        orElse: () => SkyExitPhase.empty,
      ),
      groupName: data.string('groupName'),
      favorites: data.strings('favorites'),
      groups: List.unmodifiable(
        data.objects('groups').map(SkyProxyGroup._from),
      ),
      hiddenGroups: List.unmodifiable(
        data.objects('hiddenGroups').map(SkyProxyGroup._from),
      ),
      profiles: List.unmodifiable(
        data.objects('profiles').map(SkyProfileItem._from),
      ),
      activeProfileId: data.string('activeProfileId'),
      rules: List.unmodifiable(data.objects('rules').map(SkyRuleItem._from)),
      conns: List.unmodifiable(
        data.objects('conns').map(SkyConnectionItem._from),
      ),
      history: List.unmodifiable(
        data.objects('history').map(SkyConnectionItem._from),
      ),
      dnsList: List.unmodifiable(data.objects('dnsList').map(SkyDnsItem._from)),
      logs: List.unmodifiable(data.objects('logs').map(SkyLogItem._from)),
      profileRuleTargets: data.value('profileRuleTargets') is List
          ? data.strings('profileRuleTargets')
          : _defaultRuleTargets,
      tunnel: SkyTunnelSnapshot._from(data.object('tunnel')),
    );
  }

  static const empty = SkySnapshotData._();

  final List<String> actions;
  final String version;
  final String coreStatus;
  final bool safeMode;
  final bool running;
  final int? startedAt;
  final SkyOutboundMode mode;
  final bool sysProxy;
  final bool tun;
  final int mixedPort;
  final String dnsMode;
  final bool ipv6;
  final bool ipv6ForcedByTunnel;
  final bool hideIp;
  final bool openLogs;
  final num up;
  final num down;
  final num totalUp;
  final num totalDown;
  final num? memMb;
  final String? exitIp;
  final String? exitNode;
  final SkyExitPhase exitPhase;
  final String? groupName;
  final List<String> favorites;
  final List<SkyProxyGroup> groups;
  final List<SkyProxyGroup> hiddenGroups;
  List<SkyProxyGroup> get resolutionGroups => [...groups, ...hiddenGroups];
  final List<SkyProfileItem> profiles;
  final String? activeProfileId;
  final List<SkyRuleItem> rules;
  final List<SkyConnectionItem> conns;
  final List<SkyConnectionItem> history;
  final List<SkyDnsItem> dnsList;
  final List<SkyLogItem> logs;
  final List<String> profileRuleTargets;
  final SkyTunnelSnapshot tunnel;
}

class SkyConnectionItem {
  SkyConnectionItem._from(_SnapshotFields data)
    : id = data.string('id') ?? '',
      app = data.string('app') ?? '',
      host = data.string('host') ?? '',
      net = data.string('net') ?? '',
      rule = data.string('rule') ?? '',
      chain = data.string('chain') ?? '',
      node = data.string('node') ?? '',
      kind = switch (data.string('kind')) {
        'direct' => 'direct',
        'reject' => 'reject',
        'wg' => 'wg',
        _ => 'proxy',
      },
      down = data.number('down')?.toInt() ?? 0,
      up = data.number('up')?.toInt() ?? 0,
      downRate = data.number('downRate')?.toInt() ?? 0,
      upRate = data.number('upRate')?.toInt() ?? 0,
      age = data.string('age') ?? '',
      src = data.string('src') ?? '';

  final String id;
  final String app;
  final String host;
  final String net;
  final String rule;
  final String chain;
  final String node;
  final String kind;
  final int down;
  final int up;
  final int downRate;
  final int upRate;
  final String age;
  final String src;
}

class SkyDnsItem {
  SkyDnsItem._from(_SnapshotFields data)
    : time = data.string('time') ?? '',
      domain = data.string('domain') ?? '',
      qtype = data.string('qtype') ?? '',
      answer = data.string('answer') ?? '',
      server = data.string('server') ?? '',
      ms = data.number('ms')?.toInt() ?? 0;

  final String time;
  final String domain;
  final String qtype;
  final String answer;
  final String server;
  final int ms;
}

class SkyLogItem {
  SkyLogItem._from(_SnapshotFields data)
    : time = data.string('time') ?? '',
      level = switch ((data.string('lv') ?? '').trim().toLowerCase()) {
        'warning' => 'warn',
        final level => level,
      },
      msg = data.string('msg') ?? '';

  final String time;
  final String level;
  final String msg;
}

class SkyRuleItem {
  SkyRuleItem._from(_SnapshotFields data)
    : id = data.string('id') ?? '',
      scope = data.string('scope') ?? '',
      profileId = data.string('profileId'),
      type = data.string('type') ?? '',
      payload = data.string('payload') ?? '',
      target = data.string('target') ?? '',
      enabled = data.value('enabled') != false,
      canToggle = data.flag('canToggle'),
      locked = data.flag('locked'),
      imported = data.flag('imported'),
      count = data.number('count')?.toInt();

  final String id;
  final String scope;
  final String? profileId;
  final String type;
  final String payload;
  final String target;
  final bool enabled;
  final bool canToggle;
  final bool locked;
  final bool imported;
  final int? count;
}

class SkyProfileItem {
  SkyProfileItem._from(_SnapshotFields data)
    : id = data.string('id') ?? '',
      name = data.string('name') ?? '',
      type = data.string('type') ?? '',
      url = data.string('url') ?? '',
      ageEncrypted = data.flag('ageEncrypted'),
      used = data.number('used') ?? 0,
      total = data.number('total') ?? 0,
      expire = data.string('expire'),
      updated = data.string('updated'),
      updating = data.flag('updating'),
      nodes = data.number('nodes')?.toInt();

  final String id;
  final String name;
  final String type;
  final String url;
  final bool ageEncrypted;
  final num used;
  final num total;
  final String? expire;
  final String? updated;
  final bool updating;
  final int? nodes;
}

SkyProfileItem? activeProfile(SkySnapshotData snapshot) => snapshot.profiles
    .where((profile) => profile.id == snapshot.activeProfileId)
    .firstOrNull;

class SkyProxyGroup {
  SkyProxyGroup._from(_SnapshotFields data)
    : name = data.string('name') ?? '',
      type = data.string('type') ?? '',
      now = data.string('now'),
      all = List.unmodifiable(data.objects('all').map(SkyProxyNode._from));

  final String name;
  final String type;
  final String? now;
  final List<SkyProxyNode> all;
}

class SkyProxyNode {
  SkyProxyNode._from(_SnapshotFields data)
    : name = data.string('name') ?? '',
      proto = data.string('proto') ?? '',
      mult = data.string('mult'),
      isGroup = data.flag('isGroup'),
      delay = data.number('delay'),
      testing = data.flag('testing');

  final String name;
  final String proto;
  final String? mult;
  final bool isGroup;
  final num? delay;
  final bool testing;
}

SkyLatencyTone latencyTone(num? delay) {
  if (delay == null || delay <= 0) return SkyLatencyTone.none;
  if (delay <= 120) return SkyLatencyTone.good;
  if (delay <= 250) return SkyLatencyTone.warn;
  return SkyLatencyTone.bad;
}

String fmtLatency(num? delay) =>
    delay != null && delay > 0 ? '${delay.round()} ms' : '超时';

SkyProxyGroup? activeProxyGroup(SkySnapshotData snapshot) =>
    snapshot.groups
        .where((group) => group.name == snapshot.groupName)
        .firstOrNull ??
    snapshot.groups.firstOrNull;

class _GroupResolver {
  _GroupResolver(this.groups);

  final List<SkyProxyGroup> groups;
  late final byName = {for (final group in groups) group.name: group};

  SkyProxyNode? selectedLeaf(String name) {
    final visited = <String>{};
    while (visited.add(name)) {
      final group = byName[name];
      if (group == null) return null;
      final next = group.now;
      if (next == null || next.isEmpty) return null;
      final child = group.all.where((node) => node.name == next).firstOrNull;
      if (child == null) return null;
      if (!child.isGroup) return child;
      if (!byName.containsKey(next)) return null;
      name = next;
    }
    return null;
  }

  SkyProxyNode? measured(SkyProxyNode node) =>
      node.isGroup ? selectedLeaf(node.name) : node;
}

final _unresolvedNode = SkyProxyNode._from(
  const _SnapshotFields({'name': '无法解析', 'isGroup': true}),
);

SkyProxyNode resolveMeasuredNode(SkySnapshotData snapshot, SkyProxyNode node) =>
    !node.isGroup ? node : _GroupResolver(snapshot.resolutionGroups).measured(node) ?? _unresolvedNode;

SkyProxyNode? lowestDelayNode(SkySnapshotData snapshot, SkyProxyGroup group) {
  SkyProxyNode? best;
  num bestDelay = double.infinity;
  final resolver = _GroupResolver(snapshot.resolutionGroups);
  for (final node in group.all) {
    final delay = resolver.measured(node)?.delay;
    if (delay != null && delay > 0 && delay < bestDelay) {
      best = node;
      bestDelay = delay;
    }
  }
  return best;
}

class SkyTunnelSnapshot {
  const SkyTunnelSnapshot._({
    this.configured = false,
    this.enabled = false,
    this.routes = false,
    this.profileId,
    this.localIp,
    this.directories = const [],
    this.nic,
    this.interfaces = const [],
    this.running = false,
    this.peer,
    this.physical,
    this.received = 0,
    this.sent = 0,
    this.directoryIndex,
    this.errorCode,
    this.lastQuery,
    this.lastReply,
  });

  factory SkyTunnelSnapshot._from(_SnapshotFields data) {
    final config = data.object('config');
    final status = data.object('status');
    return SkyTunnelSnapshot._(
      configured: data.value('config') is Map,
      enabled: data.flag('enabled'),
      routes: data.flag('routes'),
      profileId: data.string('profileId'),
      localIp: config.string('localIp'),
      directories: List.unmodifiable([
        config.object('primaryDirectory').string('address'),
        for (final entry in config.objects('fallbackDirectories'))
          entry.string('address'),
      ]),
      nic: data.string('nic'),
      interfaces: data.strings('interfaces'),
      running: status.flag('running'),
      peer: status.string('home') ?? data.string('peer'),
      physical: status.string('physical'),
      received: status.number('received') ?? 0,
      sent: status.number('sent') ?? 0,
      directoryIndex: status.number('directoryIndex')?.toInt(),
      errorCode: status.string('errorCode'),
      lastQuery: _epochMilliseconds(status.value('lastQuery')),
      lastReply: _epochMilliseconds(status.value('lastReply') ?? data.value('lastReply')),
    );
  }

  final bool configured;
  final bool enabled;
  final bool routes;
  final String? profileId;
  final String? localIp;
  final List<String?> directories;
  final String? nic;
  final List<String> interfaces;
  final bool running;
  final String? peer;
  final String? physical;
  final num received;
  final num sent;
  final int? directoryIndex;
  final String? errorCode;
  final int? lastQuery;
  final int? lastReply;
}

int? _epochMilliseconds(Object? value) {
  const limit = 8640000000000000;
  if (value is! num || !value.isFinite || value < -limit || value > limit) {
    return null;
  }
  final milliseconds = value.toInt();
  return milliseconds == value ? milliseconds : null;
}

class _SnapshotFields {
  const _SnapshotFields(this.map);

  final Map<Object?, Object?> map;

  Object? value(String key) => map[key];
  String? string(String key) => switch (map[key]) {
    final String text => text,
    _ => null,
  };
  bool flag(String key) => map[key] == true;
  num? number(String key) => switch (map[key]) {
    final num value when value.isFinite => value,
    _ => null,
  };
  _SnapshotFields object(String key) => switch (map[key]) {
    final Map<Object?, Object?> value => _SnapshotFields(value),
    _ => const _SnapshotFields({}),
  };
  List<Object?> _list(String key) => switch (map[key]) {
    final List<Object?> value => value,
    _ => const [],
  };
  List<String> strings(String key) =>
      List.unmodifiable(_list(key).whereType<String>());
  Iterable<_SnapshotFields> objects(String key) =>
      _list(key).whereType<Map<Object?, Object?>>().map(_SnapshotFields.new);
}

({String value, String unit}) fmtSpeed(num bytesPerSec) {
  if (bytesPerSec <= 0) return (value: '0', unit: 'KB/s');
  if (bytesPerSec < 1024) {
    return (value: bytesPerSec.toStringAsFixed(0), unit: 'B/s');
  }
  if (bytesPerSec < 1048576) {
    return (value: (bytesPerSec / 1024).toStringAsFixed(1), unit: 'KB/s');
  }
  return (value: (bytesPerSec / 1048576).toStringAsFixed(2), unit: 'MB/s');
}

String fmtBytes(num totalBytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var index = 0;
  var value = totalBytes;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
}

String fmtUptime(int? startedAtMs, bool running, {int? nowMs}) {
  if (!running || startedAtMs == null) return '00:00:00';
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final seconds = math.max(0, (now - startedAtMs) ~/ 1000);
  return _clock(seconds ~/ 3600, seconds % 3600 ~/ 60, seconds % 60);
}

String _clock(int hours, int minutes, int seconds) => [
  hours,
  minutes,
  seconds,
].map((part) => part.toString().padLeft(2, '0')).join(':');

typedef SkyExit = ({
  SkyProxyGroup? group,
  String mode,
  String name,
  String detail,
  String? ip,
});

SkyExit currentExit(SkySnapshotData snapshot) {
  final mode = snapshot.mode;
  final groups = snapshot.groups;
  final group = switch (mode) {
    SkyOutboundMode.direct => null,
    SkyOutboundMode.rule => null,
    SkyOutboundMode.global =>
      groups.where((group) => group.name == 'GLOBAL').firstOrNull,
  };
  if (!snapshot.running) {
    return (
      group: group,
      mode: mode.label,
      name: '核心已停止',
      detail: '启动后显示当前出口',
      ip: null,
    );
  }
  final ip = snapshot.safeMode ? null : snapshot.exitIp;
  if (mode == SkyOutboundMode.rule) {
    return (
      group: null,
      mode: mode.label,
      name: snapshot.exitNode ?? '待探测',
      detail: '出口 IP 探测所用线路',
      ip: ip,
    );
  }
  if (mode == SkyOutboundMode.direct) {
    return (
      group: group,
      mode: mode.label,
      name: '直连',
      detail: '直接连接目的地址',
      ip: ip,
    );
  }
  final node = group == null ? null : _GroupResolver(snapshot.resolutionGroups).selectedLeaf(group.name);
  final delay = node?.delay;
  return (
    group: group,
    mode: mode.label,
    name: node?.name ?? ((group?.now?.isNotEmpty ?? false) ? '无法解析' : '暂无出站'),
    detail: [
      if (group != null) group.name,
      if (delay != null && delay > 0) '$delay ms',
    ].join(' · '),
    ip: ip,
  );
}

enum SkyTunnelTone { neutral, good, warn, bad }

enum SkyTunnelState { off, stopped, unbound, blocked, waiting, ok, error }

typedef SkyTunnelStatus = ({
  SkyTunnelState state,
  String label,
  SkyTunnelTone tone,
  String detail,
  bool ready,
  bool routeActive,
  String? current,
  String? peer,
  int? lastReply,
  String? traffic,
  String? directoryWarning,
});

bool isRecentTunnelReply(int? timestamp, {int? nowMs}) {
  if (timestamp == null || timestamp <= 0) return false;
  final age = (nowMs ?? DateTime.now().millisecondsSinceEpoch) - timestamp;
  return age >= 0 && age < 60000;
}

SkyTunnelStatus tunnelStatus(SkySnapshotData snapshot, {int? nowMs}) {
  final tunnel = snapshot.tunnel;
  final ready =
      tunnel.configured &&
      snapshot.activeProfileId != null &&
      tunnel.profileId == snapshot.activeProfileId;
  final active = snapshot.running && ready;
  final statusAvailable = active && tunnel.enabled && tunnel.running;
  final interfaceFailed = tunnel.errorCode == 'interfaceBindFailed';
  final directoryFailed = tunnel.errorCode == 'directoryLookupFailed';
  final index = tunnel.directoryIndex;
  final current =
      statusAvailable &&
          !interfaceFailed &&
          !directoryFailed &&
          index != null &&
          index >= 0 &&
          index < tunnel.directories.length
      ? tunnel.directories[index]
      : null;
  final home = tunnel.peer;
  final peer =
      statusAvailable &&
          !interfaceFailed &&
          home != null &&
          home.trim().isNotEmpty &&
          home != 'invalid AddrPort'
      ? home
      : null;
  final lastReply = active && tunnel.enabled ? tunnel.lastReply : null;
  final receiving = peer != null && isRecentTunnelReply(lastReply, nowMs: nowMs);
  final hasTraffic = (peer != null && (lastReply ?? 0) > 0) ||
      tunnel.received > 0 ||
      tunnel.sent > 0;
  const directoryWarning = '目录查询失败';
  final (state, label, tone, detail) = switch ((
    snapshot.running,
    ready,
    tunnel.enabled,
    tunnel.routes,
  )) {
    (false, _, _, _) => (
      SkyTunnelState.stopped,
      '核心已停止',
      SkyTunnelTone.neutral,
      '启动核心后再建立隧道。',
    ),
    (_, false, _, _) => (
      SkyTunnelState.unbound,
      tunnel.configured ? '未绑定配置' : '未配置隧道',
      SkyTunnelTone.neutral,
      tunnel.configured ? '当前活动配置未绑定 WireGuard。' : '导入私有 JSON 后即可绑定当前配置。',
    ),
    (_, _, false, true) => (
      SkyTunnelState.blocked,
      '仅开路由扩展 · 代理阻断',
      SkyTunnelTone.bad,
      '代理流量将因隧道关闭而阻断。关闭隧道路由扩展可恢复原订阅入口。',
    ),
    (_, _, false, _) => (
      SkyTunnelState.off,
      '已停用',
      SkyTunnelTone.neutral,
      '订阅流量使用原出站入口。',
    ),
    _ when interfaceFailed => (
      SkyTunnelState.error,
      '网卡绑定失败',
      SkyTunnelTone.bad,
      '正在发现对端并建立隧道。',
    ),
    _ when !tunnel.running => (
      SkyTunnelState.waiting,
      '网卡未运行',
      SkyTunnelTone.warn,
      '正在发现对端并建立隧道。',
    ),
    _ when receiving => (
      SkyTunnelState.ok,
      '已连通',
      SkyTunnelTone.good,
      '已收到 WireGuard 对端回包。',
    ),
    _ => (
      SkyTunnelState.waiting,
      directoryFailed && peer == null ? directoryWarning : '等待回包',
      SkyTunnelTone.warn,
      '正在发现对端并建立隧道。',
    ),
  };
  return (
    state: state,
    label: label,
    tone: tone,
    detail: detail,
    ready: ready,
    routeActive: active && tunnel.routes,
    current: current,
    peer: peer,
    lastReply: lastReply,
    traffic: !interfaceFailed && hasTraffic
        ? '↓\u00a0${_nbspBytes(tunnel.received)} · ↑\u00a0${_nbspBytes(tunnel.sent)}'
        : null,
    directoryWarning: statusAvailable && directoryFailed && peer != null
        ? directoryWarning
        : null,
  );
}

String _nbspBytes(num bytes) => fmtBytes(bytes).replaceAll(' ', '\u00a0');

String tunnelDisplay(SkyTunnelStatus wg) {
  final current = wg.current?.split(RegExp(r'[?#]')).first;
  final address = wg.peer != null
      ? '已发现对端 ${wg.peer}'
      : current != null
      ? '未发现对端 · 当前目录 $current'
      : '未发现对端 · 无活动目录';
  final time = _epochMilliseconds(wg.lastReply);
  final reply = time == null || time == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(time);
  return [
    address,
    '最近回包 ${reply == null ? '暂无回包' : _clock(reply.hour, reply.minute, reply.second)}',
    if (wg.directoryWarning case final warning?) ...[?wg.traffic, warning],
  ].join(' · ');
}
