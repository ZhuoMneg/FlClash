import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/tunnel_recipe.dart';
import 'package:fl_clash/providers/network_tunnel.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/actions/setup_profile.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

typedef _PushPlan = ({
  AppliedConfig applied,
  CoreOptions options,
  TailscaleInbound inbound,
  HostSettings host,
  bool skip,
});

sealed class SetupResult {
  const SetupResult();

  static const applied = SetupApplied();
  static const failed = SetupFailed();
}

sealed class _Build {
  const _Build();
}

final class _Built extends _Build {
  const _Built(this.state, this.profile);

  final SetupState state;
  final BuiltProfile profile;
}

final class _Unbuilt extends _Build {
  const _Unbuilt(this.failure);

  final String failure;
}

final class SetupApplied extends SetupResult {
  const SetupApplied();
}

final class SetupFailed extends SetupResult {
  const SetupFailed();
}

/// [restarted] was joined as the grant was made.
final class SetupNeedsFreshSession extends SetupResult {
  final Future<bool> restarted;

  const SetupNeedsFreshSession(this.restarted);
}

final class SetupWithoutSession extends SetupResult {
  const SetupWithoutSession();
}

sealed class SetupAdmission {
  const SetupAdmission();
}

final class Admitted extends SetupAdmission {
  final DesktopCoreSession? session;

  const Admitted(this.session);
}

final class Refused extends SetupAdmission {
  final SetupResult result;

  const Refused(this.result);
}

typedef BuildProfileFn =
    Future<BuiltProfile> Function({
      required SetupState setupState,
      required ConfigInputs inputs,
    });

class SetupConfigApplier {
  SetupConfigApplier({
    required Ref Function() ref,
    required CoreController Function() core,
    required Future<SetupAdmission> Function(CoreRestart? restart) admit,
    required bool Function(DesktopCoreSession? session) admitsTun,
    required BuildProfileFn buildProfile,
    required Profile? Function() recoverMissing,
    this.validateTunnel = validateTunnelRecipe,
  }) : _readRef = ref,
       _core = core,
       _admit = admit,
       _admitsTun = admitsTun,
       _buildProfile = buildProfile,
       _recoverMissing = recoverMissing;

  final Ref Function() _readRef;
  final CoreController Function() _core;
  final Future<SetupAdmission> Function(CoreRestart? restart) _admit;
  final bool Function(DesktopCoreSession? session) _admitsTun;
  final BuildProfileFn _buildProfile;
  final Future<void> Function(Recipe) validateTunnel;
  final Profile? Function() _recoverMissing;

  var lastPushDuration = Duration.zero;
  DesktopCoreSession? _pushedTo;

  Ref get _ref => _readRef();

  /// What [session] is to run; a write of it goes to that session only.
  PatchClashConfig effectivePatchConfig(
    PatchClashConfig config,
    DesktopCoreSession? session,
  ) => effectiveConfigOf(
    config,
    trafficStatistics: _ref.read(appSettingProvider).trafficStatistics,
    tunAllowed: _admitsTun(session),
    developerBuild: _ref.read(isDeveloperBuildProvider),
  );

  ConfigInputs _effectiveInputs(DesktopCoreSession? session) {
    final inputs = _ref.read(configInputsProvider);
    return inputs.copyWith(
      patchConfig: effectivePatchConfig(inputs.patchConfig, session),
    );
  }

  Future<bool> inputsApplied() async {
    final applied = switch (globalState.appliedConfig) {
      AppliedRunning(:final built) => built.inputs,
      _ => null,
    };
    if (applied == null || _pushedTo != _core().session) {
      return false;
    }
    final profileId = _ref.read(currentProfileIdProvider);
    final SetupState setupState;
    try {
      setupState = await _ref.read(setupStateProvider(profileId).future);
    } catch (_) {
      return false;
    }
    return applied ==
        (
          setupState,
          _effectiveInputs(_core().session),
          _ref.read(coreOptionsProvider),
        );
  }

  void _reportIgnoredInbounds(int? profileId, int? count) {
    _ref
        .read(ignoredInboundsProvider.notifier)
        .value = profileId == null || count == null || count == 0
        ? null
        : (profileId: profileId, count: count);
  }

  Future<void> loadConfigWarnings() async {
    try {
      final warnings = await _core().getConfigWarnings();
      _ref.read(configWarningsStateProvider.notifier).report(warnings);
    } catch (error) {
      commonPrint.log(
        'config warnings unavailable: ${compactError(error)}',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  /// An unchanged config applies nothing, so what an apply carries beside it
  /// goes as a patch.
  Future<void> _patchHostSettings(
    PatchClashConfig config,
    DesktopCoreSession? session,
  ) async {
    try {
      await _core().updateConfig(
        ConfigPatch(
          host: hostSettingsOf(
            config,
            credential: _ref.read(hostCredentialProvider),
            developerBuild: _ref.read(isDeveloperBuildProvider),
          ),
          options: coreOptionsArgOf(_ref.read(coreOptionsProvider)),
        ),
        generation: session?.connectionGeneration,
      );
    } catch (error) {
      commonPrint.log(
        'host settings: ${compactError(error)}',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  Future<Profile?> _refreshCurrentProfile() async {
    Profile? current() =>
        _ref.read(currentProfileProvider) ?? _recoverMissing();
    final profile = current();
    if (profile == null) return null;
    // A refresh failure is surfaced by safeRun; setup keeps the old profile.
    await globalState.safeRun(
      () => _ref.read(profilesActionProvider.notifier).restoreFile(profile),
    );
    // The profile may have been deleted or edited while its file downloaded.
    return current();
  }

  Future<void> _ensureDirs(int? profileId) async {
    if (profileId != null) {
      // A Core that ran elevated may have left these root-owned; it
      // reclaims them once it runs elevated again, so the config goes on.
      try {
        await appPath.ensureProviderDirs(profileId);
      } on FileSystemException catch (error) {
        commonPrint.log(
          'provider directories unavailable: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    }
  }

  /// Returns what the Core took, with a preload that failed beside it.
  Future<({ConfigApplyResult result, (Object, StackTrace)? preloadFailure})>
  _pushToCore({
    required int? profileId,
    required _Build build,
    required _PushPlan plan,
    required DesktopCoreSession? session,
    required void Function() keep,
    required bool protected,
    required Future<void> Function()? preloadInvoke,
    required FutureOr Function() onUpdated,
  }) async {
    final source = switch (build) {
      _Built(:final profile) => ComposeProfile(profile.recipe),
      _Unbuilt(:final failure) => FallbackProfile(failure),
    };
    final sync = _ref.read(coreStateSyncProvider);
    var outcome = ApplyOutcome.failed;
    sync.applyStarted();
    try {
      final pushed = await _core().setupConfig(
        profile: source,
        selection: _ref.read(selectedMapProvider),
        options: plan.options,
        host: plan.host,
        tailscaleInbound: plan.inbound,
        generation: session?.connectionGeneration,
        preloadInvoke: protected ? null : preloadInvoke,
      );
      if (protected && build is _Built) {
        checkTunnelResult(pushed.result, build.profile.digest);
        if (preloadInvoke != null) {
          try {
            await preloadInvoke();
          } catch (e, s) {
            outcome = ApplyOutcome.applied;
            return (result: pushed.result, preloadFailure: (e, s));
          }
        }
      }
      outcome = build is _Unbuilt
          ? ApplyOutcome.rejected
          : ApplyOutcome.applied;
      return pushed;
    } on CoreMethodException catch (error) {
      if (error.kind != 'rejected') {
        rethrow;
      }
      if (error.details case {'fellBack': true}) {
        outcome = ApplyOutcome.rejected;
      } else {
        keep();
        throw MessageException(error.rejection);
      }
      _reportIgnoredInbounds(profileId, null);
      await loadConfigWarnings();
      _ref.invalidate(activeRulesProvider);
      recordConfig(const AppliedFallback());
      await globalState.safeRun(onUpdated);
      throw MessageException(error.rejection);
    } finally {
      sync.applyEnded(profileId, outcome: outcome);
    }
  }

  /// The group the tailnet dials through; the Core refuses a profile that
  /// lacks it.
  String? _tailnetDialerOf(
    SetupState state,
    ConfigInputs inputs,
    ComposeReport? report,
  ) {
    if (!inputs.tailscale.enable || report == null) {
      return null;
    }
    return state.overrides.tailscaleDialerProxy;
  }

  void recordConfig(AppliedConfig value) {
    globalState.appliedConfig = value;
    _ref.invalidate(tailnetAppliedProvider);
  }

  /// Nothing is known until the push ends. The returned callback puts the record
  /// back for a Core that refused the config and kept running its own.
  void Function() _markUnknown(DesktopCoreSession? session) {
    final config = globalState.appliedConfig;
    final sameCore = session == _pushedTo;
    _pushedTo = session;
    recordConfig(const AppliedUnknown());
    return () {
      if (sameCore) recordConfig(config);
    };
  }

  Future<void> _recordApplied(
    AppliedConfig applied, {
    required FutureOr Function() onUpdated,
  }) async {
    await loadConfigWarnings();
    recordConfig(applied);
    _ref.invalidate(activeRulesProvider);
    await onUpdated();
  }

  Future<_Build> _build(Profile? profile, ConfigInputs inputs) async {
    _Unbuilt? failed;
    final built = await globalState.safeRun<_Build>(() async {
      try {
        final state = await _ref.read(setupStateProvider(profile?.id).future);
        final built = await _buildProfile(setupState: state, inputs: inputs);
        return _Built(state, built);
      } catch (error) {
        failed = _Unbuilt('build profile: ${compactError(error)}');
        rethrow;
      }
    }, title: 'build profile');
    return built ?? failed!;
  }

  AppliedConfig _appliedOf(
    _Build build, {
    required ConfigInputs inputs,
    required CoreOptions options,
    required TailscaleInbound tailscaleInbound,
    required HostSettings host,
  }) => switch (build) {
    _Built(:final state, profile: final built) => AppliedRunning(
      (
        digest: built.digest,
        recipe: built.recipe,
        tailscaleInbound: tailscaleInbound,
        host: host.toJson(),
        options: options,
      ),
      (counts: built.counts, inputs: (state, inputs, options)),
      switch (globalState.appliedConfig) {
        AppliedRunning(:final via) => via,
        _ => null,
      },
    ),
    _Unbuilt() => const AppliedFallback(),
  };

  AppliedConfig _pushedOf(
    AppliedConfig applied,
    _Build build,
    ConfigInputs inputs,
    ConfigApplyResult result,
  ) => switch ((applied, build)) {
    (AppliedRunning(:final built, :final key), _Built(:final state)) =>
      AppliedRunning(
        (
          digest: result.digest,
          recipe: key.recipe,
          tailscaleInbound: key.tailscaleInbound,
          host: key.host,
          options: key.options,
        ),
        built,
        _tailnetDialerOf(state, inputs, result.compose),
      ),
    _ => applied,
  };

  // Stopping listeners leaves Concord health checks running. Retire the
  // live peer from the accepted snapshot without reloading the subscription.
  Future<void> parkTunnel() async {
    final applied = globalState.appliedConfig;
    if (applied is! AppliedRunning ||
        _listening ||
        _core().session != _pushedTo) {
      return;
    }
    final (state, inputs, _) = applied.built.inputs;
    if (networkTunnelExtension(inputs.networkTunnel, state.profileId) == null) {
      return;
    }
    final recipe = blockedTunnelRecipe(applied.key.recipe);
    if (recipe == null) return;
    final session = _pushedTo;
    final preview = await _core().previewProfile(recipe);
    if (_listening || session != _core().session) return;
    if (preview.digest == null) {
      throw const FormatException('Invalid WireGuard profile');
    }
    final build = _Built(state, (
      recipe: recipe,
      digest: preview.digest,
      counts: applied.built.counts,
      ignoredInbounds: null,
    ));
    final host = hostSettingsOf(
      _ref.read(patchClashConfigProvider),
      credential: _ref.read(hostCredentialProvider),
      developerBuild: _ref.read(isDeveloperBuildProvider),
    );
    final options = _ref.read(coreOptionsProvider);
    final inbound = applied.key.tailscaleInbound;
    final blocked = _appliedOf(
      build,
      inputs: inputs,
      options: options,
      tailscaleInbound: inbound,
      host: host,
    );
    final pushed = await _pushToCore(
      profileId: state.profileId,
      session: session,
      build: build,
      plan: (
        applied: blocked,
        options: options,
        inbound: inbound,
        host: host,
        skip: false,
      ),
      keep: _markUnknown(session),
      protected: true,
      preloadInvoke: null,
      onUpdated: () {},
    );
    recordConfig(_pushedOf(blocked, build, inputs, pushed.result));
    await loadConfigWarnings();
  }

  bool get _listening =>
      _ref.read(runTimeProvider) != null && !_ref.read(suspendProvider);

  Future<_PushPlan?> _preparePush({
    required bool Function() current,
    required _Build build,
    required ConfigInputs inputs,
    required bool force,
    required bool protected,
    required int? profileId,
    required DesktopCoreSession? session,
  }) async {
    final tunnel = _ref.read(networkTunnelProvider.notifier);
    final previous = tunnel.running;
    final desired = activeNetworkTunnel(inputs.networkTunnel, profileId);
    final options = _ref.read(coreOptionsProvider);
    final tailscaleInbound = switch (build) {
      _Built() => inputs.tailscale.openInbound(
        developerBuild: _ref.read(isDeveloperBuildProvider),
      ),
      _Unbuilt() => const TailscaleInbound(),
    };
    final host = hostSettingsOf(
      _ref.read(patchClashConfigProvider),
      credential: _ref.read(hostCredentialProvider),
      developerBuild: _ref.read(isDeveloperBuildProvider),
    );
    final onceApplied = _appliedOf(
      build,
      inputs: inputs,
      options: options,
      tailscaleInbound: tailscaleInbound,
      host: host,
    );
    final skip =
        onceApplied is AppliedRunning &&
        !force &&
        session == _pushedTo &&
        canSkipApply(globalState.appliedConfig, onceApplied.key);
    if (protected && !skip && build is _Built) {
      await validateTunnel(build.profile.recipe);
    }
    if (!skip) await _ensureDirs(profileId);
    if (!current()) return null;
    if (desired != null && _listening) {
      await tunnel.use(desired);
    }

    if (skip && desired == null && previous != null) {
      await tunnel.restore(previous, null);
    }
    return (
      applied: onceApplied,
      options: options,
      inbound: tailscaleInbound,
      host: host,
      skip: skip,
    );
  }

  Future<SetupResult> apply({
    bool force = false,
    bool silence = false,
    Future<void> Function()? preloadInvoke,
    required FutureOr Function() onUpdated,
    required FutureOr Function() onUnchanged,
    CoreRestart? restart,
  }) async {
    // A switch or pause while composing supersedes the recipe, not the
    // start request waiting for it. Rebuild only when its route changed.
    while (true) {
      final result = await _applyOnce(
        force: force,
        silence: silence,
        preloadInvoke: preloadInvoke,
        onUpdated: onUpdated,
        onUnchanged: onUnchanged,
        restart: restart,
      );
      if (result != null) return result;
    }
  }

  Future<SetupResult?> _applyOnce({
    required bool force,
    required bool silence,
    required Future<void> Function()? preloadInvoke,
    required FutureOr Function() onUpdated,
    required FutureOr Function() onUnchanged,
    required CoreRestart? restart,
  }) async {
    final profile = await _refreshCurrentProfile();
    commonPrint.log('setup ===> ${profile?.realLabel}');
    final DesktopCoreSession? session;
    switch (await _admit(restart)) {
      case Refused(:final result):
        return result;
      case Admitted(session: final admitted):
        session = admitted;
    }
    final inputs = _effectiveInputs(session);
    final id = profile?.id;
    final desired = activeNetworkTunnel(inputs.networkTunnel, id);
    final protected = networkTunnelExtension(inputs.networkTunnel, id) != null;
    final listening = _listening;
    final tunnel = _ref.read(networkTunnelProvider.notifier);
    bool current() {
      final selected = _ref.read(configInputsProvider).networkTunnel;
      final nextId = _ref.read(currentProfileIdProvider);
      if (!protected &&
          desired == null &&
          tunnel.running == null &&
          networkTunnelExtension(selected, nextId) == null &&
          activeNetworkTunnel(selected, nextId) == null) {
        return true;
      }
      return id == nextId &&
          selected == inputs.networkTunnel &&
          session == _core().session &&
          listening == _listening;
    }

    if (!current()) return SetupResult.failed;
    var changedBeforeStart = false;
    Future<void> handoff() async {
      if (current()) {
        await preloadInvoke!();
      } else {
        changedBeforeStart = true;
      }
    }

    final result = await _applyAdmitted(
      profile: profile,
      session: session,
      inputs: inputs,
      force: force,
      silence: silence,
      protected: protected,
      buildInputs: protected && !listening
          ? inputs.copyWith(
              networkTunnel: inputs.networkTunnel!.copyWith(enabled: false),
            )
          : inputs,
      current: current,
      preloadInvoke: preloadInvoke == null ? null : handoff,
      onUpdated: onUpdated,
      onUnchanged: onUnchanged,
    );
    return changedBeforeStart && result is SetupApplied ? null : result;
  }

  Future<void> _refreshUnchanged(
    ConfigInputs inputs,
    DesktopCoreSession? session,
    FutureOr Function() onUnchanged,
  ) async {
    await loadConfigWarnings();
    await _patchHostSettings(inputs.patchConfig, session);
    await onUnchanged();
  }

  Future<SetupResult?> _applyAdmitted({
    required Profile? profile,
    required DesktopCoreSession? session,
    required ConfigInputs inputs,
    required bool force,
    required bool silence,
    required bool protected,
    required ConfigInputs buildInputs,
    required bool Function() current,
    required Future<void> Function()? preloadInvoke,
    required FutureOr Function() onUpdated,
    required FutureOr Function() onUnchanged,
  }) async {
    final pushWatch = Stopwatch()..start();
    final tunnel = _ref.read(networkTunnelProvider.notifier);
    final desired = activeNetworkTunnel(inputs.networkTunnel, profile?.id);
    var superseded = false;
    // Recaptured so _start's catch can roll back after safeRun swallows it.
    (Object, StackTrace)? handoffFailure;
    // Rethrown once the progress ends, so it reaches the caller and not safeRun's banner.
    (Object, StackTrace)? prepareFailure;
    var setupFailed = false;
    var profileFailed = false;
    AppliedConfig? unchanged;
    await globalState.loadingRun(
      () async {
        final build = await _build(profile, buildInputs);
        if (!current()) {
          superseded = true;
          return;
        }
        profileFailed = build is _Unbuilt;
        if (profileFailed && protected) return;
        final previous = tunnel.running;
        final _PushPlan? plan;
        try {
          plan = await _preparePush(
            current: current,
            build: build,
            inputs: inputs,
            force: force,
            protected: protected,
            profileId: profile?.id,
            session: session,
          );
          if (plan == null || !current()) {
            if (desired != null && (desired != previous || !_listening)) {
              await tunnel.restore(desired, _listening ? previous : null);
            }
            superseded = true;
            return;
          }
          if (plan.skip) {
            unchanged = plan.applied;
            return;
          }
        } catch (e, s) {
          prepareFailure = (e, s);
          return;
        }
        final ({ConfigApplyResult result, (Object, StackTrace)? preloadFailure})
        pushed;
        try {
          pushed = await _pushToCore(
            profileId: profile?.id,
            build: build,
            plan: plan,
            session: session,
            keep: _markUnknown(session),
            protected: protected,
            preloadInvoke: preloadInvoke,
            onUpdated: onUpdated,
          );
        } catch (e, s) {
          if (globalState.appliedConfig is AppliedFallback) {
            await globalState.safeRun(() => tunnel.use(null));
          } else if (desired != null && previous != desired) {
            await globalState.safeRun(() => tunnel.restore(desired, previous));
          }
          setupFailed = true;
          if (preloadInvoke != null) handoffFailure = (e, s);
          rethrow;
        }
        // Kept first: what runs after the apply may fail and end the closure.
        handoffFailure = pushed.preloadFailure;
        if (desired == null && previous != null) {
          await tunnel.restore(previous, null);
        }
        final ignored = build is _Built ? build.profile.ignoredInbounds : null;
        _reportIgnoredInbounds(
          profile?.id,
          ignored ?? pushed.result.compose?.inbounds,
        );
        await _recordApplied(
          _pushedOf(plan.applied, build, inputs, pushed.result),
          onUpdated: onUpdated,
        );
      },
      silence: true,
      tag: !silence ? LoadingTag.proxies : null,
    );
    if (superseded) return null;
    if (prepareFailure != null) {
      Error.throwWithStackTrace(prepareFailure!.$1, prepareFailure!.$2);
    }
    if (unchanged != null) {
      recordConfig(unchanged!);
      await _refreshUnchanged(inputs, session, onUnchanged);
      return SetupResult.applied;
    }
    lastPushDuration = pushWatch.elapsed;
    if (handoffFailure != null) {
      Error.throwWithStackTrace(handoffFailure!.$1, handoffFailure!.$2);
    }
    return setupFailed || profileFailed
        ? SetupResult.failed
        : SetupResult.applied;
  }
}
