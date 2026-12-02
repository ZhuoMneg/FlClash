import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'sky_shell.dart';
import 'tokens/sky_theme.dart';
import 'widgets/sky_button.dart';
import 'widgets/sky_card.dart';
import 'widgets/sky_chip.dart';
import 'widgets/sky_icons.dart';
import 'widgets/sky_input.dart';
import 'widgets/sky_progress.dart';
import 'widgets/sky_segmented.dart';
import 'widgets/sky_switch.dart';
import 'widgets/sky_toast.dart';

class SkyNativeView extends ConsumerStatefulWidget {
  const SkyNativeView({super.key, this.onOpenWebView, this.onOpenHome});

  final VoidCallback? onOpenWebView;
  final VoidCallback? onOpenHome;

  @override
  ConsumerState<SkyNativeView> createState() => _SkyNativeViewState();
}

class _SkyNativeViewState extends ConsumerState<SkyNativeView> {
  final _textController = TextEditingController();
  SkyDestination _destination = SkyDestination.overview;
  String _segment = 'rule';
  String _selection = 'auto';
  bool _switchValue = true;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(skyAppearanceProvider);
    final theme = SkyThemeData.fromAppearance(appearance);
    return SkyTheme(
      data: theme,
      child: Overlay.wrap(
        child: SkyToastOverlay(
          child: SkyShell(
            destination: _destination,
            onDestinationChanged: (value) =>
                setState(() => _destination = value),
            child: Builder(builder: (context) => _workbench(context, theme)),
          ),
        ),
      ),
    );
  }

  Widget _workbench(BuildContext context, SkyThemeData theme) {
    final notifier = ref.read(skyAppearanceProvider.notifier);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _destination.label,
                      key: const ValueKey('sky-current-destination'),
                      style: theme.textStyle(
                        size: 26,
                        weight: 750,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Sky UI 阶段 1 视觉验收工作台',
                      style: theme.textStyle(size: 13, color: theme.ink2),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SkyButton(
                      onPressed: widget.onOpenWebView,
                      child: const Text('对比 WebView2 原版'),
                    ),
                    SkyButton(
                      onPressed: widget.onOpenHome,
                      child: const Text('经典界面'),
                    ),
                    SkyButton(
                      variant: SkyButtonVariant.primary,
                      onPressed: () => SkyToastOverlay.show(context, '这是一条提示'),
                      child: const Text('触发 Toast'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '外观', subtitle: '实时调整主题和布局'),
                  const SizedBox(height: 14),
                  _SettingRow(
                    title: '主题模式',
                    child: SkySegmentedControl<SkyThemeMode>(
                      value: theme.mode,
                      options: const {
                        SkyThemeMode.light: '浅色',
                        SkyThemeMode.dark: '深色',
                        SkyThemeMode.black: '纯黑',
                      },
                      onChanged: notifier.setTheme,
                    ),
                  ),
                  _SettingRow(
                    title: '强调色',
                    child: Wrap(
                      spacing: 1,
                      runSpacing: 8,
                      children: [
                        for (final accent in SkyAccent.values)
                          _AccentSwatch(
                            key: ValueKey('sky-accent-${accent.name}'),
                            accent: accent,
                            selected: theme.accentChoice == accent,
                            onTap: () => notifier.setAccent(accent),
                          ),
                      ],
                    ),
                  ),
                  _SettingRow(
                    title: 'Dock 模糊',
                    child: SkySwitch(
                      label: 'Dock 模糊',
                      value: theme.dockBlur,
                      onChanged: notifier.setDockBlur,
                    ),
                  ),
                  _SettingRow(
                    title: '紧凑模式',
                    child: SkySwitch(
                      label: '紧凑模式',
                      value: theme.compact,
                      onChanged: notifier.setCompact,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '原子组件', subtitle: '交互与视觉状态'),
                  const SizedBox(height: 14),
                  _ExampleLabel('按钮', theme: theme),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SkyButton(
                        variant: SkyButtonVariant.primary,
                        onPressed: () {},
                        child: const Text('主要按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.ghost,
                        onPressed: () {},
                        child: const Text('幽灵按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.subtle,
                        onPressed: () {},
                        child: const Text('次要按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.danger,
                        onPressed: () {},
                        child: const Text('危险操作'),
                      ),
                      SkyIconButton(
                        icon: const SkyIcon(SkyIcons.x),
                        label: '关闭',
                        onPressed: () {},
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('状态标签', theme: theme),
                  const Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SkyChip(label: '默认', tone: SkyChipTone.neutral),
                      SkyChip(
                        label: '正常',
                        tone: SkyChipTone.good,
                        showDot: true,
                      ),
                      SkyChip(
                        label: '警告',
                        tone: SkyChipTone.warn,
                        showDot: true,
                      ),
                      SkyChip(
                        label: '错误',
                        tone: SkyChipTone.bad,
                        showDot: true,
                      ),
                      SkyChip(label: '强调', tone: SkyChipTone.accent),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('选择与输入', theme: theme),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SkySegmentedControl<String>(
                        value: _segment,
                        options: const {
                          'rule': '规则',
                          'global': '全局',
                          'direct': '直连',
                        },
                        onChanged: (value) => setState(() => _segment = value),
                      ),
                      SkySwitch(
                        value: _switchValue,
                        onChanged: (value) =>
                            setState(() => _switchValue = value),
                        label: '示例开关',
                      ),
                      SizedBox(
                        width: 220,
                        child: SkyTextField(
                          controller: _textController,
                          placeholder: '输入内容',
                          label: '示例输入',
                          clearLabel: '清除',
                        ),
                      ),
                      SkySelect<String>(
                        value: _selection,
                        options: const {
                          'auto': '自动选择',
                          'manual': '手动选择',
                          'direct': '直连',
                        },
                        onChanged: (value) =>
                            setState(() => _selection = value),
                        label: '示例选择',
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('进度', theme: theme),
                  const SkyProgressBar(value: .64),
                  const SizedBox(height: 20),
                  _ExampleLabel('列表', theme: theme),
                  SkyDividerList(
                    children: [
                      _ListRow('上传', '36.8 KB/s', theme: theme),
                      _ListRow('下载', '845.2 KB/s', theme: theme),
                      _ListRow('运行时间', '02:18:42', theme: theme),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('图标', theme: theme),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final icon in SkyIcons.values)
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: theme.tint,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          alignment: Alignment.center,
                          child: SkyIcon(icon, color: theme.accentInk),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '后续阶段', subtitle: '页面与业务接入预览'),
                  const SizedBox(height: 14),
                  Text(
                    '阶段 2–7 将逐步接入概览、代理、配置、分流、连接、隧道与设置。',
                    style: theme.textStyle(size: 13, color: theme.ink2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Padding(
      padding: theme.settingsRowPadding,
      child: Wrap(
        spacing: 24,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 112,
            child: Text(title, style: theme.textStyle(weight: 600)),
          ),
          child,
        ],
      ),
    );
  }
}

class _ExampleLabel extends StatelessWidget {
  const _ExampleLabel(this.label, {required this.theme});

  final String label;
  final SkyThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(label, style: theme.textStyle(size: 13, color: theme.ink2)),
    );
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow(this.label, this.value, {required this.theme});

  final String label;
  final String value;
  final SkyThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: theme.textStyle(color: theme.ink3)),
        ),
        Text(value, style: theme.textStyle(weight: 600, tabularFigures: true)),
      ],
    );
  }
}

class _AccentSwatch extends StatefulWidget {
  const _AccentSwatch({
    super.key,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final SkyAccent accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_AccentSwatch> createState() => _AccentSwatchState();
}

class _AccentSwatchState extends State<_AccentSwatch> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final color = SkyThemeData(accent: widget.accent).accent;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.accent.name,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              child: AnimatedScale(
                duration: const Duration(milliseconds: 120),
                scale: _hovered ? 1.1 : 1,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.panel, width: 2),
                    boxShadow: widget.selected || _focused
                        ? [
                            BoxShadow(color: theme.panel, spreadRadius: 2),
                            BoxShadow(color: theme.accentInk, spreadRadius: 4),
                          ]
                        : [BoxShadow(color: theme.lineStrong, spreadRadius: 1)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
