import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/api/dto.dart' show ProfilePreview, TextOutput;
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' show isWithin;
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('profile_save_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Profile.saveFile', () {
    // EditProfileView relies on this throwing rather than silently
    // succeeding, so a caller-level try/catch can surface the failure.
    test('rejects an invalid config without touching the saved file', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('bad: ['));

      await expectLater(
        profile.saveFile(bytes, validate: (_, _) async => 'invalid config'),
        throwsA(
          isA<MessageException>().having(
            (e) => e.message,
            'message',
            'invalid config',
          ),
        ),
      );

      expect(await (await profile.file).exists(), isFalse);
    });

    group('the file handed to validate', () {
      late Directory home;
      late Directory system;

      setUp(() async {
        home = Directory.systemTemp.createTempSync('profile_save_home');
        system = Directory.systemTemp.createTempSync('profile_save_temp');
        await useAppPaths(home, temp: system);
      });

      tearDown(() async {
        await useAppPaths(tempDir);
        home.deleteSync(recursive: true);
        system.deleteSync(recursive: true);
      });

      test('is inside the home directory and gone afterwards', () async {
        final profile = Profile.normal(label: 'p');
        String? handed;

        await profile.saveFile(
          Uint8List.fromList(utf8.encode('proxies: []')),
          validate: (path, _) async {
            handed = path;
            expect(File(path).readAsStringSync(), 'proxies: []');
            return null;
          },
        );

        expect(isWithin(home.path, handed!), isTrue);
        expect(File(handed!).existsSync(), isFalse);
      });

      test('is removed when the Core rejects it', () async {
        final profile = Profile.normal(label: 'p');
        String? handed;

        await expectLater(
          profile.saveFile(
            Uint8List.fromList(utf8.encode('bad: [')),
            validate: (path, _) async {
              handed = path;
              return 'invalid config';
            },
          ),
          throwsA(isA<MessageException>()),
        );

        expect(File(handed!).existsSync(), isFalse);
      });
    });

    test('copies validated bytes and stamps the update time', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));

      final saved = await profile.saveFile(
        bytes,
        validate: (_, _) async => null,
      );

      expect(saved.lastUpdateDate, isNotNull);
      final savedFile = await profile.file;
      expect(await savedFile.readAsString(), 'proxies: []');
    });

    test('validates with the profile age key', () async {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(ageSecretKey: 'AGE-SECRET-KEY-1A');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));
      String? ageSecretKey;

      await profile.saveFile(
        bytes,
        validate: (_, key) async {
          ageSecretKey = key;
          return null;
        },
      );

      expect(ageSecretKey, 'AGE-SECRET-KEY-1A');
    });
  });

  group('Profile.update', () {
    late ServerSocket server;

    setUp(() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      globalState.container = container;
      globalState.packageInfo = PackageInfo(
        appName: 'FlClash',
        packageName: 'com.follow.clash',
        version: '1.0.0',
        buildNumber: '1',
      );
      final bindingOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = bindingOverrides);
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
    });

    void answerWithHeaderLines(List<String> headerLines, {List<int>? bytes}) {
      final body = bytes ?? utf8.encode('proxies: []');
      server.listen((socket) {
        socket.listen((_) {
          socket.write(
            [
              'HTTP/1.1 200 OK',
              ...headerLines,
              'Content-Length: ${body.length}',
              'Connection: close',
              '',
              '',
            ].join('\r\n'),
          );
          socket.add(body);
          socket.close();
        });
      });
    }

    Future<Profile> cachedProfile() async {
      final profile = Profile.normal(url: 'http://127.0.0.1:${server.port}/sub')
          .copyWith(
            lastUpdateDate: DateTime.utc(2024),
            subscriptionInfo: const SubscriptionInfo(total: 123),
          );
      await (await profile.file).safeWriteAsString('proxies: [saved]');
      return profile;
    }

    final failsEmpty = throwsA(
      isA<MessageException>().having(
        (error) => error.message,
        'message',
        'Empty subscription response',
      ),
    );

    for (final (name, body) in [
      ('empty', <int>[]),
      ('blank', utf8.encode(' \r\n\t')),
      ('Unicode whitespace', utf8.encode('\ufeff\u3000')),
      ('gzip', gzip.encode(utf8.encode(' \n'))),
      ('zlib', zlib.encode(utf8.encode('\t'))),
    ]) {
      test('a $name response preserves the saved subscription', () async {
        answerWithHeaderLines([
          'subscription-userinfo: total=999',
        ], bytes: body);
        final profile = await cachedProfile();
        await expectLater(
          profile.refresh(
            validate: (_, _) async => fail('empty input reached validation'),
            accept: () => fail('empty input reached acceptance'),
          ),
          failsEmpty,
        );
        expect(await (await profile.file).readAsString(), 'proxies: [saved]');
        expect(profile.lastUpdateDate, DateTime.utc(2024));
        expect(profile.subscriptionInfo?.total, 123);
      });
    }

    test('a blank decryption is rejected only for a download', () async {
      final encrypted = utf8.encode(
        '-----BEGIN AGE ENCRYPTED FILE-----\nYWdl\n',
      );
      answerWithHeaderLines([], bytes: encrypted);
      final profile = (await cachedProfile()).copyWith(ageSecretKey: 'key');
      final mocks = coreMocks();
      when(
        () => mocks.api.decryptConfig(any(), 'key'),
      ).thenAnswer((_) async => const TextOutput(text: ' \t\n'));
      await expectLater(
        profile.refresh(
          validate: mocks.controller.validateRemoteProfile,
          accept: () => true,
        ),
        failsEmpty,
      );
      verifyNever(() => mocks.api.previewProfile(any(), document: true));
      expect(await (await profile.file).readAsString(), 'proxies: [saved]');
      when(
        () => mocks.api.previewProfile(any(), document: true),
      ).thenAnswer((_) async => const ProfilePreview());
      await profile.saveFile(
        encrypted,
        validate: mocks.controller.validateProfile,
      );
      expect(await (await profile.file).readAsString(), ' \t\n');
    });

    test('a valid download still needs acceptance after validation', () async {
      answerWithHeaderLines([]);
      final profile = await cachedProfile();
      var validated = false;
      final updated = await profile.refresh(
        validate: (_, _) async {
          validated = true;
          return null;
        },
        accept: () {
          expect(validated, isTrue);
          return false;
        },
      );
      expect(updated, isNull);
      expect(await (await profile.file).readAsString(), 'proxies: [saved]');
    });

    test('takes the first of repeated Content-Disposition and '
        'subscription-userinfo headers', () async {
      answerWithHeaderLines([
        "Content-Disposition: attachment; filename*=UTF-8''first.yaml",
        "Content-Disposition: attachment; filename*=UTF-8''second.yaml",
        'subscription-userinfo: upload=1; download=2; total=3; expire=4',
        'subscription-userinfo: upload=5; download=6; total=7; expire=8',
      ]);
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      );

      final updated = await profile.update(validate: (_, _) async => null);

      expect(updated.label, 'first.yaml');
      expect(
        updated.subscriptionInfo,
        const SubscriptionInfo(upload: 1, download: 2, total: 3, expire: 4),
      );
      expect(await (await updated.file).readAsString(), 'proxies: []');
    });

    for (final label in ['', 'mine']) {
      test('saves the config of a profile labelled "$label" when '
          'Content-Disposition does not parse', () async {
        answerWithHeaderLines([
          'Content-Disposition: attachment; filename=Clash subscription.yaml',
        ]);
        final profile = Profile.normal(
          label: label,
          url: 'http://127.0.0.1:${server.port}/sub',
        );

        final updated = await profile.update(validate: (_, _) async => null);

        expect(updated.label, label.isEmpty ? '127.0.0.1' : label);
        expect(await (await updated.file).readAsString(), 'proxies: []');
      });
    }
  });
}
