import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:prism_ui/banner.dart';
import 'package:rust_api/rust_api.dart' as rust_api;

typedef ProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

class System {
  static System? _instance;
  bool _isTV = false;

  @visibleForTesting
  ProcessRunner runProcess = Process.run;

  System._internal();

  factory System() {
    _instance ??= System._internal();
    return _instance!;
  }

  bool get isDesktop => isWindows || isMacOS || isLinux;

  bool get isWindows => Platform.isWindows;

  bool get isMacOS => Platform.isMacOS;

  bool get isAndroid => Platform.isAndroid;

  bool get isLinux => Platform.isLinux;

  bool get isTV => _isTV;

  /// The OS major version: the API level on Android, the macOS major
  /// version, 10 on Windows 10 and 11 alike, and 0 elsewhere.
  Future<int> init() async {
    if (isAndroid) {
      final info = await app!.getDeviceInfo();
      _isTV = info.isTelevision;
      return info.sdkInt;
    }
    return rust_api.osMajorVersion();
  }

  Future<AppExitInfo?> lastExitInfo() async {
    if (!isAndroid) return null;
    return app?.getLastExitInfo();
  }

  /// [corePath] is handed to `Process.run` as an argv entry, so it must stay
  /// verbatim. Shell-quoting or escaping it here reaches `stat` as part of the
  /// file name and turns every path containing a space into a miss.
  @visibleForTesting
  static List<String> statArguments(String corePath, {required bool isMacOS}) {
    return isMacOS
        ? ['-f', '%Su:%Sg %Sp', corePath]
        : ['-c', '%U:%G %A', corePath];
  }

  /// Execute for others fails it, so an older `+sx` Core is re-authorized.
  @visibleForTesting
  static bool isPrivilegedStatOutput(
    String output, {
    required String ownerPrefix,
  }) {
    final trimmed = output.trim();
    if (!trimmed.startsWith(ownerPrefix)) {
      return false;
    }
    final mode = trimmed.split(RegExp(r'\s+')).last;
    return mode.length >= 10 &&
        mode[3] == 's' &&
        mode[9] != 'x' &&
        mode[9] != 't';
  }

  @visibleForTesting
  static String macOSElevationShell(String corePath) {
    final path = _shellEscape(corePath);
    return 'chown root:admin $path && chmod 4750 $path';
  }

  @visibleForTesting
  static String linuxElevationShell(String corePath) {
    final path = _shellEscape(corePath);
    return 'group=\$(id -g "\${PKEXEC_UID:-\$SUDO_UID}") && '
        'chown "root:\$group" $path && '
        'chmod 4750 $path';
  }

  Future<bool> _isInAdminGroup() async {
    try {
      final result = await runProcess('id', ['-Gn']);
      return result.exitCode == 0 &&
          result.stdout
              .toString()
              .trim()
              .split(RegExp(r'\s+'))
              .contains('admin');
    } on ProcessException {
      return false;
    }
  }

  /// A read-only nosuid mount at a path that changes every run: no elevation sticks.
  bool get isAppImage =>
      isLinux && Platform.environment.containsKey('APPIMAGE');

  late final bool _hasSystemd = Directory('/run/systemd/system').existsSync();

  bool get hasHelperService =>
      isWindows || (isLinux && !isAppImage && _hasSystemd);

  Future<bool> checkIsAdmin() async {
    if (hasHelperService) {
      return await helperClient.readiness() == HelperReadiness.ready;
    }
    if (system.isMacOS) {
      final result = await runProcess(
        'stat',
        statArguments(appPath.corePath, isMacOS: true),
      );
      return isPrivilegedStatOutput(
        result.stdout.toString(),
        ownerPrefix: 'root:admin',
      );
    }
    if (system.isLinux) {
      final result = await runProcess(
        'stat',
        statArguments(appPath.corePath, isMacOS: false),
      );
      return isPrivilegedStatOutput(
        result.stdout.toString(),
        ownerPrefix: 'root:',
      );
    }
    return true;
  }

  static const _inheritedAclPermissions =
      'list,search,add_file,add_subdirectory,delete,delete_child,'
      'file_inherit,directory_inherit';

  @visibleForTesting
  static List<String> aclArguments(String homeDirPath, String userName) {
    return [
      '-R',
      '+a',
      'user:$userName allow $_inheritedAclPermissions',
      homeDirPath,
    ];
  }

  Future<void> grantHomeDirAccess(String homeDirPath) async {
    if (!isMacOS) {
      return;
    }
    final userName = Platform.environment['USER'];
    if (userName == null || userName.isEmpty) {
      return;
    }
    try {
      final result = await runProcess(
        'chmod',
        aclArguments(homeDirPath, userName),
      );
      if (result.exitCode != 0) {
        commonPrint.log(
          'chmod +a exited with ${result.exitCode}: ${result.stderr.toString().trim()}',
          logLevel: LogLevel.warning,
        );
      }
    } catch (error) {
      commonPrint.log(
        'chmod +a failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  static String _shellEscape(String value) {
    return "'${value.replaceAll("'", "'\\''")}'";
  }

  Future<AuthorizeCode> authorizeCore() async {
    if (system.isAndroid) {
      return AuthorizeCode.error;
    }
    if (system.isWindows) {
      return await windows?.registerService() ?? AuthorizeCode.error;
    }
    if (hasHelperService) {
      return await linux?.registerService() ?? AuthorizeCode.error;
    }
    if (isAppImage) {
      commonPrint.log(
        'TUN cannot be authorized inside an AppImage: '
        'the bundled Core is on a read-only nosuid mount',
        logLevel: LogLevel.error,
      );
      return AuthorizeCode.error;
    }
    final isAdmin = await checkIsAdmin();
    if (isAdmin) {
      return AuthorizeCode.none;
    }

    if (system.isMacOS) {
      if (!await _isInAdminGroup()) {
        commonPrint.log(
          'TUN needs an administrator account: only the admin group may run '
          'the elevated Core',
          logLevel: LogLevel.error,
        );
        return AuthorizeCode.error;
      }
      final shell = macOSElevationShell(appPath.corePath);
      final arguments = [
        '-e',
        'do shell script "$shell" with administrator privileges',
      ];
      final result = await runProcess('osascript', arguments);
      if (result.exitCode != 0) {
        return AuthorizeCode.error;
      }
      return AuthorizeCode.success;
    } else if (system.isLinux) {
      final elevated = await linuxElevation.elevate([
        '/bin/sh',
        '-c',
        linuxElevationShell(appPath.corePath),
      ]);
      return elevated ? AuthorizeCode.success : AuthorizeCode.error;
    }
    return AuthorizeCode.error;
  }

  Future<void> back() async {
    await app?.moveTaskToBack();
  }

  Future<void> exit() async {
    if (system.isAndroid) {
      await SystemNavigator.pop();
    }
  }
}

final system = System();

final class _ShellExecuteInfo extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int fMask;
  @IntPtr()
  external int hwnd;
  external Pointer<Utf16> lpVerb;
  external Pointer<Utf16> lpFile;
  external Pointer<Utf16> lpParameters;
  external Pointer<Utf16> lpDirectory;
  @Int32()
  external int nShow;
  @IntPtr()
  external int hInstApp;
  external Pointer<Void> lpIDList;
  external Pointer<Utf16> lpClass;
  @IntPtr()
  external int hkeyClass;
  @Uint32()
  external int dwHotKey;
  @IntPtr()
  external int hIcon;
  @IntPtr()
  external int hProcess;
}

class Windows {
  static Windows? _instance;
  static const _swHide = 0;
  static const _swShowNormal = 1;
  late final _shell32 = DynamicLibrary.open('shell32.dll');
  final Future<AuthorizeCode> Function()? _registerHelper;
  Future<AuthorizeCode>? _registration;

  Windows._internal() : _registerHelper = null;

  @visibleForTesting
  Windows.forTesting(this._registerHelper);

  factory Windows() {
    _instance ??= Windows._internal();
    return _instance!;
  }

  bool runas(String command, String arguments, {bool showWindow = true}) {
    final commandPtr = command.toNativeUtf16();
    final argumentsPtr = arguments.toNativeUtf16();
    final operationPtr = 'runas'.toNativeUtf16();

    final shellExecute = _shell32
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16> hwnd,
            Pointer<Utf16> lpOperation,
            Pointer<Utf16> lpFile,
            Pointer<Utf16> lpParameters,
            Pointer<Utf16> lpDirectory,
            Int32 nShowCmd,
          ),
          int Function(
            Pointer<Utf16> hwnd,
            Pointer<Utf16> lpOperation,
            Pointer<Utf16> lpFile,
            Pointer<Utf16> lpParameters,
            Pointer<Utf16> lpDirectory,
            int nShowCmd,
          )
        >('ShellExecuteW');

    final result = shellExecute(
      nullptr,
      operationPtr,
      commandPtr,
      argumentsPtr,
      nullptr,
      showWindow ? _swShowNormal : _swHide,
    );

    calloc.free(commandPtr);
    calloc.free(argumentsPtr);
    calloc.free(operationPtr);

    commonPrint.log(
      'windows runas: $command $arguments resultCode:$result',
      logLevel: LogLevel.warning,
    );

    if (result <= 32) {
      return false;
    }
    return true;
  }

  /// The installer may be another administrator, so this process names the owner.
  @visibleForTesting
  static String installArguments(int ownerPid) =>
      'install --owner-pid $ownerPid';

  static (int, int?) _launchElevated(String path, String arguments) {
    const keepProcessHandle = 0x00000040;
    const waitForShellLaunch = 0x00000100;
    const coinitApartmentThreaded = 0x2;
    const coinitDisableOle1Dde = 0x4;
    final ole32 = DynamicLibrary.open('ole32.dll');
    final coInitializeEx = ole32
        .lookupFunction<
          Int32 Function(Pointer<Void>, Uint32),
          int Function(Pointer<Void>, int)
        >('CoInitializeEx');
    final coUninitialize = ole32
        .lookupFunction<Void Function(), void Function()>('CoUninitialize');
    final shellExecute = DynamicLibrary.open('shell32.dll')
        .lookupFunction<
          Int32 Function(Pointer<_ShellExecuteInfo>),
          int Function(Pointer<_ShellExecuteInfo>)
        >('ShellExecuteExW');
    final getLastError = DynamicLibrary.open(
      'kernel32.dll',
    ).lookupFunction<Uint32 Function(), int Function()>('GetLastError');
    final comResult = coInitializeEx(
      nullptr,
      coinitApartmentThreaded | coinitDisableOle1Dde,
    );
    final uninitializeCom = comResult == 0 || comResult == 1;
    final info = calloc<_ShellExecuteInfo>();
    final command = path.toNativeUtf16();
    final parameters = arguments.toNativeUtf16();
    final operation = 'runas'.toNativeUtf16();
    try {
      info.ref
        ..cbSize = sizeOf<_ShellExecuteInfo>()
        ..fMask = keepProcessHandle | waitForShellLaunch
        ..lpVerb = operation
        ..lpFile = command
        ..lpParameters = parameters
        ..nShow = _swHide;
      if (shellExecute(info) == 0) return (0, getLastError());
      return (info.ref.hProcess, null);
    } finally {
      calloc.free(info);
      calloc.free(command);
      calloc.free(parameters);
      calloc.free(operation);
      if (uninitializeCom) coUninitialize();
    }
  }

  Future<bool> _installElevated() async {
    final path = appPath.helperPath;
    final arguments = installArguments(pid);
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final waitForSingleObject = kernel32
        .lookupFunction<
          Uint32 Function(IntPtr, Uint32),
          int Function(int, int)
        >('WaitForSingleObject');
    final getExitCodeProcess = kernel32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)
        >('GetExitCodeProcess');
    final closeHandle = kernel32
        .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'CloseHandle',
        );
    final (process, error) = await Isolate.run(
      () => _launchElevated(path, arguments),
    );
    if (error != null) {
      commonPrint.log(
        error == 1223
            ? 'elevated helper installation was cancelled by the user (1223)'
            : 'failed to start elevated helper installation: Windows error $error',
        logLevel: LogLevel.error,
      );
      return false;
    }
    if (process == 0) {
      commonPrint.log(
        'elevated helper installation returned no process handle',
        logLevel: LogLevel.error,
      );
      return false;
    }
    try {
      return await waitForElevatedInstaller(
        wait: () => waitForSingleObject(process, 0),
        exitCode: () {
          final code = calloc<Uint32>();
          try {
            return getExitCodeProcess(process, code) == 0 ? null : code.value;
          } finally {
            calloc.free(code);
          }
        },
      );
    } finally {
      closeHandle(process);
    }
  }

  Future<AuthorizeCode> registerService() {
    return _registration ??= _registerService();
  }

  Future<AuthorizeCode> _registerService() async {
    try {
      return await (_registerHelper?.call() ??
          registerHelperService(_installElevated));
    } finally {
      _registration = null;
    }
  }
}

@visibleForTesting
Future<bool> waitForElevatedInstaller({
  required int Function() wait,
  required int? Function() exitCode,
  Duration slowThreshold = const Duration(seconds: 15),
  Duration interval = const Duration(milliseconds: 100),
  void Function()? onStillRunning,
}) async {
  const waitTimeout = 0x102;
  final notice = Timer(slowThreshold, () {
    if (wait() != waitTimeout) return;
    if (onStillRunning != null) {
      onStillRunning();
    } else {
      dialogs.showBanner(
        currentAppLocalizations.localeName.startsWith('zh')
            ? '正在安装辅助服务，请稍候…'
            : 'Installing the helper service. Please wait…',
      );
    }
  });
  try {
    var result = wait();
    while (result == waitTimeout) {
      await Future<void>.delayed(interval);
      result = wait();
    }
    final code = exitCode();
    if (result == 0 && code == 0) return true;
    commonPrint.log(
      result != 0
          ? 'failed to wait for elevated helper installation: $result'
          : code == null
          ? 'failed to read elevated helper installation exit code'
          : 'elevated helper installation exited with code $code',
      logLevel: LogLevel.error,
    );
    return false;
  } finally {
    notice.cancel();
  }
}

typedef ElevatedHelperInstaller = Future<bool> Function();

@visibleForTesting
Future<AuthorizeCode> registerHelperService(
  ElevatedHelperInstaller install, {
  Future<HelperReadiness> Function()? readiness,
  Future<bool> Function()? waitForReady,
}) async {
  final status = await (readiness ?? helperClient.readiness)();
  switch (status) {
    case HelperReadiness.ready:
      commonPrint.log('helper service is ready');
      return AuthorizeCode.none;
    case HelperReadiness.manifestMissing:
      commonPrint.log(
        'Core manifest is missing or invalid; Helper service unavailable, '
        'falling back to direct Core',
        logLevel: LogLevel.warning,
      );
      dialogs.showBanner(
        currentAppLocalizations.helperCorruptTip,
        level: BannerLevel.error,
      );
      return AuthorizeCode.error;
    case HelperReadiness.notReady:
      break;
  }

  commonPrint.log(
    'helper service is unavailable, requesting elevated installation',
    logLevel: LogLevel.warning,
  );
  if (!await install()) {
    commonPrint.log(
      'elevated helper installation failed or was cancelled',
      logLevel: LogLevel.error,
    );
    return AuthorizeCode.error;
  }

  final isRunning = await (waitForReady ?? _waitForHelperService)();
  commonPrint.log(
    isRunning
        ? 'helper service installation completed'
        : 'helper service did not become ready after installation',
    logLevel: isRunning ? LogLevel.info : LogLevel.error,
  );
  return isRunning ? AuthorizeCode.success : AuthorizeCode.error;
}

Future<bool> _waitForHelperService({
  Duration timeout = const Duration(seconds: 6),
}) async {
  const interval = Duration(seconds: 1);
  final stopwatch = Stopwatch()..start();
  while (true) {
    final remaining = timeout - stopwatch.elapsed;
    if (remaining <= Duration.zero) return false;
    final isRunning =
        await helperClient.readiness(timeout: remaining, logFailure: false) ==
        HelperReadiness.ready;
    if (isRunning) return true;
    final delay = timeout - stopwatch.elapsed;
    if (delay <= Duration.zero) return false;
    await Future.delayed(delay < interval ? delay : interval);
  }
}

final windows = system.isWindows ? Windows() : null;

class Linux {
  static Linux? _instance;

  Linux._internal();

  factory Linux() {
    _instance ??= Linux._internal();
    return _instance!;
  }

  /// An autostarted session can beat systemd to starting the installed Helper.
  Future<AuthorizeCode> registerService() async {
    if (await _isHelperStillStarting()) {
      commonPrint.log(
        'waiting for the helper service to start with the system',
      );
      if (await _waitForHelperService(timeout: const Duration(seconds: 30))) {
        commonPrint.log('helper service started with the system');
        return AuthorizeCode.success;
      }
    }
    return registerHelperService(installService);
  }

  Future<bool> _isHelperStillStarting() async {
    if (!File(helperUnitPath).existsSync() ||
        FileSystemEntity.typeSync(helperSocketPath) !=
            FileSystemEntityType.notFound) {
      return false;
    }
    try {
      final result = await Process.run('systemctl', ['is-system-running']);
      final state = result.stdout.toString().trim();
      return state == 'starting' || state == 'initializing';
    } catch (_) {
      return false;
    }
  }

  /// pkexec and sudo both name the requesting user to the installer, which is
  /// where the unit takes the account it grants the Helper socket to.
  @visibleForTesting
  Future<bool> installService() {
    return linuxElevation.elevate([appPath.helperPath, 'install']);
  }
}

final linux = system.isLinux && system.hasHelperService ? Linux() : null;

class MacOS implements SystemDnsPort {
  static MacOS? _instance;

  @visibleForTesting
  ProcessRunner runProcess = Process.run;

  MacOS._internal();

  factory MacOS() {
    _instance ??= MacOS._internal();
    return _instance!;
  }

  @override
  Future<bool> writeDnsServers(String service, List<String> servers) async {
    final result = await _run('networksetup', [
      '-setdnsservers',
      service,
      if (servers.isEmpty) 'Empty',
      if (servers.isNotEmpty) ...servers,
    ]);
    return result != null;
  }

  Future<ProcessResult?> _run(String executable, List<String> arguments) async {
    final label = '$executable ${arguments.first}';
    try {
      final result = await runProcess(executable, arguments);
      if (result.exitCode != 0) {
        commonPrint.log(
          '$label exited with ${result.exitCode}: ${result.stderr.toString().trim()}',
          logLevel: LogLevel.error,
        );
        return null;
      }
      return result;
    } catch (error) {
      commonPrint.log(
        '$label failed: ${compactError(error)}',
        logLevel: LogLevel.error,
      );
      return null;
    }
  }
}

final macOS = system.isMacOS ? MacOS() : null;
