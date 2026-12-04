import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:rust_api/window.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'views/sky_ui/flutter/pages/sky_profiles_page.dart';
import 'views/sky_ui/flutter/sky_native_view.dart';
import 'views/sky_ui/flutter/tokens/sky_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesStorePlatform.instance =
      InMemorySharedPreferencesStore.empty();
  runApp(const ProviderScope(child: SkyPreviewApp(window: SkyPreviewWindow())));
}

enum _WindowPhase { unsupported, initializing, ready, failed }

enum SkyPreviewWindowGesture { drag, minimize, toggleMaximize, close }

class SkyPreviewWindow {
  const SkyPreviewWindow();

  bool get supported => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> initializeRuntime() async {
    await RustLib.init();
  }

  Future<void> initializeWindow() async {
    await desktopWindow.ensureInitialized();
  }

  Future<void> setCustomFrame(bool custom) async {
    await desktopWindow.setTitleBarStyle(
      custom ? TitleBarStyle.hidden : TitleBarStyle.normal,
    );
  }

  Future<void> setSize(Size size) async {
    await desktopWindow.setSize(size);
  }

  Future<void> setMinimumSize(Size size) async {
    await desktopWindow.setMinimumSize(size);
  }

  Future<void> show() async {
    await desktopWindow.show();
  }

  Future<void> focus() async {
    await desktopWindow.focus();
  }

  Future<void> perform(SkyPreviewWindowGesture gesture) async {
    switch (gesture) {
      case SkyPreviewWindowGesture.drag:
        await desktopWindow.startDragging();
      case SkyPreviewWindowGesture.minimize:
        await desktopWindow.minimize();
      case SkyPreviewWindowGesture.toggleMaximize:
        if (await desktopWindow.isMaximized()) {
          await desktopWindow.unmaximize();
        } else {
          await desktopWindow.maximize();
        }
      case SkyPreviewWindowGesture.close:
        await desktopWindow.close();
    }
  }

  Future<bool> _step(String name, Future<void> Function() operation) async {
    try {
      await operation();
      return true;
    } catch (error, stack) {
      debugPrint('Sky preview window: $name failed: $error\n$stack');
      return false;
    }
  }

  Future<bool> _initialize() async {
    final initialized = await _step('RustLib.init', initializeRuntime) &&
        await _step('ensureInitialized', initializeWindow);
    final custom = initialized &&
        await _step('hide title bar', () => setCustomFrame(true)) &&
        await _step('setSize', () => setSize(const Size(1280, 820))) &&
        await _step('setMinimumSize', () => setMinimumSize(const Size(380, 400)));

    Future<bool> restoreFrame() =>
        _step('restore system title bar', () => setCustomFrame(false));
    if (initialized && !custom) await restoreFrame();
    final shown = await _step('show', show);
    if (custom && shown && await _step('focus', focus)) return true;
    if (custom) await restoreFrame();
    if (!shown) await _step('show (fallback)', show);
    return false;
  }

  Future<void> _gesture(SkyPreviewWindowGesture gesture) async {
    await _step(gesture.name, () => perform(gesture));
  }
}

typedef _PreviewHandler = FutureOr<Object> Function(Map<String, Object?> args);

/// 只模拟内存中的业务数据，不修改系统代理、真实配置或持久化业务数据。
/// 用户主动操作的预览窗口和系统剪贴板不属于业务模拟范围。
class SkyPreviewApp extends StatefulWidget {
  const SkyPreviewApp({super.key, this.window});

  final SkyPreviewWindow? window;

  @override
  State<SkyPreviewApp> createState() => _SkyPreviewAppState();
}

class _SkyPreviewAppState extends State<SkyPreviewApp> {
  static const _exitIps = ['104.28.210.42', '198.51.100.77', '203.0.113.19'];
  static const _profileId = 'preview-profile';
  static const _groupTypes = {
    'Proxy': 'Selector',
    'Auto': 'URLTest',
    'GLOBAL': 'Selector',
  };
  static const _nodeProtocols = {
    'HK-01 专线': 'VLESS',
    'JP-Tokyo 02': 'Trojan',
    'SG-01 低延迟': 'Shadowsocks',
    'US-West 03': 'VLESS',
  };
  final _proxySelection = {
    'Proxy': 'HK-01 专线',
    'Auto': 'SG-01 低延迟',
    'GLOBAL': 'JP-Tokyo 02',
  };
  final _favorites = {'HK-01 专线', 'JP-Tokyo 02'};
  final _nodeDelays = {
    'HK-01 专线': 48,
    'JP-Tokyo 02': 76,
    'SG-01 低延迟': 39,
    'US-West 03': 153,
  };
  final _testingNodes = <String>{};
  final _profileUpdates = <String, Map<Timer, Completer<bool>>>{};
  final _disabledRuleIds = <String, Set<Object?>>{};
  int _nextRuleId = 1;
  final _connections = <Map<String, Object?>>[
    {
      'id': 'conn-1',
      'app': 'Chrome',
      'host': 'api.github.com',
      'net': 'TCP',
      'rule': 'DOMAIN-SUFFIX,github.com',
      'chain': 'Proxy',
      'node': 'HK-01 专线',
      'kind': 'proxy',
      'down': 3244288,
      'up': 413024,
      'downRate': 48000,
      'upRate': 7200,
      'age': '125s',
      'src': '192.168.1.10:51234',
    },
    {
      'id': 'conn-2',
      'app': 'Firefox',
      'host': 'www.cloudflare.com',
      'net': 'TCP',
      'rule': 'MATCH',
      'chain': 'DIRECT',
      'node': 'DIRECT',
      'kind': 'direct',
      'down': 7824000,
      'up': 524800,
      'downRate': 32000,
      'upRate': 2600,
      'age': '302s',
      'src': '192.168.1.10:51235',
    },
    {
      'id': 'conn-3',
      'app': 'Terminal',
      'host': 'home.example.net',
      'net': 'UDP',
      'rule': 'DOMAIN,home.example.net',
      'chain': 'Tunnel',
      'node': '__HOME_ROUTER_WG__',
      'kind': 'wg',
      'down': 1524000,
      'up': 382000,
      'downRate': 16000,
      'upRate': 5000,
      'age': '68s',
      'src': '192.168.1.10:51236',
    },
    {
      'id': 'conn-4',
      'app': 'Browser',
      'host': 'ads.example.org',
      'net': 'TCP',
      'rule': 'DOMAIN-KEYWORD,ads',
      'chain': 'REJECT',
      'node': 'REJECT',
      'kind': 'reject',
      'down': 0,
      'up': 0,
      'downRate': 0,
      'upRate': 0,
      'age': '3s',
      'src': '192.168.1.10:51237',
    },
  ];
  final _history = <Map<String, Object?>>[
    {
      'id': 'history-1',
      'app': 'Chrome',
      'host': 'docs.example.com',
      'net': 'TCP',
      'rule': 'MATCH',
      'chain': 'Proxy',
      'node': 'JP-Tokyo 02',
      'kind': 'proxy',
      'down': 2544000,
      'up': 193000,
      'downRate': 0,
      'upRate': 0,
      'age': '14:20:16',
      'src': '192.168.1.10:51001',
    },
    {
      'id': 'history-2',
      'app': 'System',
      'host': 'update.example.net',
      'net': 'TCP',
      'rule': 'MATCH',
      'chain': 'DIRECT',
      'node': 'DIRECT',
      'kind': 'direct',
      'down': 524288,
      'up': 4096,
      'downRate': 0,
      'upRate': 0,
      'age': '14:19:02',
      'src': '192.168.1.10:51002',
    },
  ];
  final _dnsList = <Map<String, Object?>>[
    {
      'time': '14:23:10',
      'domain': 'example.com',
      'qtype': 'A',
      'answer': '93.184.215.14',
      'server': '1.1.1.1',
      'ms': 24,
    },
    {
      'time': '14:23:05',
      'domain': 'github.com',
      'qtype': 'AAAA',
      'answer': '2606:50c0:8000::153',
      'server': '8.8.8.8',
      'ms': 37,
    },
    {
      'time': '14:22:58',
      'domain': 'cloudflare.com',
      'qtype': 'A',
      'answer': '104.16.132.229',
      'server': '1.1.1.1',
      'ms': 19,
    },
    {
      'time': '14:22:40',
      'domain': 'home.example.net',
      'qtype': 'A',
      'answer': '192.168.1.20',
      'server': '192.168.1.1',
      'ms': 4,
    },
  ];
  static const _logs = <Map<String, Object?>>[
    {'time': '14:23:10', 'lv': 'info', 'msg': 'DNS query example.com resolved'},
    {'time': '14:23:08', 'lv': 'debug', 'msg': 'Connecting to api.github.com'},
    {'time': '14:23:04', 'lv': 'info', 'msg': 'Proxy connection established'},
    {'time': '14:22:57', 'lv': 'warn', 'msg': 'DNS upstream responded slowly'},
    {
      'time': '14:22:45',
      'lv': 'error',
      'msg': 'Connection to ads.example.org rejected',
    },
    {
      'time': '14:22:30',
      'lv': 'debug',
      'msg': 'Refreshing connection statistics',
    },
    {'time': '14:22:01', 'lv': 'info', 'msg': 'Kernel started successfully'},
  ];
  final _rules = <Map<String, Object?>>[
    {
      'id': 'docs',
      'scope': 'profile',
      'profileId': _profileId,
      'type': 'DOMAIN-SUFFIX',
      'payload': 'developer.mozilla.org',
      'target': 'Proxy',
    },
    {
      'id': 'nas',
      'scope': 'profile',
      'profileId': _profileId,
      'type': 'DOMAIN',
      'payload': 'nas.home.arpa',
      'target': '__HOME_ROUTER_WG__',
    },
    {
      'id': 'imported-0',
      'imported': true,
      'scope': 'profile',
      'profileId': _profileId,
      'type': 'RULE-SET',
      'payload': 'streaming',
      'target': 'Auto',
      'locked': true,
    },
    {
      'id': 'imported-1',
      'imported': true,
      'scope': 'profile',
      'profileId': _profileId,
      'type': 'MATCH',
      'payload': '',
      'target': 'Proxy',
      'locked': true,
    },
    {
      'id': 'private-net',
      'scope': 'global',
      'type': 'IP-CIDR',
      'payload': '192.168.0.0/16',
      'target': 'DIRECT',
    },
    {
      'id': 'telemetry',
      'scope': 'global',
      'type': 'DOMAIN-KEYWORD',
      'payload': 'telemetry',
      'target': 'REJECT',
    },
    {
      'id': 'streaming',
      'scope': 'sets',
      'type': 'RULE-SET',
      'payload': 'streaming',
      'target': '',
      'locked': true,
      'count': 174,
    },
  ];
  String? _activeProfileId = _profileId;
  static const _scripts = <Map<String, Object?>>[
    {'id': '1', 'label': '自定义分流覆写'},
    {'id': '2', 'label': '广告拦截脚本'},
  ];
  int _nextProfileId = 4;
  final _profiles = <Map<String, Object?>>[
    {
      'id': _profileId,
      'name': '主力机场 · Global',
      'type': 'url',
      'url': 'https://sub.example.net/api/v1/client/subscribe?token=sky',
      'used': 186 * 1024 * 1024 * 1024,
      'total': 500 * 1024 * 1024 * 1024,
      'expire': '2027-03-18',
      'updated': '2026-12-03',
      'nodes': 42,
    },
    {
      'id': 'preview-profile-2',
      'name': '备用线路 · BGP',
      'type': 'url',
      'url': 'https://backup.example.org/clash/profile.yaml',
      'used': 42 * 1024 * 1024 * 1024,
      'total': 200 * 1024 * 1024 * 1024,
      'expire': '2027-01-05',
      'updated': '2026-12-01',
      'nodes': 18,
    },
    {
      'id': 'preview-profile-3',
      'name': '家庭自建 · Custom 分流',
      'type': 'file',
      'url': '',
      'ageEncrypted': true,
      'used': 0,
      'total': 0,
      'expire': '本地自建',
      'updated': '2026-12-02',
      'nodes': 12,
    },
  ];
  String _groupName = 'Proxy';
  bool _hideIp = false;
  bool _ipv6 = true;
  bool _openLogs = true;
  String _dnsMode = 'inherit';
  int _mixedPort = 7890;
  double _memMb = 42;
  int _testRound = 0;

  late final Timer _trafficTimer;
  Timer? _probeTimer;
  Timer? _testTimer;
  bool _running = true;
  int? _startedAt = DateTime.now().millisecondsSinceEpoch - 3725000;
  String _mode = 'rule';
  bool _sysProxy = true;
  bool _tun = false;
  int _up = 328000;
  int _down = 2840000;
  int _totalUp = 642190234;
  int _totalDown = 3819402816;
  int _exitIndex = 0;
  String _exitPhase = 'fresh';
  bool _tunnelEnabled = true;
  bool _tunnelRoutes = true;
  String? _tunnelProfileId = _profileId;
  static const _interfaces = ['以太网 (Intel I225-V)', 'WLAN', '以太网 2'];
  String _nic = _interfaces.first;
  Map<String, Object?> _tunnelConfig = const {
    'localIp': '10.66.0.2/32',
    'primaryDirectory': {'address': 'wgdir.example.net:443'},
    'fallbackDirectories': [
      {'address': 'wgdir-backup.example.org:443'},
    ],
  };
  int _lastReply = DateTime.now().millisecondsSinceEpoch;
  int _tunnelReceived = 184239104;
  int _tunnelSent = 42819201;

  bool get _tunnelRunning =>
      _running &&
      _tunnelEnabled &&
      _tunnelProfileId != null &&
      _tunnelProfileId == _activeProfileId;

  late final SkyPreviewWindow? _window;
  _WindowPhase _windowPhase = _WindowPhase.unsupported;

  Future<void> _initializeWindow(SkyPreviewWindow window) async {
    final ready = await window._initialize();
    if (!mounted) {
      if (ready) {
        await window._step('restore detached window', () => window.setCustomFrame(false));
      }
      return;
    }
    setState(() => _windowPhase = ready ? _WindowPhase.ready : _WindowPhase.failed);
  }

  @override
  void initState() {
    super.initState();
    final window = _window = widget.window;
    if (window != null && window.supported) {
      _windowPhase = _WindowPhase.initializing;
      unawaited(_initializeWindow(window));
    }
    _trafficTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_running) return;
      setState(() {
        _up = (400000 + 220000 * math.sin(timer.tick / 5)).round();
        _down = (3100000 + 1700000 * math.sin(timer.tick / 7)).round();
        _totalUp += _up;
        _totalDown += _down;
        for (final connection in _connections) {
          final downRate = connection['downRate']! as int;
          final upRate = connection['upRate']! as int;
          final nextDown = downRate == 0
              ? 0
              : downRate + (timer.tick % 5 - 2) * 100;
          final nextUp = upRate == 0 ? 0 : upRate + (timer.tick % 3 - 1) * 50;
          connection['downRate'] = nextDown;
          connection['upRate'] = nextUp;
          connection['down'] = (connection['down']! as int) + nextDown;
          connection['up'] = (connection['up']! as int) + nextUp;
        }
        if (_tunnelRunning) {
          _lastReply = DateTime.now().millisecondsSinceEpoch;
          _tunnelReceived += _down;
          _tunnelSent += _up;
        }
      });
    });
  }

  Map<String, Object?> _buildSnapshot() => {
    'actions': _handlers.keys.toList(growable: false),
    'version': '0.8.92-preview',
    'coreStatus': _running ? 'connected' : 'disconnected',
    'safeMode': false,
    'running': _running,
    'startedAt': _startedAt,
    'mode': _mode,
    'sysProxy': _sysProxy,
    'tun': _tun,
    'mixedPort': _mixedPort,
    'dnsMode': _dnsMode,
    'ipv6': _ipv6,
    'ipv6ForcedByTunnel': false,
    'hideIp': _hideIp,
    'openLogs': _openLogs,
    'conns': _connections,
    'history': _history,
    'dnsList': _dnsList,
    'logs': _logs,
    'up': _up,
    'down': _down,
    'totalUp': _totalUp,
    'totalDown': _totalDown,
    'memMb': _memMb,
    'exitIp': _exitIps[_exitIndex],
    'exitPhase': _exitPhase,
    'groupName': _groupName,
    'favorites': _favorites.toList(),
    'activeProfileId': _activeProfileId,
    'rules': [
      for (final rule in _rules)
        if (rule['scope'] != 'profile' || rule['profileId'] == _activeProfileId)
          {
            ...rule,
            if (rule['scope'] == 'global') ...{
              'canToggle': _activeProfileId != null,
              'enabled':
                  !(_disabledRuleIds[_activeProfileId]?.contains(rule['id']) ??
                      false),
            },
          },
    ],
    'profileRuleTargets': const [
      'Proxy',
      'Auto',
      '__HOME_ROUTER_WG__',
      'DIRECT',
      'REJECT',
    ],
    'profiles': [
      for (final profile in _profiles)
        {
          for (final field in profile.entries)
            if (field.key != 'ageSecretKey') field.key: field.value,
          'updating': _profileUpdates.containsKey(profile['id']),
        },
    ],
    'groups': [
      for (final group in _groupTypes.entries)
        {
          'name': group.key,
          'type': group.value,
          'now': _proxySelection[group.key],
          'all': [
            if (group.key == 'Proxy')
              const {'name': 'Auto', 'proto': 'URLTest', 'isGroup': true},
            for (final node in _nodeProtocols.entries)
              {
                'name': node.key,
                'proto': node.value,
                if (node.key == 'HK-01 专线') 'mult': '1×',
                'delay': _nodeDelays[node.key],
                'testing': _testingNodes.contains(node.key),
              },
          ],
        },
    ],
    'tunnel': {
      'config': _tunnelConfig,
      'enabled': _tunnelEnabled,
      'routes': _tunnelRoutes,
      'profileId': _tunnelProfileId,
      'nic': _nic,
      'interfaces': _interfaces,
      'status': {
        'running': _tunnelRunning,
        if (_tunnelRunning) ...{
          'home': 'wg.example.net:51820',
          'physical': _nic.isEmpty ? _interfaces.first : _nic,
          'lastReply': _lastReply,
          'received': _tunnelReceived,
          'sent': _tunnelSent,
          'directoryIndex': 0,
        },
      },
    },
  };

  Future<Object> _handleDispatch(
    String action,
    Map<String, Object?> args,
  ) async {
    final handler = _handlers[action];
    if (!mounted || handler == null) return false;
    return handler(args);
  }

  bool _change(VoidCallback commit) {
    setState(commit);
    return true;
  }

  bool _takeover(Object? key, Object? enabled) {
    if (enabled is! bool) return false;
    return switch (key) {
      'sysProxy' => _change(() => _sysProxy = enabled),
      'tun' => _change(() => _tun = enabled),
      _ => false,
    };
  }

  late final Map<String, _PreviewHandler> _handlers = {
    'closeConn': (args) {
      final connection = _connections.where((c) => c['id'] == args['id']).firstOrNull;
      if (connection == null) return false;
      return _change(() {
        _connections.remove(connection);
        _history.insert(0, _closedConnection(connection));
      });
    },
    'closeAll': (_) => _change(() {
      _history.insertAll(0, _connections.map(_closedConnection));
      _connections.clear();
    }),
    'power': (args) {
      final enabled = args['enabled'];
      if (enabled is! bool) return false;
      return _change(() {
        _running = enabled;
        _startedAt = enabled ? DateTime.now().millisecondsSinceEpoch : null;
        if (!_running) {
          _up = 0;
          _down = 0;
        }
      });
    },
    'takeover': (args) => _takeover(args['key'], args['enabled']),
    'toggleSysProxy': (args) => _takeover('sysProxy',
        args.containsKey('enabled') ? args['enabled'] : !_sysProxy),
    'toggleTun': (args) => _takeover('tun',
        args.containsKey('enabled') ? args['enabled'] : !_tun),
    'mode': (args) {
      final mode = args['mode'];
      if (mode is! String || !const {'rule', 'global', 'direct'}.contains(mode)) {
        return false;
      }
      return _change(() => _mode = mode);
    },
    'refreshExit': (_) {
      _probeTimer?.cancel();
      setState(() => _exitPhase = 'probing');
      _probeTimer = Timer(const Duration(milliseconds: 450), () {
        if (!mounted) return;
        setState(() {
          _exitIndex = (_exitIndex + 1) % _exitIps.length;
          _exitPhase = 'fresh';
        });
      });
      return true;
    },
    'refresh': (args) {
      if (!const {'overview', 'proxies', 'profiles', 'routing', 'activity',
        'tunnel', 'settings'}.contains(args['page'])) {
        return false;
      }
      // Polling republishes the current snapshot; it isn't a peer probe.
      return _change(() {});
    },
    'tunnelStatus': (_) => true, // Status is already live in snapshotOverride.
    'tunnelToggle': (args) {
      final enabled = args['enabled'];
      return enabled is bool && _change(() => _tunnelEnabled = enabled);
    },
    'tunnelDependency': (args) {
      final enabled = args['enabled'];
      return enabled is bool && _change(() => _tunnelRoutes = enabled);
    },
    'tunnelBind': (args) {
      final id = args['id'];
      if (!args.containsKey('id') || (id != null && id is! String)) return false;
      if (id != null && !_profiles.any((p) => p['id'] == id)) return false;
      return _change(() => _tunnelProfileId = id as String?);
    },
    'tunnelNic': (args) {
      final name = args['name'];
      if (name is! String || (name.isNotEmpty && !_interfaces.contains(name))) return false;
      return _change(() => _nic = name);
    },
    'tunnelRefresh': (_) {
      if (!_tunnelRunning) return const {'error': '隧道尚未运行'};
      setState(() => _lastReply = DateTime.now().millisecondsSinceEpoch);
      return true;
    },
    'tunnelImport': (args) {
      final json = args['json'];
      return json is String ? _importTunnel(json) : false;
    },
    'selectGroup': (args) {
      final group = args['group'];
      return group is String && _groupTypes.containsKey(group) &&
          _change(() => _groupName = group);
    },
    'selectNode': (args) {
      final group = args['group'];
      final node = args['node'];
      if (group is! String || node is! String || _groupTypes[group] != 'Selector' ||
          !(_nodeProtocols.containsKey(node) || (group == 'Proxy' && node == 'Auto'))) {
        return false;
      }
      return _change(() => _proxySelection[group] = node);
    },
    'favoriteNode': (args) {
      final node = args['node'];
      if (node is! String || (!_nodeProtocols.containsKey(node) && node != 'Auto')) return false;
      return _change(() {
        if (!_favorites.remove(node)) _favorites.add(node);
      });
    },
    'testGroup': (args) => _groupTypes.containsKey(args['group']) &&
        _testNodes(_nodeProtocols.keys),
    'testNode': (args) {
      final node = args['node'];
      if (args.containsKey('group') && !_groupTypes.containsKey(args['group'])) return false;
      return node is String && _nodeProtocols.containsKey(node) && _testNodes([node]);
    },
    'settings': (args) => switch ((args['key'], args['value'])) {
      ('mixedPort', final int port) when port >= 1 && port <= 65535 =>
        _change(() => _mixedPort = port),
      ('dnsMode', final String mode) when const {'inherit', 'fake-ip', 'redir-host'}.contains(mode) =>
        _change(() => _dnsMode = mode),
      ('ipv6', final bool value) => _change(() => _ipv6 = value),
      ('hideIp', final bool value) => _change(() => _hideIp = value),
      ('openLogs', final bool value) => _change(() => _openLogs = value),
      _ => false,
    },
    'flushDns': (_) {
      setState(_dnsList.clear);
      return '预览 DNS 缓存已清空';
    },
    'runGc': (_) {
      setState(() => _memMb = math.max(24, _memMb - 2.5));
      return '已回收预览内核的闲置内存';
    },
    'updateGeo': (_) => '预览 Geo 数据库已是最新版本',
    'openBackup': (_) => '请在完整应用中打开本地备份管理',
    'openAbout': (_) => 'FlClash 0.8.92-preview · 仅模拟业务数据；主动复制会写入系统剪贴板',
    'checkUpdate': (_) => '当前为预览版本，请在完整应用中检查更新',
    'profileSelect': (args) {
      final id = args['id'];
      if (id is! String || !_profiles.any((p) => p['id'] == id)) return false;
      return _change(() => _activeProfileId = id);
    },
    'profileUpdate': (args) async {
      final profile = _profiles.where((p) =>
          p['id'] == args['id'] && p['type'] == 'url').firstOrNull;
      if (profile == null) return false;
      return await _updateProfile(profile) ? '订阅更新完成' : false;
    },
    'profileUpdateAll': (_) async {
      final results = await Future.wait(
        _profiles.where((p) => p['type'] == 'url').map(_updateProfile),
      );
      return results.isNotEmpty && results.every((ok) => ok) ? '全部订阅更新完成' : false;
    },
    for (final action in const ['profileDetail', 'profileEdit', 'profileExtendDetail',
      'profileSetScript', 'profileCopyLink', 'profileGetUrl', 'profileExport', 'profileDelete'])
      action: (args) => _handleProfileAction(action, args),
    'profilePreview': (args) {
      final profile = _profiles.where((p) => p['id'] == args['id']).firstOrNull;
      if (profile == null) return false;
      return {
        'id': profile['id'],
        'name': profile['name'],
        'yaml': '''# Sky UI preview configuration
# 预览不会写入配置文件；点击“复制 YAML”会写入系统剪贴板。
mixed-port: 7890
mode: rule
proxies:
  - name: HK-01
    type: ss
    server: hk.example.net
    port: 443
    udp: true
proxy-groups:
  - name: Proxy
    type: select
    proxies: [HK-01, DIRECT]
rules:
  - DOMAIN-SUFFIX,example.com,Proxy
  - MATCH,DIRECT
''',
      };
    },
    'profileImportUrl': (args) {
      final url = args['url'];
      final rawName = args['name'];
      if (url is! String || (rawName != null && rawName is! String)) return false;
      final parsed = skyProfileSubscriptionUri(url);
      if (parsed == null) return false;
      final name = (rawName as String?)?.trim() ?? '';
      _addProfile(name.isEmpty ? parsed.host : name, 'url', url);
      return '已导入订阅配置';
    },
    'profileImportFile': (_) {
      _addProfile('本地导入 · Custom.yaml', 'file', '');
      return '已导入本地配置';
    },
    for (final action in const ['ruleAdd', 'ruleToggle', 'ruleMove', 'ruleDelete'])
      action: (args) => _handleRuleAction(action, args),
  };

  Object _importTunnel(String json) {
    if (_activeProfileId == null) return const {'error': '请先选择活动配置'};
    try {
      final data = jsonDecode(json);
      if (data is! Map || data['localIp'] is! String) {
        return const {'error': '配置需要有效的 localIp'};
      }
      final localIp = (data['localIp'] as String).trim();
      final parts = localIp.split('/');
      final ip = InternetAddress.tryParse(parts.first);
      final prefix = parts.length == 2 ? int.tryParse(parts.last) : null;
      if (ip == null ||
          parts.length > 2 ||
          (parts.length == 2 &&
              (prefix == null ||
                  prefix < 0 ||
                  prefix > ip.rawAddress.length * 8))) {
        return const {'error': '配置需要有效的 localIp'};
      }

      Map<String, String> directory(Object? entry) {
        if (entry case {'address': final String raw}) {
          final address = raw.trim();
          final uri = Uri.tryParse(
            address.contains('://') ? address : 'https://$address',
          );
          if (uri != null &&
              uri.scheme == 'https' &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty &&
              !uri.hasFragment &&
              !RegExp(r'\s').hasMatch(address) &&
              uri.port > 0 &&
              uri.port <= 65535) {
            return {'address': address};
          }
        }
        throw const FormatException('目录需要有效的 HTTPS 地址或主机端点');
      }

      final fallbacks = data['fallbackDirectories'] ?? const [];
      if (fallbacks is! List) return const {'error': '备用目录应为列表'};
      final config = {
        'localIp': localIp,
        'primaryDirectory': directory(data['primaryDirectory']),
        'fallbackDirectories': fallbacks.map(directory).toList(),
      };
      setState(() {
        _tunnelConfig = config;
        _tunnelProfileId = _activeProfileId;
        _tunnelEnabled = true;
        _tunnelRoutes = true;
        _lastReply = DateTime.now().millisecondsSinceEpoch;
      });
      return true;
    } on FormatException catch (error) {
      return {'error': error.message};
    }
  }

  Map<String, Object?> _closedConnection(Map<String, Object?> connection) {
    final now = DateTime.now();
    final time = [
      now.hour,
      now.minute,
      now.second,
    ].map((part) => part.toString().padLeft(2, '0')).join(':');
    return {...connection, 'age': time, 'downRate': 0, 'upRate': 0};
  }

  bool _handleRuleAction(String action, Map<String, Object?> args) {
    final scope = args['scope'];
    final profileId = args['profileId'];
    if (scope != 'profile' && scope != 'global') return false;
    if ((scope == 'profile' || action == 'ruleToggle') &&
        (profileId == null || profileId != _activeProfileId)) {
      return false;
    }
    if (action == 'ruleAdd') {
      final type = args['type'];
      final payload = args['payload'];
      final target = args['target'];
      if (type is! String || type.trim().isEmpty ||
          payload is! String || (type != 'MATCH' && payload.trim().isEmpty) ||
          target is! String || target.trim().isEmpty) {
        return false;
      }
      setState(
        () => _rules.insert(0, {
          'id': 'preview-rule-${_nextRuleId++}',
          'scope': scope,
          'profileId': scope == 'profile' ? profileId : null,
          'type': args['type'],
          'payload': args['payload'],
          'target': args['target'],
        }),
      );
      return true;
    }

    final movable = [
      for (final (index, rule) in _rules.indexed)
        if (rule['scope'] == scope &&
            rule['locked'] != true &&
            (scope == 'global' || rule['profileId'] == profileId))
          index,
    ];
    final id = args['id'];
    final position = movable.indexWhere((index) => _rules[index]['id'] == id);
    if (position < 0) return false;
    final index = movable[position];
    switch (action) {
      case 'ruleToggle':
        if (scope != 'global' || profileId is! String) return false;
        setState(() {
          final disabled = _disabledRuleIds.putIfAbsent(profileId, () => {});
          if (!disabled.remove(id)) disabled.add(id);
        });
      case 'ruleMove':
        final direction = args['direction'];
        if (direction is! int || direction.abs() != 1) return false;
        final next = position + direction;
        if (next < 0 || next >= movable.length) return false;
        final other = movable[next];
        setState(() {
          final rule = _rules[index];
          _rules[index] = _rules[other];
          _rules[other] = rule;
        });
      case 'ruleDelete':
        setState(() {
          _rules.removeAt(index);
          for (final disabled in _disabledRuleIds.values) {
            disabled.remove(id);
          }
        });
    }
    return true;
  }

  Object _handleProfileAction(String action, Map<String, Object?> args) {
    final id = args['id'];
    final profile = _profiles.where((item) => item['id'] == id).firstOrNull;
    if (id is! String || profile == null) return false;
    final isUrl = profile['type'] == 'url';
    switch (action) {
      case 'profileExtendDetail':
        return {'scriptId': profile['scriptId'], 'scripts': _scripts};
      case 'profileSetScript':
        final value = args['scriptId'];
        if (!args.containsKey('scriptId') ||
            (value != null && value is! String) ||
            (value != null && value != '' && !_scripts.any((s) => s['id'] == value))) {
          return false;
        }
        return _change(() => profile['scriptId'] = value == '' ? null : value);
      case 'profileDetail':
        return <String, Object?>{
          'id': id,
          'name': profile['name'],
          'type': profile['type'],
          'url': profile['url'],
          'autoUpdate': profile['autoUpdate'] ?? true,
          'autoUpdateMinutes': profile['autoUpdateMinutes'] ?? 1440,
          'ageSecretKey': profile['ageSecretKey'] ?? '',
        };
      case 'profileCopyLink':
      case 'profileGetUrl':
        return isUrl ? {'url': profile['url']} : false;
      case 'profileExport':
        return profile['type'] == 'custom' ? false : '预览模式：已模拟导出配置文件';
      case 'profileEdit':
        final name = args['name'];
        final url = args['url'];
        final minutes = args['autoUpdateMinutes'];
        if ((args.containsKey('name') && (name is! String || name.trim().isEmpty)) ||
            (args.containsKey('ageSecretKey') && args['ageSecretKey'] is! String) ||
            (isUrl && args.containsKey('url') &&
                (url is! String || skyProfileSubscriptionUri(url) == null)) ||
            (args.containsKey('autoUpdate') && args['autoUpdate'] is! bool) ||
            (args.containsKey('autoUpdateMinutes') && (minutes is! int || minutes < 1))) {
          return false;
        }
        return _change(() => profile.addAll({
          if (args.containsKey('name')) 'name': name,
          if (args.containsKey('ageSecretKey')) 'ageSecretKey': args['ageSecretKey'],
          if (isUrl && args.containsKey('url')) 'url': url,
          if (isUrl && args.containsKey('autoUpdate')) 'autoUpdate': args['autoUpdate'],
          if (isUrl && args.containsKey('autoUpdateMinutes')) 'autoUpdateMinutes': minutes,
        }));
      case 'profileDelete':
        setState(() {
          _cancelProfileUpdates(id);
          _profiles.remove(profile);
          _rules.removeWhere((rule) => rule['scope'] == 'profile' && rule['profileId'] == id);
          _disabledRuleIds.remove(id);
          if (_tunnelProfileId == id) _tunnelProfileId = null;
          if (_activeProfileId == id) {
            _activeProfileId = _profiles.firstOrNull?['id'] as String?;
          }
        });
        return true;
    }
    return false;
  }

  void _addProfile(String name, String type, String url) {
    final id = 'preview-profile-${_nextProfileId++}';
    setState(() {
      _profiles.add({
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'used': 0,
        'total': 0,
      });
      _activeProfileId ??= id;
    });
  }

  Future<bool> _updateProfile(Map<String, Object?> profile) {
    final id = profile['id']! as String;
    final result = Completer<bool>();
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 450), () {
      setState(() {
        profile['updated'] = DateTime.now().toIso8601String().split('T').first;
        final jobs = _profileUpdates[id]!;
        jobs.remove(timer);
        if (jobs.isEmpty) _profileUpdates.remove(id);
      });
      result.complete(true);
    });
    setState(() => _profileUpdates.putIfAbsent(id, () => {})[timer] = result);
    return result.future;
  }

  void _cancelProfileUpdates(String id) {
    final jobs = _profileUpdates.remove(id);
    if (jobs == null) return;
    for (final job in jobs.entries) {
      job.key.cancel();
      job.value.complete(false);
    }
  }

  bool _testNodes(Iterable<String> nodes) {
    if (_testingNodes.isNotEmpty) return false;
    setState(() => _testingNodes.addAll(nodes));
    _testTimer = Timer(const Duration(milliseconds: 450), () {
      setState(() {
        final jitter = (++_testRound * 7) % 15;
        final delays = {
          'HK-01 专线': 42 + jitter,
          'JP-Tokyo 02': 69 + jitter,
          'SG-01 低延迟': 34 + jitter,
          'US-West 03': _testRound.isOdd ? 0 : 147 + jitter,
        };
        for (final node in _testingNodes) {
          _nodeDelays[node] = delays[node]!;
        }
        _testingNodes.clear();
      });
    });
    return true;
  }

  @override
  void dispose() {
    _trafficTimer.cancel();
    _probeTimer?.cancel();
    _testTimer?.cancel();
    for (final id in _profileUpdates.keys.toList()) {
      _cancelProfileUpdates(id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: 'FlClash Sky UI Preview',
    color: const Color(0xff006bea),
    debugShowCheckedModeBanner: false,
    builder: (context, _) => Consumer(
      builder: (context, ref, child) {
        final theme = SkyThemeData.fromAppearance(
          ref.watch(skyAppearanceProvider),
        );
        final media = MediaQuery.of(context);
        final ready = _windowPhase == _WindowPhase.ready;
        return Stack(
          fit: StackFit.expand,
          children: [
            MediaQuery(
              data: ready
                  ? media.copyWith(padding: media.padding.copyWith(
                      top: math.max(media.padding.top, 36),
                    ))
                  : media,
              child: child!,
            ),
            if (ready)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _SkyPreviewTitleBar(theme: theme, window: _window!),
              ),
          ],
        );
      },
      child: SkyNativeView(
        snapshotOverride: () => _buildSnapshot(),
        onDispatchOverride: _handleDispatch,
      ),
    ),
  );
}

class _SkyPreviewTitleBar extends StatelessWidget {
  const _SkyPreviewTitleBar({required this.theme, required this.window});

  final SkyThemeData theme;
  final SkyPreviewWindow window;

  void _send(SkyPreviewWindowGesture gesture) => unawaited(window._gesture(gesture));

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => _send(SkyPreviewWindowGesture.drag),
              onDoubleTap: () => _send(SkyPreviewWindowGesture.toggleMaximize),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('业务数据仅在内存中模拟 · 主动复制会写入系统剪贴板',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: theme.textStyle(size: 12, color: theme.ink2),
                  ),
                ),
              ),
            ),
          ),
          _WindowControlButton(
            theme: theme,
            kind: _WindowCaptionKind.minimize,
            onPressed: () => _send(SkyPreviewWindowGesture.minimize),
          ),
          _WindowControlButton(
            theme: theme,
            kind: _WindowCaptionKind.maximize,
            onPressed: () => _send(SkyPreviewWindowGesture.toggleMaximize),
          ),
          _WindowControlButton(
            theme: theme,
            kind: _WindowCaptionKind.close,
            isClose: true,
            onPressed: () => _send(SkyPreviewWindowGesture.close),
          ),
        ],
      ),
    );
  }
}

enum _WindowCaptionKind { minimize, maximize, close }

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    required this.theme,
    required this.kind,
    required this.onPressed,
    this.isClose = false,
  });

  final SkyThemeData theme;
  final _WindowCaptionKind kind;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final background = _hovered
        ? (widget.isClose ? const Color(0xffe11d48) : widget.theme.panelHover)
        : const Color(0x00000000);
    final foreground = _hovered && widget.isClose
        ? const Color(0xffffffff)
        : widget.theme.ink2;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: SizedBox(
          width: 44,
          height: 36,
          child: ColoredBox(
            color: background,
            child: Center(
              child: CustomPaint(
                size: const Size(10, 10),
                painter: _WindowCaptionPainter(
                  kind: widget.kind,
                  color: foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowCaptionPainter extends CustomPainter {
  const _WindowCaptionPainter({required this.kind, required this.color});

  final _WindowCaptionKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..color = color
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke;

    switch (kind) {
      case _WindowCaptionKind.minimize:
        final y = (size.height / 2).floorToDouble() + 0.5;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      case _WindowCaptionKind.maximize:
        canvas.drawRect(
          Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
          paint,
        );
      case _WindowCaptionKind.close:
        paint.strokeCap = StrokeCap.round;
        final bounds = (Offset.zero & size).deflate(paint.strokeWidth / 2);
        canvas.drawLine(bounds.topLeft, bounds.bottomRight, paint);
        canvas.drawLine(bounds.topRight, bounds.bottomLeft, paint);
    }
  }

  @override
  bool shouldRepaint(_WindowCaptionPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}
