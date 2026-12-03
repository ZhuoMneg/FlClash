import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:rust_api/window.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'views/sky_ui/flutter/sky_native_view.dart';
import 'views/sky_ui/flutter/tokens/sky_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesStorePlatform.instance =
      InMemorySharedPreferencesStore.empty();
  runApp(const ProviderScope(child: SkyPreviewApp()));
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      await RustLib.init();
      await desktopWindow.ensureInitialized();
      await desktopWindow.setTitleBarStyle(TitleBarStyle.hidden);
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
  String _groupName = 'Proxy';
  bool _hideIp = false;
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
      'settings',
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
    'hideIp': _hideIp,
    'openLogs': false,
    'up': _up,
    'down': _down,
    'totalUp': _totalUp,
    'totalDown': _totalDown,
    'memMb': 42,
    'exitIp': _exitIps[_exitIndex],
    'exitPhase': _exitPhase,
    'groupName': _groupName,
    'favorites': _favorites.toList(),
    'activeProfileId': _profileId,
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
      case 'selectGroup':
        if (args['group'] case final String group
            when _groupTypes.containsKey(group)) {
          setState(() => _groupName = group);
        }
      case 'selectNode':
        if (args case {'group': final String group, 'node': final String node}
            when _groupTypes[group] == 'Selector' &&
                (_nodeProtocols.containsKey(node) ||
                    (group == 'Proxy' && node == 'Auto'))) {
          setState(() => _proxySelection[group] = node);
        }
      case 'favoriteNode':
        if (args['node'] case final String node) {
          setState(() {
            if (!_favorites.remove(node)) _favorites.add(node);
          });
        }
      case 'testGroup':
        if (_groupTypes.containsKey(args['group']) && _testingNodes.isEmpty) {
          _testProxyGroup();
        }
      case 'settings':
        if (args['key'] == 'hideIp') {
          setState(() => _hideIp = args['value'] == true);
        }
      default:
        return '预览模式：已触发 $action';
    }
    return true;
  }

  void _testProxyGroup() {
    // Each preview group contains the same four leaf nodes.
    setState(() => _testingNodes.addAll(_nodeProtocols.keys));
    _testTimer = Timer(const Duration(milliseconds: 450), () {
      setState(() {
        final jitter = (++_testRound * 7) % 15;
        _nodeDelays.addAll({
          'HK-01 专线': 42 + jitter,
          'JP-Tokyo 02': 69 + jitter,
          'SG-01 低延迟': 34 + jitter,
          'US-West 03': _testRound.isOdd ? 0 : 147 + jitter,
        });
        _testingNodes.clear();
      });
    });
  }

  @override
  void dispose() {
    _trafficTimer.cancel();
    _probeTimer?.cancel();
    _testTimer?.cancel();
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
        return ColoredBox(
          color: theme.bg,
          child: Column(
            children: [
              _SkyPreviewTitleBar(theme: theme),
              Expanded(child: child!),
            ],
          ),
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
  const _SkyPreviewTitleBar({required this.theme});

  final SkyThemeData theme;

  Future<void> _toggleMaximize() async {
    if (await desktopWindow.isMaximized()) {
      await desktopWindow.unmaximize();
    } else {
      await desktopWindow.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ColoredBox(
        color: theme.bg,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => unawaited(desktopWindow.startDragging()),
                onDoubleTap: () => unawaited(_toggleMaximize()),
                child: const SizedBox.expand(),
              ),
            ),
            _WindowControlButton(
              theme: theme,
              kind: _WindowCaptionKind.minimize,
              onPressed: () => unawaited(desktopWindow.minimize()),
            ),
            _WindowControlButton(
              theme: theme,
              kind: _WindowCaptionKind.maximize,
              onPressed: () => unawaited(_toggleMaximize()),
            ),
            _WindowControlButton(
              theme: theme,
              kind: _WindowCaptionKind.close,
              isClose: true,
              onPressed: () => unawaited(desktopWindow.close()),
            ),
          ],
        ),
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
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    switch (kind) {
      case _WindowCaptionKind.minimize:
        canvas.drawLine(
          Offset(0, size.height / 2),
          Offset(size.width, size.height / 2),
          paint,
        );
      case _WindowCaptionKind.maximize:
        canvas.drawRect(Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1), paint);
      case _WindowCaptionKind.close:
        canvas.drawLine(Offset.zero, Offset(size.width, size.height), paint);
        canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_WindowCaptionPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}
