import 'dart:async';
import 'dart:io';

import 'package:fl_clash/bootstrap.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/hotkey_manager.dart';
import 'package:fl_clash/manager/manager.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart' show NetworkState;

import 'pages/pages.dart';

Widget buildManagerStack({
  required bool isDesktop,
  required Future<void> Function(NetworkState state) onConnectivityChanged,
  Stream<ProcessSignal>? terminateSignals,
  bool skyFrame = false,
  required Widget child,
}) {
  final platformApp = isDesktop
      ? WindowHeaderContainer(skyFrame: skyFrame, child: child)
      : VpnManager(child: child);
  final state = AppStateManager(
    child: CoreManager(
      child: ConnectivityManager(
        onConnectivityChanged: onConnectivityChanged,
        child: platformApp,
      ),
    ),
  );
  final platformState = isDesktop
      ? WindowManager(
          terminateSignals: terminateSignals,
          child: TrayManager(
            child: HotKeyManager(child: ProxyManager(child: state)),
          ),
        )
      : AndroidManager(child: TileManager(child: state));
  return AppEnvManager(
    child: LocaleManager(child: ThemeManager(child: platformState)),
  );
}

class Application extends ConsumerStatefulWidget {
  const Application({super.key});

  @override
  ConsumerState<Application> createState() => ApplicationState();
}

class ApplicationState extends ConsumerState<Application> {
  final _skyMode = ValueNotifier(_SkyRenderMode.nativeFlutter);
  Timer? _autoUpdateProfilesTaskTimer;
  bool _startupFailed = false;
  bool _preHasVpn = false;
  // Windows can only watch SIGINT and SIGHUP.
  final _terminateSignals = system.isDesktop && !system.isWindows
      ? ProcessSignal.sigterm.watch()
      : null;

  @override
  void initState() {
    super.initState();
    SystemNavigator.setFrameworkHandlesBack(true);
    _scheduleAttach();
  }

  void _scheduleAttach([int retriesLeft = 12]) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (globalState.navigatorKey.currentContext == null) {
        if (retriesLeft > 0) {
          _scheduleAttach(retriesLeft - 1);
        } else {
          _reportStartupFailure('Navigator not ready');
        }
        return;
      }
      try {
        await bootstrap.attach();
      } catch (error) {
        if (mounted) _reportStartupFailure('attach: ${error.runtimeType}');
        return;
      }
      if (!mounted) return;
      _autoUpdateProfilesTask();
      _initLink();
      if (!safeModeBuild) {
        unawaited(app?.initShortcuts());
      }
    });
    binding.scheduleFrame();
  }

  void _reportStartupFailure(String reason) {
    commonPrint.log('Application startup: $reason', logLevel: LogLevel.warning);
    setState(() => _startupFailed = true);
  }

  void _retryStartup() {
    if (!_startupFailed) return;
    setState(() => _startupFailed = false);
    _scheduleAttach();
  }

  void _initLink() {
    linkManager.initAppLinksListen((url) async {
      if (!mounted) return;
      unawaited(window?.show());
      final message = currentAppLocalizations.createProfileFromUrlTip(url);
      final parts = message.split(url);
      final res = await dialogs.showMessage(
        title: currentAppLocalizations.addProfile,
        message: TextSpan(
          children: [
            TextSpan(text: parts.first),
            TextSpan(
              text: url,
              style: TextStyle(
                color: context.colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: context.colorScheme.primary,
              ),
            ),
            if (parts.length > 1) TextSpan(text: parts.last),
          ],
        ),
      );
      if (!mounted || res != true) return;
      unawaited(
        ref.read(profilesActionProvider.notifier).addProfileFromLink(url),
      );
    });
  }

  void _autoUpdateProfilesTask() {
    _autoUpdateProfilesTaskTimer = Timer(const Duration(minutes: 20), () async {
      Future<void> step(String name, Future<void> Function() run) async {
        if (!mounted) return;
        try {
          await run();
        } catch (error) {
          commonPrint.log(
            'Auto-update $name failed: ${error.runtimeType}',
            logLevel: LogLevel.warning,
          );
        }
      }

      try {
        await step('profiles', () async {
          await ref.read(profilesActionProvider.notifier).autoUpdateProfiles();
        });
        await step('resources', () async {
          await ref.read(resourcesActionProvider.notifier).autoUpdate();
        });
        await step('modules', () async {
          await ref.read(mitmModulesActionProvider.notifier).autoUpdate();
        });
      } finally {
        if (mounted) _autoUpdateProfilesTask();
      }
    });
  }

  Future<void> _handleConnectivityChanged(NetworkState state) async {
    commonPrint.log(
      'connectivityChanged wifi: ${state.wifi} vpn: ${state.vpn}',
    );
    unawaited(ref.read(systemActionProvider.notifier).updateLocalIp());
    final hasVpn = state.vpn;
    if (_preHasVpn == hasVpn) {
      ref.read(routeTrackerProvider.notifier).bumpHostEpoch();
      // Android's NetworkObserver tells the Core about a new network itself.
      if (system.isDesktop) {
        debouncer.call(
          FunctionTag.networkChange,
          ref.read(coreActionProvider.notifier).reportNetworkChange,
          duration: const Duration(milliseconds: 200),
        );
      }
    }
    _preHasVpn = hasVpn;
  }

  @override
  Widget build(context) {
    if (_startupFailed) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xff202124),
          child: Center(
            child: Semantics(
              button: true,
              child: GestureDetector(
                onTap: _retryStartup,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '应用启动失败，点击重试',
                    style: AppTextStyle.callout
                        .of(context)
                        .copyWith(color: const Color(0xffffffff)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Consumer(
      builder: (_, ref, child) {
        final locale = ref.watch(
          appSettingProvider.select((state) => state.locale),
        );
        final themeProps = ref.watch(themeSettingProvider);
        final textScale = themeProps.textScale;
        final prismApp = PrismApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: globalState.navigatorKey,
          onNavigationNotification: (_) => true,
          localizationsDelegates: const [
            appLocalizationsDelegate,
            AppUiLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, child) {
            return ValueListenableBuilder(
              valueListenable: _skyMode,
              builder: (context, mode, child) => buildManagerStack(
                isDesktop: system.isDesktop,
                onConnectivityChanged: _handleConnectivityChanged,
                terminateSignals: _terminateSignals,
                skyFrame:
                    system.isWindows && mode == _SkyRenderMode.nativeFlutter,
                child: child!,
              ),
              child: child,
            );
          },
          title: appName,
          locale: getLocaleForString(locale),
          supportedLocales: AppLocalizations.supportedLocales,
          themeMode: themeProps.themeMode,
          theme: watchAppTheme(ref, Brightness.light),
          darkTheme: watchAppTheme(ref, Brightness.dark),
          textScale: textScale.enable ? textScale.scale : null,
          minTextScale: minTextScale,
          maxTextScale: maxTextScale,
          liquidGlass: switch (themeProps.liquidGlass) {
            LiquidGlassMode.none => null,
            LiquidGlassMode.ultra => LiquidGlassQuality.ultra,
            LiquidGlassMode.standard => LiquidGlassQuality.standard,
          },
          emojiFont: (family: FontFamily.twEmoji.value, pattern: emojiPattern),
          stackedBanners: !ref.watch(isMobileViewProvider),
          bannerTopInset: ref.watch(overlayTopOffsetProvider),
          remoteFocus: system.isTV,
          floatingKeyboard: app?.floatingKeyboard,
          onGenerateRoute: (settings) => HomeRoute(
            settings: settings,
            builder: (_) => KeyboardInsetHold(child: child!),
          ),
        );
        final desktopWindow = window;
        return desktopWindow == null
            ? prismApp
            : HiddenWindowFocusGuard(
                shown: desktopWindow.shown,
                child: prismApp,
              );
      },
      child: system.isWindows
          ? _SkyRenderHost(mode: _skyMode)
          : const HomePage(),
    );
  }

  @override
  void dispose() {
    _skyMode.dispose();
    linkManager.destroy();
    _autoUpdateProfilesTaskTimer?.cancel();
    super.dispose();
  }
}

enum _SkyRenderMode { nativeFlutter, webView, classicHome }

class _SkyRenderHost extends StatelessWidget {
  const _SkyRenderHost({required this.mode});

  final ValueNotifier<_SkyRenderMode> mode;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: mode,
    builder: (context, value, _) => switch (value) {
      _SkyRenderMode.nativeFlutter => SkyNativeView(
        onOpenWebView: () => mode.value = _SkyRenderMode.webView,
        onOpenHome: () => mode.value = _SkyRenderMode.classicHome,
      ),
      _SkyRenderMode.webView => SkyUiView(
        onOpenHome: () => mode.value = _SkyRenderMode.classicHome,
      ),
      _SkyRenderMode.classicHome => const HomePage(),
    },
  );
}
