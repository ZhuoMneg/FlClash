import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/function.dart';
import 'package:fl_clash/common/network_tunnel_runtime.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final networkTunnelProvider = NotifierProvider<NetworkTunnelController, void>(
  NetworkTunnelController.new,
);

class NetworkTunnelController extends Notifier<void> {
  NetworkTunnelSettings? _running;
  final _lifecycle = SerialTaskScheduler();

  @override
  void build() {}

  bool get available =>
      !safeModeBuild && system.isWindows && !ref.read(safeModeProvider);

  NetworkTunnelSettings? get selected => available
      ? activeNetworkTunnel(
          ref.read(networkSettingProvider).networkTunnel,
          ref.read(currentProfileIdProvider),
        )
      : null;

  bool get _current =>
      _running != null &&
      ref.read(coreStatusProvider) == CoreStatus.connected &&
      _running == selected;

  Future<Map<String, dynamic>> status() async {
    if (!_current) return const {};
    final previous = _running;
    final result = await networkTunnelRuntime.status();
    return ref.mounted && _current && previous == _running ? result : const {};
  }

  Future<bool> refresh() async =>
      _current && await networkTunnelRuntime.refresh();

  Future<void> networkChanged() async {
    if (available && _running != null) {
      await networkTunnelRuntime.networkChanged();
    }
  }

  NetworkTunnelSettings? get running => _running;

  Future<void> use(NetworkTunnelSettings? settings) =>
      _lifecycle.run(() => _use(settings));

  // A stop or a newer selection may already have superseded a failed apply.
  Future<void> restore(NetworkTunnelSettings attempted, NetworkTunnelSettings? previous) =>
      _lifecycle.run(() async {
        if (_running == attempted) await _use(previous);
      });

  Future<void> _use(NetworkTunnelSettings? settings) async {
    if (settings == _running || (settings != null && !available)) return;
    if (settings == null) {
      await networkTunnelRuntime.stop();
    } else {
      await networkTunnelRuntime.configure({
        ...settings.toJson(),
        'cacheDirectory': await appPath.homeDirPath,
      });
    }
    _running = settings;
  }
}
