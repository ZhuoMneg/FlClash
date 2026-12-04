import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/widgets/widgets.dart' show BannerLevel;
import 'package:flutter/services.dart';
import 'package:prism_ui/prism_ui.dart' show TextButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import 'bridge.dart';

const _assetRoot = 'design/sky-ui';
const _contentPolicy =
    "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
    "font-src 'self'; img-src 'self' data:; connect-src 'none'; "
    "frame-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'";

Future<void> _writePage(Directory directory, String token) async {
  final index = await rootBundle.loadString('$_assetRoot/index.html');
  final html = index
      .replaceFirst(
        '<meta charset="UTF-8" />',
        '<meta charset="UTF-8" />\n'
            '<meta http-equiv="Content-Security-Policy" '
            'content="$_contentPolicy" />',
      )
      .replaceFirst(
        RegExp(
          r'<link rel="stylesheet" href="https://fonts.googleapis.com/[^"]+" />',
        ),
        '<link rel="stylesheet" href="inter.css" />',
      );
  final source = await rootBundle.loadString('$_assetRoot/app.js');
  final adapter = await rootBundle.loadString('$_assetRoot/host.js');
  await Future.wait([
    File(path.join(directory.path, 'index.html')).writeAsString(html),
    File(
      path.join(directory.path, 'app.js'),
    ).writeAsString(composeSkyUiScript(source, adapter, token)),
    File(path.join(directory.path, 'inter.css')).writeAsString(
      '@font-face{font-family:Inter;src:url(Inter-Variable.ttf);'
      'font-weight:100 900;font-display:swap}',
    ),
    for (final name in ['styles.css', 'app-icon.svg', 'Inter-Variable.ttf'])
      _copyAsset('$_assetRoot/$name', directory, name),
  ]);
}

Future<void> _copyAsset(String asset, Directory directory, String name) async {
  final bytes = await rootBundle.load(asset);
  await File(path.join(directory.path, name)).writeAsBytes(
    bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
}

@visibleForTesting
String composeSkyUiScript(String source, String adapter, String token) {
  const cut = '  const activitySamples =';
  const open = '/* sky-source\n';
  const close = '\n*/';
  final prototype = source.replaceAll('\r\n', '\n');
  final host = adapter.replaceAll('\r\n', '\n');
  final start = prototype.indexOf(cut);
  final end = host.indexOf(close);
  if (start < 0 || !host.startsWith(open) || end < 0) {
    throw const FormatException('Unexpected Sky UI source layout');
  }
  var script = prototype.substring(0, start);
  final replacements = jsonDecode(host.substring(open.length, end)) as List;
  for (final entry in replacements.cast<List>()) {
    final from = entry[0] as String;
    if (!script.contains(from)) {
      throw const FormatException('Sky UI source and adapter differ');
    }
    script = script.replaceAll(from, entry[1] as String);
  }
  return '$script  const skyHostToken = ${jsonEncode(token)};\n$host';
}

class SkyUiView extends ConsumerStatefulWidget {
  const SkyUiView({super.key, required this.onOpenHome});

  final VoidCallback onOpenHome;

  @override
  ConsumerState<SkyUiView> createState() => _SkyUiViewState();
}

class _SkyUiViewState extends ConsumerState<SkyUiView> {
  static const _channel = MethodChannel('flclash/sky_ui');
  static const _opensNative = {
    'openAbout',
    'openBackup',
    'checkUpdate',
    'power',
    'profileImportFile',
    'profileImportUrl',
    'takeover',
  };

  final _canvas = GlobalKey();
  late final String _token;
  late final SkyUiBridge _bridge;
  late Future<void> _startup;
  OutboundIpProbe? _outboundProbe;
  Timer? _timer;
  Rect? _bounds;
  String? _error;
  String? _lastSnapshot;
  String _page = 'overview';
  bool _opened = false;
  bool _ready = false;
  bool _publishing = false;
  bool _routeVisible = false;
  bool _visible = false;
  int _nativeActions = 0;
  int _bannerId = 0;
  VoidCallback? _bannerTap;

  @override
  void initState() {
    super.initState();
    final random = Random.secure();
    _token = List.generate(
      24,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    _bridge = SkyUiBridge(ref, context);
    _channel.setMethodCallHandler(_onMessage);
    dialogs.presentBanner = _presentBanner;
    _startup = _start();
  }

  Future<void> _start() async {
    try {
      final cache = await appPath.cacheDir.future;
      if (!mounted) return;
      final directory = await Directory(
        path.join(cache.path, 'sky-ui'),
      ).create(recursive: true);
      await _writePage(directory, _token);
      if (!mounted) return;
      await _channel.invokeMethod<void>('open', {'directory': directory.path});
      if (!mounted) return;
      _opened = true;
      _scheduleBounds();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_visible && ref.read(appVisibleProvider)) {
          unawaited(_publish(refresh: true));
        }
      });
      await _publish();
    } on PlatformException catch (error) {
      _showError(error.message ?? 'Microsoft Edge WebView2');
    } catch (error) {
      commonPrint.log('Sky UI startup: ${error.runtimeType}');
      _showError('Microsoft Edge WebView2');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
    unawaited(_syncVisibility());
  }

  Future<void> _onMessage(MethodCall call) async {
    if (!mounted) return;
    if (call.method == 'error') {
      _showError(call.arguments as String);
      return;
    }
    if (call.method != 'message' || call.arguments is! String) return;
    final Object? decoded;
    try {
      final first = jsonDecode(call.arguments as String);
      decoded = first is String ? jsonDecode(first) : first;
    } on FormatException {
      return;
    }
    if (decoded is! Map ||
        decoded['token'] != _token ||
        decoded['action'] is! String) {
      return;
    }
    final action = decoded['action'] as String;
    final arguments = decoded['arg'];
    final args = arguments is Map
        ? Map<String, dynamic>.from(arguments)
        : <String, dynamic>{};
    if (action == 'ready') {
      _ready = true;
      _lastSnapshot = null;
      await _publish();
      return;
    }
    if (!_ready) return;
    if (action == 'bannerTap') {
      if (args['id'] == _bannerId) {
        final tap = _bannerTap;
        _bannerTap = null;
        tap?.call();
      }
      return;
    }
    if (action == 'refresh') {
      final page = args['page'];
      if (page is String && page != _page) {
        _page = page;
        _syncProbe();
        if (page == 'tunnel') {
          try {
            await _bridge.dispatch('tunnelInterfaces', const {});
          } catch (_) {
            // A later visit or manual refresh can retry enumeration.
          }
        }
      }
      await _publish(refresh: true);
      return;
    }
    final native = _opensNative.contains(action);
    if (native) {
      _nativeActions++;
      await _syncVisibility();
    }
    try {
      final value = await _bridge.dispatch(action, args);
      if (!mounted) return;
      await _publish();
      await _send({'kind': 'done', 'action': action, 'value': value});
    } catch (error) {
      commonPrint.log('Sky UI $action: ${error.runtimeType}');
      if (mounted) {
        await _send({
          'kind': 'error',
          'action': action,
          'message': error is MessageException
              ? error.message
              : context.appLocalizations.error,
        });
      }
    } finally {
      if (native && mounted) {
        _nativeActions--;
        await _syncVisibility();
      }
    }
  }

  Future<void> _send(Map<String, Object?> message) =>
      _channel.invokeMethod<void>('send', jsonEncode(message));

  bool _presentBanner(String text, BannerLevel level, VoidCallback? onTap) {
    if (!_ready || !_visible) return false;
    final id = ++_bannerId;
    _bannerTap = onTap;
    unawaited(
      _send({
        'kind': 'banner',
        'text': text,
        'level': level.name,
        'id': onTap == null ? null : id,
      }),
    );
    return true;
  }

  Future<void> _publish({bool refresh = false}) async {
    if (!mounted || !_ready || !_opened || _publishing) return;
    _publishing = true;
    try {
      if (refresh) {
        try {
          await _bridge.dispatch('refresh', {'page': _page});
        } catch (error) {
          commonPrint.log('Sky UI refresh: ${error.runtimeType}');
        }
      }
      if (!mounted) return;
      final snapshot = jsonEncode(_bridge.snapshot());
      if (snapshot != _lastSnapshot) {
        await _channel.invokeMethod<void>(
          'send',
          '{"kind":"snapshot","value":$snapshot}',
        );
        _lastSnapshot = snapshot;
      }
    } catch (error) {
      commonPrint.log('Sky UI snapshot: ${error.runtimeType}');
    } finally {
      _publishing = false;
    }
  }

  void _scheduleBounds() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _opened) unawaited(_syncBounds());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _syncBounds() async {
    final canvas = _canvas.currentContext?.findRenderObject();
    if (canvas is! RenderBox || !canvas.hasSize) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final origin = canvas.localToGlobal(Offset.zero) * ratio;
    final bounds = origin & (canvas.size * ratio);
    if (bounds != _bounds) {
      _bounds = bounds;
      await _channel.invokeMethod<void>('bounds', {
        'left': bounds.left.round(),
        'top': bounds.top.round(),
        'width': bounds.width.round(),
        'height': bounds.height.round(),
      });
    }
    if (mounted) await _syncVisibility();
  }

  Future<void> _syncVisibility() async {
    final visible =
        _opened &&
        _routeVisible &&
        _bounds?.isEmpty == false &&
        _nativeActions == 0 &&
        _error == null;
    if (visible == _visible) return;
    _visible = visible;
    _syncProbe();
    await _channel.invokeMethod<void>('visible', visible);
  }

  void _syncProbe() {
    final needed =
        _visible &&
        ref.read(appVisibleProvider) &&
        (_page == 'overview' || _page == 'proxies') &&
        ref.read(isStartProvider) &&
        !ref.read(suspendProvider) &&
        !ref.read(safeModeProvider);
    if (needed && _outboundProbe == null) {
      final probe = ref.read(outboundIpProbeProvider.notifier);
      probe.watch(skyRoutedOutbound);
      _outboundProbe = probe;
    } else if (!needed && _outboundProbe != null) {
      _outboundProbe!.unwatch(skyRoutedOutbound);
      _outboundProbe = null;
    }
  }

  Future<void> _retry() async {
    if (_error == null) return;
    setState(() => _error = null);
    _timer?.cancel();
    _ready = false;
    _opened = false;
    _bounds = null;
    await _close();
    if (mounted) _startup = _start();
  }

  Future<void> _close() async {
    await _startup;
    await _channel.invokeMethod<void>('close');
  }

  @override
  void dispose() {
    _timer?.cancel();
    _outboundProbe?.unwatch(skyRoutedOutbound);
    dialogs.presentBanner = null;
    _channel.setMethodCallHandler(null);
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(isStartProvider, (_, _) => _syncProbe());
    ref.listen(appVisibleProvider, (_, _) => _syncProbe());
    ref.listen(suspendProvider, (_, _) => _syncProbe());
    ref.listen(safeModeProvider, (_, _) => _syncProbe());
    final profileId = ref.watch(currentProfileIdProvider);
    if (profileId != null) {
      ref.listen(profileRulesProvider(profileId), (_, _) {
        unawaited(_publish());
      });
      ref.listen(profileDisabledRuleIdsProvider(profileId), (_, _) {
        unawaited(_publish());
      });
    }
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    return LayoutBuilder(
      builder: (context, constraints) {
        _scheduleBounds();
        return SizedBox.expand(
          key: _canvas,
          child: _error == null
              ? const ColoredBox(color: Color(0xFFFFFFFF))
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      TextButton(
                        onPressed: _retry,
                        child: Text(context.appLocalizations.retry),
                      ),
                      TextButton(
                        onPressed: widget.onOpenHome,
                        child: const Text('FlClash Home'),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
