import 'dart:async';
import 'dart:convert';
import 'dart:io' show NetworkInterface;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

class NetworkTunnelView extends ConsumerStatefulWidget {
  const NetworkTunnelView({super.key});

  @override
  ConsumerState<NetworkTunnelView> createState() => _NetworkTunnelViewState();
}

class _NetworkTunnelViewState extends ConsumerState<NetworkTunnelView> {
  late final Future<List<String>> _interfaces = NetworkInterface.list().then(
    (items) => [
      for (final item in items)
        if (item.includesIPv4) item.name,
    ],
  );
  Timer? _timer;
  Map<String, dynamic> _status = const {};
  int _statusGeneration = 0;
  int? _pollingGeneration;
  bool _importing = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    ref.listenManual(coreStatusProvider, (_, _) => _invalidateStatus());
    ref.listenManual(
      networkSettingProvider.select((value) => value.networkTunnel),
      (_, _) => _invalidateStatus(),
    );
    ref.listenManual(currentProfileIdProvider, (_, _) => _invalidateStatus());
    unawaited(_poll());
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_poll()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _invalidateStatus() {
    if (!mounted) return;
    _statusGeneration++;
    setState(() => _status = const {});
    unawaited(_poll());
  }

  Future<void> _poll() async {
    final generation = _statusGeneration;
    if (!mounted ||
        _pollingGeneration == generation ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    _pollingGeneration = generation;
    try {
      final value = await ref
          .read(coreHandlerProvider)
          .getNetworkTunnelStatus();
      if (mounted && generation == _statusGeneration) {
        setState(() => _status = value);
      }
    } catch (_) {
      if (mounted && generation == _statusGeneration) {
        setState(() => _status = const {});
      }
    } finally {
      if (_pollingGeneration == generation) _pollingGeneration = null;
    }
  }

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
      if (size == null || size == 0 || size > 65536) {
        throw const FormatException();
      }
      final bytes = await file.readBytes();
      if (bytes.length > 65536) throw const FormatException();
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

  Future<void> _refresh() async {
    final generation = _statusGeneration;
    try {
      await ref.read(coreHandlerProvider).refreshNetworkTunnel();
      if (mounted && generation == _statusGeneration) await _poll();
    } catch (_) {
      if (mounted && generation == _statusGeneration) {
        setState(() => _status = const {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final settings = ref.watch(
      networkSettingProvider.select((v) => v.networkTunnel),
    );
    final profileId = ref.watch(currentProfileIdProvider);
    final connected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final active = settings.appliesTo(profileId);
    final running =
        connected && active && settings.enabled && _status['running'] == true;
    final received = (_status['received'] as num?)?.toInt() ?? 0;
    final lastReply = (_status['lastReply'] as num?)?.toInt() ?? 0;
    final recent =
        lastReply > 0 &&
        DateTime.now().millisecondsSinceEpoch ~/ 1000 - lastReply < 60;
    final error = _status['error'] as String? ?? '';
    final state = !settings.configured
        ? l.tunnelUnconfigured
        : !active
        ? l.tunnelProfileMismatch
        : !connected
        ? l.tunnelCoreStopped
        : !settings.enabled
        ? (settings.extension ? l.tunnelDependencyOff : l.tunnelDisabled)
        : !running
        ? l.tunnelWaiting
        : recent && received > 0
        ? l.tunnelReceiving
        : l.tunnelWaiting;
    final colors = context.colorScheme;
    final caption = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    Widget panel(List<Widget> children) => DecoratedBox(
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colors),
        shape: AppShape.lg.copyWith(side: colors.cardEdge),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: children,
        ),
      ),
    );
    Widget heading(Glyph glyph, String label) => Row(
      spacing: 8,
      children: [
        GlyphIcon(glyph, size: 19, color: colors.primary),
        Expanded(child: Text(label, style: AppTextStyle.headline.of(context))),
      ],
    );
    Widget fact(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          Text(label, style: caption),
          Text(
            value,
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
        ],
      ),
    );
    final embedded =
        !ScaffoldSurface.of(context).isModal &&
        ModalRoute.of(context)?.impliesAppBarDismissal != true;
    final profiles = settings.configured
        ? ref.watch(profilesProvider)
        : const <Profile>[];
    final profile = profiles
        .where((p) => p.id == settings.profileId)
        .firstOrNull;
    Widget pickerButton(String value, List<PopupMenuItem> items) => PopupAnchor(
      targetBuilder: (open) => TonalButton(
        size: TonalButtonSize.compact,
        label: value,
        onPressed: items.isEmpty ? null : open,
      ),
      popupBuilder: (_) => PopupMenu(items: items),
    );
    Widget toggle(String label, bool value, ValueChanged<bool> update) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        PressRegion(
          onTap: active ? () => update(!value) : null,
          child: Text(
            label,
            style: AppTextStyle.footnote.of(context, emphasized: true),
          ),
        ),
        Switch(value: active && value, onChanged: active ? update : null),
      ],
    );
    final summary = panel([
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  shape: AppShape.md,
                  color: colors.primary.withValues(alpha: .09),
                ),
                child: GlyphIcon(
                  AppGlyphs.networkTunnel,
                  size: 22,
                  color: colors.primary,
                ),
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'WireGuard ${l.networkTunnel}',
                          style: AppTextStyle.headline.of(context),
                        ),
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            shape: AppShape.full,
                            color: colors.primary.withValues(alpha: .09),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            child: Text(
                              state,
                              style: caption.copyWith(color: colors.primary),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(l.profile, style: caption),
                        pickerButton(
                          profile?.realLabel ??
                              settings.profileId?.toString() ??
                              l.none,
                          [
                            for (final p in profiles)
                              PopupMenuItem(
                                label: p.realLabel,
                                checked: p.id == settings.profileId,
                                onPressed: () =>
                                    _update((v) => v.copyWith(profileId: p.id)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 5,
            children: [
              toggle(
                'WireGuard',
                settings.enabled,
                (value) => _update((v) => v.copyWith(enabled: value)),
              ),
              toggle(
                l.tunnelExtension,
                settings.extension,
                (value) => _update((v) => v.copyWith(extension: value)),
              ),
              TonalButton(
                size: TonalButtonSize.compact,
                label: l.tunnelRefresh,
                onPressed: running ? _refresh : null,
              ),
              FilledButton(
                onPressed: _importing ? null : _import,
                child: Text(l.tunnelImport),
              ),
            ],
          ),
        ],
      ),
      const Divider(height: 1),
      if (_message != null) Text(_message!),
      Text(
        settings.configured ? l.tunnelRoutingHelp : l.tunnelImportHelp,
        style: caption,
      ),
      if (settings.configured && (settings.extension || settings.enabled))
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () =>
                _update((v) => v.copyWith(enabled: false, extension: false)),
            child: Text(l.tunnelDisableAll),
          ),
        ),
    ]);
    Widget tile(String label, String value) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: ShapeDecoration(
        shape: AppShape.all(12).copyWith(side: colors.cardEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: caption),
          Text(
            value,
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
        ],
      ),
    );
    final status = panel([
      heading(AppGlyphs.connections, l.tunnelStatus),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l.interfaceName, style: caption),
          if (settings.configured)
            FutureBuilder<List<String>>(
              future: _interfaces,
              builder: (context, snapshot) => pickerButton(
                settings.interfaceName.isEmpty
                    ? l.auto
                    : settings.interfaceName,
                [
                  for (final nic in {
                    '',
                    settings.interfaceName,
                    ...?snapshot.data,
                  })
                    PopupMenuItem(
                      label: nic.isEmpty ? l.auto : nic,
                      checked: nic == settings.interfaceName,
                      onPressed: () =>
                          _update((v) => v.copyWith(interfaceName: nic)),
                    ),
                ],
              ),
            )
          else
            Text(l.auto, style: caption),
        ],
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Expanded(
            child: tile(l.ipAddress, settings.ip.isEmpty ? '—' : settings.ip),
          ),
          Expanded(
            child: tile(
              l.tunnelEndpoint,
              running ? '${_status['home'] ?? '—'}' : '—',
            ),
          ),
        ],
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Expanded(
            child: tile(
              l.tunnelLastReply,
              lastReply > 0
                  ? DateTime.fromMillisecondsSinceEpoch(
                      lastReply * 1000,
                    ).showFull
                  : '—',
            ),
          ),
          Expanded(
            child: tile(
              l.tunnelTraffic,
              running
                  ? '${l.upload} ${_status['sent'] ?? 0} B · ${l.download} $received B'
                  : '—',
            ),
          ),
        ],
      ),
      if (running) ...[
        if (_status['physical'] case final String physical
            when physical.isNotEmpty)
          fact(l.ipAddress, physical),
        fact(
          l.tunnelDirectory,
          error.isNotEmpty
              ? l.tunnelDirectoryFailed
              : (_status['lastQuery'] as num? ?? 0) > 0
              ? l.tunnelDirectoryReady
              : l.tunnelWaiting,
        ),
      ],
      Text(l.tunnelStatusHelp, style: caption),
    ]);
    final directories = panel([
      heading(AppGlyphs.link, l.tunnelDirectory),
      if (settings.configured) ...[
        fact(l.tunnelPrimaryDirectory, '${settings.host}:${settings.port}'),
        for (final (i, backup) in settings.fallbacks.indexed)
          fact(l.tunnelBackupDirectory(i + 1), '${backup.host}:${backup.port}'),
      ] else
        const Text('—'),
      const Divider(height: 1),
      fact(
        l.tunnelFailoverPolicy,
        settings.fallbacks.isEmpty
            ? l.tunnelNoFallback
            : l.tunnelFailoverInOrder,
      ),
    ]);
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final small = MediaQuery.sizeOf(context).width <= 600;
        return ListView(
          padding: EdgeInsets.fromLTRB(
            small ? 16 : 32,
            small ? 16 : 24,
            small ? 16 : 32,
            24 + context.bottomInset,
          ),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1104),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    summary,
                    if (MediaQuery.sizeOf(context).width > 1060 &&
                        constraints.maxWidth >= 700)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 14,
                        children: [
                          Expanded(flex: 43, child: status),
                          Expanded(flex: 57, child: directories),
                        ],
                      )
                    else ...[
                      status,
                      directories,
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
    return embedded ? body : BaseScaffold(title: l.networkTunnel, body: body);
  }
}
