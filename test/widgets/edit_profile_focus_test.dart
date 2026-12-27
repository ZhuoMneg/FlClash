import 'dart:async';
import 'dart:io';

import 'package:code_forge/code_forge.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/host_scaffold.dart';
import '../plugins/code_forge/support.dart';

final class _PickedYaml extends fp.PlatformFile {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Uint8List> readAsBytes() async =>
      Uint8List.fromList('mode: rule'.codeUnits);
}

class _TestPicker extends fp.FilePickerPlatform {
  @override
  Future<fp.PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    fp.FileType type = fp.FileType.any,
    List<String>? allowedExtensions,
    Function(fp.FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    fp.AndroidOptions androidOptions = const fp.AndroidOptions(),
    fp.DarwinOptions darwinOptions = const fp.DarwinOptions(),
    fp.WindowsOptions windowsOptions = const fp.WindowsOptions(),
    fp.LinuxOptions linuxOptions = const fp.LinuxOptions(),
    fp.WebOptions webOptions = const fp.WebOptions(),
  }) async => _PickedYaml();
}

class _DelayedValidation extends ProfilesAction {
  final validation = Completer<String?>();
  late final Future<Profile> published;
  int calls = 0;

  @override
  Future<String?> validateConfigWithData(List<int> data) {
    calls++;
    return validation.future;
  }

  @override
  Future<Profile> saveEditedProfile(
    Profile original,
    Profile edited,
    Uint8List bytes,
  ) => published = super.saveEditedProfile(original, edited, bytes);
}

class _RejectRename extends TestProfiles {
  _RejectRename(super.initial);

  @override
  Future<void> putAndWait(Profile profile) async {
    throw const MessageException('Rename refused');
  }
}

class _PendingUpdate extends ProfilesAction {
  final finish = Completer<bool>();
  final attempted = <Profile>[];

  @override
  Future<bool> updateProfile(
    Profile profile, {
    bool showLoading = false,
    ValueChanged<Profile>? onEditPending,
  }) async {
    attempted.add(profile);
    return finish.future;
  }
}

class _NoFileUpdate extends ProfilesAction {
  final attempted = <Profile>[];

  @override
  Future<bool> updateProfile(
    Profile profile, {
    bool showLoading = false,
    ValueChanged<Profile>? onEditPending,
  }) async {
    attempted.add(profile);
    if (attempted.length == 1) {
      await ref.read(profilesProvider.notifier).putAndWait(profile);
      onEditPending?.call(profile);
      throw const MessageException('Missing source');
    }
    return true;
  }
}

class _AcceptingCore extends Fake implements CoreHandlerInterface {
  @override
  Future<String?> validateConfig(String path) async => null;
}

/// The edit page disposes the profile by scheduling an auto-apply; keep that a
/// no-op so the setup machinery never runs in a widget test.
class _NoopSetupAction extends SetupAction {
  @override
  void autoApplyProfile() {}
}

class _FailedUpdate extends ProfilesAction {
  @override
  Future<bool> updateProfile(
    Profile profile, {
    bool showLoading = false,
    ValueChanged<Profile>? onEditPending,
  }) async {
    throw const MessageException('Rejected subscription');
  }
}

Profile _urlProfile() =>
    Profile.normal(label: 'test', url: 'https://example.com/sub');

/// Pumps [EditProfileView] inside a page route (as `showExtend` does), with an
/// outside focus node so escape behavior can be asserted.
Future<FocusNode> pumpEditProfile(
  WidgetTester tester, {
  Profile? profile,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      setupActionProvider.overrideWith(() => _NoopSetupAction()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  // Unmount the widget tree before the container is disposed so State.dispose
  // (which reads a provider) runs against a live container. Teardowns run LIFO,
  // so this must be registered after `container.dispose`.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
  });
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = const Size(900, 800);

  final outsideFocus = FocusNode();
  addTearDown(outsideFocus.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: HostApp(
        navigatorKey: globalState.navigatorKey,
        builder: (context, child) {
          return wrapAppScopes(context, child!);
        },
        home: HostScaffold(
          body: Column(
            children: [
              Focus(focusNode: outsideFocus, child: const SizedBox()),
              Expanded(
                child: Navigator(
                  pages: [
                    const RootPage(child: SizedBox.shrink()),
                    RootPage(
                      child: Builder(
                        builder: (context) => HostScaffold(
                          body: EditProfileView(
                            profile: profile ?? _urlProfile(),
                          ),
                        ),
                      ),
                    ),
                  ],
                  onDidRemovePage: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();

  outsideFocus.requestFocus();
  await tester.pump();
  return outsideFocus;
}

bool _isInAppBar() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<AppBar>() != null;
}

bool _isTextFieldFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<EditableText>() != null;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('edit_profile_focus_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('tabbing into the edit page reaches the form past its bar', (
    tester,
  ) async {
    final outsideFocus = await pumpEditProfile(tester);
    expect(FocusManager.instance.primaryFocus, outsideFocus);

    for (var i = 0; i < 4 && !_isTextFieldFocused(); i++) {
      if (i > 0) {
        expect(_isInAppBar(), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(_isTextFieldFocused(), isTrue);
    expect(find.byTooltip('Save'), findsOneWidget);
  });

  testWidgets(
    'the profile file row shows its size and update time without chips',
    (tester) async {
      await pumpEditProfile(tester);
      final row = find.widgetWithText(
        DecorationListItem,
        currentAppLocalizations.profile,
      );
      for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(LastUpdateTimeText)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(0.traffic.show)),
        findsOneWidget,
      );
      expect(find.byType(MetaChip), findsNothing);
    },
  );

  Future<void> openDraft(
    WidgetTester tester,
    _DelayedValidation action, {
    bool edit = true,
  }) async {
    await tester.runAsync(initEditorNative);
    final previous = fp.FilePickerPlatform.instance;
    fp.FilePickerPlatform.instance = _TestPicker();
    addTearDown(() => fp.FilePickerPlatform.instance = previous);
    final profile = Profile.normal(label: 'Draft');
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        profilesActionProvider.overrideWith(() => action),
        coreHandlerProvider.overrideWithValue(
          CoreController.scoped(_AcceptingCore()),
        ),
      ],
    );
    await settle(tester, 12);
    final row = find.widgetWithText(
      DecorationListItem,
      currentAppLocalizations.profile,
    );
    final menu = tester.widget<ContextMenuRegion>(
      find.ancestor(of: row, matching: find.byType(ContextMenuRegion)).first,
    );
    menu.menuItems!
        .singleWhere((entry) => entry.label == currentAppLocalizations.upload)
        .onPressed!();
    await settle(tester, 8);
    if (!edit) return;
    await tester.tap(row);
    await settle(tester, 22);
  }

  testWidgets('an uploaded draft cannot overwrite a later profile revision', (
    tester,
  ) async {
    await openDraft(tester, _DelayedValidation(), edit: false);
    final container = globalState.container;
    final profile = container.read(profilesProvider).single;
    final file = (await tester.runAsync(() => profile.file))!;
    file.writeAsStringSync('newer');
    final updated = profile.copyWith(lastUpdateDate: DateTime(2027));
    container.read(profilesProvider.notifier).put(updated);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester, 18);
    expect(file.readAsStringSync(), 'newer');
    expect(container.read(profilesProvider).single, updated);
    expect(find.byType(EditProfileView), findsOneWidget);
    expect(find.text(currentAppLocalizations.updateFailed), findsOneWidget);
  });

  testWidgets(
    'a file upload preserves explicit edits made over newer metadata',
    (tester) async {
      final action = _DelayedValidation();
      await openDraft(tester, action, edit: false);
      final container = globalState.container;
      final profile = container.read(profilesProvider).single;
      container
          .read(profilesProvider.notifier)
          .put(
            profile.copyWith(
              label: 'Other title',
              autoUpdateDuration: const Duration(hours: 12),
            ),
          );
      final label = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.controller?.text == profile.label,
      );
      await tester.enterText(label, 'My title');
      final save = tester
          .widget<Scaffold>(
            find
                .descendant(
                  of: find.byType(EditProfileView),
                  matching: find.byType(Scaffold),
                )
                .first,
          )
          .confirmationAction!;
      final result = await tester.runAsync(() {
        save.onPressed!();
        return action.published;
      });
      await settle(tester, 10);
      expect(result!.label, 'My title');
      expect(result.autoUpdateDuration, const Duration(hours: 12));
    },
  );

  testWidgets('dismissing the upload discard dialog keeps the pending draft', (
    tester,
  ) async {
    await openDraft(tester, _DelayedValidation(), edit: false);
    final route = Navigator.of(tester.element(find.byType(EditProfileView)));
    unawaited(route.maybePop());
    await settle(tester, 10);
    expect(find.text(currentAppLocalizations.confirm), findsOneWidget);
    globalState.navigatorKey.currentState!.pop();
    await settle(tester, 16);
    expect(find.byType(EditProfileView), findsOneWidget);
    unawaited(route.maybePop());
    await settle(tester, 10);
    expect(find.text(currentAppLocalizations.confirm), findsOneWidget);
  });

  testWidgets('editing an upload starts with the selected YAML', (
    tester,
  ) async {
    await openDraft(tester, _DelayedValidation());
    expect(
      tester.widget<CodeForge>(find.byType(CodeForge)).controller.text,
      'mode: rule',
    );
  });

  testWidgets('back waits for validation and keeps a failed draft', (
    tester,
  ) async {
    final action = _DelayedValidation();
    await openDraft(tester, action);
    final editor = find.byType(CodeForge);
    final code = tester.widget<CodeForge>(editor).controller;
    code.replaceRange(0, 0, '# edit\n');
    await settle(tester);
    final route = Navigator.of(tester.element(find.byType(EditorPage)));
    unawaited(route.maybePop());
    await settle(tester, 10);
    await tester.tap(find.text(currentAppLocalizations.confirm));
    await settle(tester, 12);
    expect(action.calls, 1);
    expect(tester.widget<CodeForge>(editor).readOnly, isTrue);
    action.validation.completeError(
      const MessageException('Cannot validate YAML'),
    );
    await settle(tester, 12);
    await tester.tap(find.text(currentAppLocalizations.confirm));
    await settle(tester, 12);
    expect(tester.widget<CodeForge>(editor).readOnly, isFalse);
    expect(code.text, startsWith('# edit'));
    unawaited(route.maybePop());
    await settle(tester, 12);
    globalState.navigatorKey.currentState!.pop();
    await settle(tester, 12);
    expect(editor, findsOneWidget);
    expect(action.calls, 1);
  });

  for (final editUrl in [false, true]) {
    testWidgets(
      'an old form cannot revert a replacement subscription (edit URL: $editUrl)',
      (tester) async {
        final profile = _urlProfile();
        await pumpEditProfile(
          tester,
          profile: profile,
          overrides: [
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            profilesActionProvider.overrideWith(_FailedUpdate.new),
          ],
        );
        final container = globalState.container;
        final current = profile.copyWith(
          url: 'https://changed.test/sub',
          ageSecretKey: 'new-key',
        );
        container.read(profilesProvider.notifier).put(current);
        final field = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.controller?.text ==
                  (editUrl ? profile.url : profile.label),
        );
        await tester.enterText(
          field,
          editUrl ? 'https://edited.test/sub' : 'Renamed',
        );
        await tester.tap(find.byTooltip('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final saved = container.read(profilesProvider).single;
        expect(saved.url, current.url);
        expect(saved.ageSecretKey, current.ageSecretKey);
        expect(saved.label, editUrl ? current.label : 'Renamed');
        expect(find.text('Rejected subscription'), findsNothing);
        if (editUrl) {
          expect(find.byType(EditProfileView), findsOneWidget);
          expect(
            find.text(currentAppLocalizations.updateFailed),
            findsOneWidget,
          );
        }
      },
    );
  }

  testWidgets(
    'a pending subscription save keeps the form and submits only once',
    (tester) async {
      final profile = _urlProfile();
      final action = _PendingUpdate();
      await pumpEditProfile(
        tester,
        profile: profile,
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          profilesActionProvider.overrideWith(() => action),
        ],
      );
      final url = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.controller?.text == profile.url,
      );
      await tester.enterText(url, 'https://example.com/sub2');
      await tester.tap(find.byTooltip('Save'));
      await tester.tap(find.byTooltip('Save'));
      await settle(tester, 6);
      final route = Navigator.of(tester.element(find.byType(EditProfileView)));
      unawaited(route.maybePop());
      await settle(tester, 16);
      expect(action.attempted, hasLength(1));
      expect(find.byType(EditProfileView), findsOneWidget);
      expect(_isTextFieldFocused(), isFalse);
      action.finish.complete(false);
      await settle(tester, 8);
      await tester.tap(find.byTooltip('Save'));
      await settle(tester, 6);
      expect(action.attempted, hasLength(2));
    },
  );

  testWidgets(
    'a form can correct its own failed edit of a missing subscription',
    (tester) async {
      final profile = _urlProfile();
      final action = _NoFileUpdate();
      await pumpEditProfile(
        tester,
        profile: profile,
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          profilesActionProvider.overrideWith(() => action),
        ],
      );
      Finder url(String text) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.controller?.text == text,
      );
      const failed = 'https://example.com/broken';
      await tester.enterText(url(profile.url), failed);
      await tester.tap(find.byTooltip('Save'));
      await settle(tester, 12);
      expect(globalState.container.read(profilesProvider).single.url, failed);
      await tester.enterText(url(failed), profile.url);
      await tester.tap(find.byTooltip('Save'));
      await settle(tester, 10);
      expect(action.attempted.map((e) => e.url), [failed, profile.url]);
    },
  );

  testWidgets('retrying a missing source preserves concurrent metadata', (
    tester,
  ) async {
    final profile = _urlProfile().copyWith(autoUpdate: true);
    final action = _NoFileUpdate();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        profilesActionProvider.overrideWith(() => action),
      ],
    );
    final latest = profile.copyWith(
      label: 'Renamed elsewhere',
      autoUpdate: false,
      autoUpdateDuration: const Duration(minutes: 37),
    );
    globalState.container.read(profilesProvider.notifier).put(latest);
    Finder field(String text) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.controller?.text == text,
    );
    const failed = 'https://example.com/broken';
    await tester.enterText(field(profile.url), failed);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester, 12);
    expect(action.attempted.single, latest.copyWith(url: failed));
    const fixed = 'https://example.com/fixed';
    await tester.enterText(field(failed), fixed);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester, 10);
    expect(action.attempted, [
      latest.copyWith(url: failed),
      latest.copyWith(url: fixed),
    ]);
  });

  testWidgets('a refused metadata write leaves the unsaved name visible', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => _RejectRename([profile])),
      ],
    );
    final label = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.controller?.text == profile.label,
    );
    await tester.enterText(label, 'Keep this name');
    await tester.tap(find.byTooltip('Save'));
    await settle(tester, 12);
    expect(find.byType(EditProfileView), findsOneWidget);
    expect(find.text('Rename refused'), findsOneWidget);
    expect(find.text('Keep this name'), findsOneWidget);
    expect(globalState.container.read(profilesProvider).single, profile);
  });

  testWidgets('a failed subscription edit stays open and reports why', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        profilesActionProvider.overrideWith(_FailedUpdate.new),
      ],
    );
    final url = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.controller?.text == profile.url,
    );
    await tester.enterText(url, 'https://example.com/edited');
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(EditProfileView), findsOneWidget);
    expect(find.text('Rejected subscription'), findsOneWidget);
    expect(globalState.container.read(profilesProvider).single, profile);
  });

  testWidgets('saving with auto update off ignores an emptied interval', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
      ],
    );
    final interval = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.controller?.text == '${profile.autoUpdateDuration.inMinutes}',
    );

    await tester.enterText(interval, '');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final saved = globalState.container.read(profilesProvider).single;
    expect(saved.autoUpdate, isFalse);
    expect(saved.autoUpdateDuration, profile.autoUpdateDuration);
  });
}
