import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/network_tunnel_status.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

class NetworkTunnelView extends ConsumerStatefulWidget {
  const NetworkTunnelView({super.key});

  @override
  ConsumerState<NetworkTunnelView> createState() => _NetworkTunnelViewState();
}

class _NetworkTunnelViewState
    extends NetworkTunnelStatusState<NetworkTunnelView> {
  bool _importing = false;
  String? _message;

  void _update(NetworkTunnelSettings Function(NetworkTunnelSettings) update) {
    ref
        .read(networkSettingProvider.notifier)
        .update(
          (state) => state.copyWith(networkTunnel: update(state.networkTunnel)),
        );
  }

  Future<void> _import() async {
    final l = context.appLocalizations;
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) {
      setState(() => _message = l.tunnelSelectProfile);
      return;
    }
    setState(() {
      _importing = true;
      _message = null;
    });
    try {
      final file = await picker.pickerFile();
      if (file == null) return;
      final size = await file.length();
      if (size == null || size == 0 || size > networkTunnelImportMaxBytes) {
        throw const FormatException();
      }
      final bytes = await file.readBytes();
      if (bytes.length > networkTunnelImportMaxBytes) {
        throw const FormatException();
      }
      final settings = parseNetworkTunnelImport(utf8.decode(bytes), profileId);
      if (!mounted) return;
      if (ref.read(currentProfileIdProvider) != profileId) {
        setState(() => _message = l.tunnelSelectProfile);
        return;
      }
      _update((_) => settings);
      setState(() => _message = l.tunnelImportDone);
    } catch (_) {
      if (mounted) setState(() => _message = l.tunnelImportFailed);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final settings = ref.watch(
      networkSettingProvider.select((v) => v.networkTunnel),
    );
    final state = statusLabel(settings, summary: false);
    final running = status['running'] == true;
    final received = (status['received'] as num?)?.toInt() ?? 0;
    return BaseScaffold(
      title: l.networkTunnel,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          generateSection(
            items: [
              ListItem(
                title: Text(l.tunnelImport),
                onTap: _importing ? null : _import,
              ),
              if (_message != null) ListItem(title: Text(_message!)),
            ],
            footer: l.tunnelImportHelp,
          ),
          if (settings.configured)
            generateSection(
              items: [
                ConfigToggleItem(
                  title: (_) => 'WireGuard',
                  selector: networkSettingProvider.select(
                    (v) => v.networkTunnel.enabled,
                  ),
                  onChanged: (_, value) =>
                      _update((v) => v.copyWith(enabled: value)),
                ),
                ConfigToggleItem(
                  title: (l) => l.tunnelExtension,
                  selector: networkSettingProvider.select(
                    (v) => v.networkTunnel.extension,
                  ),
                  onChanged: (_, value) =>
                      _update((v) => v.copyWith(extension: value)),
                ),
                ListItem(
                  title: Text(l.tunnelDisableAll),
                  onTap: () => _update(
                    (v) => v.copyWith(enabled: false, extension: false),
                  ),
                ),
              ],
              footer: l.tunnelRoutingHelp,
            ),
          generateSection(
            title: l.tunnelStatus,
            items: [
              ListItem(title: Text(state)),
              if (running) ...[
                ListItem(
                  title: Text(l.tunnelEndpoint),
                  subtitle: Text('${status['home'] ?? '—'}'),
                ),
                ListItem(
                  title: Text(l.tunnelTraffic),
                  subtitle: Text('↑ ${status['sent'] ?? 0} B   ↓ $received B'),
                ),
                ListItem(
                  title: Text(l.tunnelDirectory),
                  subtitle: Text(
                    directoryFailed
                        ? l.tunnelDirectoryFailed
                        : (status['lastQuery'] as num? ?? 0) > 0
                        ? l.tunnelDirectoryReady
                        : l.tunnelWaiting,
                  ),
                ),
                ListItem(
                  title: Text(l.tunnelRefresh),
                  onTap: refreshing ? null : refresh,
                  trailing: refreshing ? const ActivityIndicator() : null,
                ),
                if (refreshFailed) ListItem(title: Text(l.tunnelRefreshFailed)),
              ],
            ],
            footer: l.tunnelStatusHelp,
          ),
        ],
      ),
    );
  }
}
