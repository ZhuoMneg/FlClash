import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:rust_api/window.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'views/sky_ui/flutter/sky_native_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesStorePlatform.instance =
      InMemorySharedPreferencesStore.empty();
  runApp(const ProviderScope(child: SkyPreviewApp()));
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      await RustLib.init();
      await desktopWindow.ensureInitialized();
      await desktopWindow.setSize(const Size(1280, 820));
      await desktopWindow.setMinimumSize(const Size(380, 400));
      await desktopWindow.show();
      await desktopWindow.focus();
    } catch (_) {}
  }
}

class SkyPreviewApp extends StatefulWidget {
  const SkyPreviewApp({super.key});

  @override
  State<SkyPreviewApp> createState() => _SkyPreviewAppState();
}

class _SkyPreviewAppState extends State<SkyPreviewApp> {
  static const _exitIps = ['104.28.210.42', '198.51.100.77', '203.0.113.19'];
  static const _profileId = 'preview-profile';
  static const _groupName = 'Proxy';
  static const _nodes = [
    {
      'name': 'HK-01 专线',
      'proto': 'VLESS',
      'delay': 48,
      'isGroup': false,
      'testing': false,
    },
    {
      'name': 'JP-Tokyo 02',
      'proto': 'Trojan',
      'delay': 76,
      'isGroup': false,
      'testing': false,
    },
    {
      'name': 'SG-01 低延迟',
      'proto': 'Shadowsocks',
      'delay': 39,
      'isGroup': false,
      'testing': false,
    },
    {
      'name': 'US-West 03',
      'proto': 'VLESS',
      'delay': 153,
      'isGroup': false,
      'testing': false,
    },
  ];

  late final Timer _trafficTimer;
  Timer? _probeTimer;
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
  int _tunnelReceived = 184239104;
  int _tunnelSent = 42819201;

  @override
  void initState() {
    super.initState();
    _trafficTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_running) return;
      setState(() {
        _up = (400000 + 220000 * math.sin(timer.tick / 5)).round();
        _down = (3100000 + 1700000 * math.sin(timer.tick / 7)).round();
        _totalUp += _up;
        _totalDown += _down;
        if (_tunnelEnabled) {
          _tunnelReceived += _down;
          _tunnelSent += _up;
        }
      });
    });
  }

  Map<String, Object?> _buildSnapshot() => {
    'actions': const [
      'power',
      'refreshExit',
      'takeover',
      'mode',
      'tunnelToggle',
      'selectGroup',
      'selectNode',
      'favoriteNode',
      'testGroup',
      'testNode',
      'tunnelStatus',
    ],
    'version': '0.8.92-preview',
    'coreStatus': _running ? 'connected' : 'disconnected',
    'safeMode': false,
    'running': _running,
    'startedAt': _startedAt,
    'mode': _mode,
    'sysProxy': _sysProxy,
    'tun': _tun,
    'mixedPort': 7890,
    'dnsMode': 'inherit',
    'ipv6': true,
    'ipv6ForcedByTunnel': false,
    'hideIp': false,
    'openLogs': false,
    'up': _up,
    'down': _down,
    'totalUp': _totalUp,
    'totalDown': _totalDown,
    'memMb': 42,
    'exitIp': _exitIps[_exitIndex],
    'exitPhase': _exitPhase,
    'groupName': _groupName,
    'favorites': const ['HK-01 专线', 'JP-Tokyo 02'],
    'activeProfileId': _profileId,
    'groups': const [
      {
        'name': _groupName,
        'type': 'Selector',
        'now': 'HK-01 专线',
        'all': [
          {
            'name': 'Auto',
            'proto': 'URLTest',
            'isGroup': true,
            'testing': false,
          },
          ..._nodes,
        ],
      },
      {'name': 'Auto', 'type': 'URLTest', 'now': 'SG-01 低延迟', 'all': _nodes},
      {
        'name': 'GLOBAL',
        'type': 'Selector',
        'now': 'JP-Tokyo 02',
        'all': _nodes,
      },
    ],
    'tunnel': {
      'config': const {'localIp': '10.66.0.2/32'},
      'enabled': _tunnelEnabled,
      'routes': true,
      'profileId': _profileId,
      'nic': 'wg0',
      'status': {
        'running': _tunnelEnabled && _running,
        'home': 'wg.example.net:51820',
        'received': _tunnelReceived,
        'sent': _tunnelSent,
      },
    },
  };

  Object _handleDispatch(String action, Map<String, Object?> args) {
    final enabled = args['enabled'] == true;
    switch (action) {
      case 'power':
        setState(() {
          _running = enabled;
          _startedAt = enabled ? DateTime.now().millisecondsSinceEpoch : null;
          if (!_running) {
            _up = 0;
            _down = 0;
          }
        });
      case 'takeover':
        setState(() {
          switch (args['key']) {
            case 'sysProxy':
              _sysProxy = enabled;
            case 'tun':
              _tun = enabled;
          }
        });
      case 'mode':
        if (args['mode'] case final String mode
            when const {'rule', 'global', 'direct'}.contains(mode)) {
          setState(() => _mode = mode);
        }
      case 'refreshExit':
        _probeTimer?.cancel();
        setState(() => _exitPhase = 'probing');
        _probeTimer = Timer(const Duration(milliseconds: 450), () {
          if (!mounted) return;
          setState(() {
            _exitIndex = (_exitIndex + 1) % _exitIps.length;
            _exitPhase = 'fresh';
          });
        });
      case 'tunnelToggle':
        setState(() => _tunnelEnabled = enabled);
      default:
        return '预览模式：已触发 $action';
    }
    return true;
  }

  @override
  void dispose() {
    _trafficTimer.cancel();
    _probeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: 'FlClash Sky UI Preview',
    color: const Color(0xff006bea),
    debugShowCheckedModeBanner: false,
    builder: (context, _) => SkyNativeView(
      snapshotOverride: () => _buildSnapshot(),
      onDispatchOverride: _handleDispatch,
    ),
  );
}
