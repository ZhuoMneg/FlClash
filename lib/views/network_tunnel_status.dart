import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/network_tunnel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract class NetworkTunnelStatusState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T>
    with WidgetsBindingObserver, ActivePollingMixin<T> {
  Map<String, dynamic> status = const {};
  int _generation = 0;
  bool _readFailed = false;
  bool refreshing = false;
  bool refreshFailed = false;

  @override
  Duration get pollInterval => const Duration(seconds: 3);

  @override
  bool get canPoll {
    if (!super.canPoll) return false;
    final settings = ref.read(networkSettingProvider).networkTunnel;
    return settings.enabled &&
        settings.appliesTo(ref.read(currentProfileIdProvider)) &&
        ref.read(coreStatusProvider) == CoreStatus.connected;
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(coreStatusProvider, (_, _) => _invalidateStatus());
    ref.listenManual(currentProfileIdProvider, (_, _) => _invalidateStatus());
    ref.listenManual(
      networkSettingProvider.select((state) => state.networkTunnel),
      (_, _) => _invalidateStatus(),
    );
  }

  void _invalidateStatus() {
    _generation++;
    setState(() {
      status = const {};
      _readFailed = refreshFailed = refreshing = false;
    });
    restartPolling();
  }

  @override
  Future<void> poll(PollGuard isCurrent) async {
    try {
      final value = await ref.read(networkTunnelProvider.notifier).status();
      if (!isCurrent()) return;
      setState(() {
        status = value;
        _readFailed = false;
      });
    } catch (_) {
      if (isCurrent()) setState(() => _readFailed = true);
    }
  }

  Future<void> refresh() async {
    if (refreshing) return;
    final generation = _generation;
    setState(() {
      refreshing = true;
      refreshFailed = false;
    });
    var success = false;
    try {
      success = await ref.read(networkTunnelProvider.notifier).refresh();
    } catch (_) {
      success = false;
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          refreshing = false;
          refreshFailed = !success;
        });
        if (success) restartPolling();
      }
    }
  }

  bool get directoryFailed => (status['error'] as String? ?? '').isNotEmpty;

  String statusLabel(NetworkTunnelSettings settings, {required bool summary}) {
    final l = context.appLocalizations;
    final active = settings.appliesTo(ref.watch(currentProfileIdProvider));
    final connected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    if (!settings.configured) return l.tunnelUnconfigured;
    if (!active) return l.tunnelProfileMismatch;
    if (!settings.enabled) {
      return !summary && settings.extension
          ? l.tunnelDependencyOff
          : l.tunnelDisabled;
    }
    if (!connected) return l.tunnelCoreStopped;
    if (_readFailed) return l.tunnelStatusFailed;
    if (summary && directoryFailed) return l.tunnelDirectoryFailed;
    final lastReply = status['lastReply'] as num? ?? 0;
    final recent =
        lastReply > 0 &&
        DateTime.now().millisecondsSinceEpoch / 1000 - lastReply < 60;
    return status['running'] == true &&
            recent &&
            (status['received'] as num? ?? 0) > 0
        ? l.tunnelReceiving
        : l.tunnelWaiting;
  }
}
