part of '../action.dart';

@Riverpod(keepAlive: true)
class ScriptsAction extends _$ScriptsAction {
  final _downloads = <int, int>{};

  @override
  void build() {}

  void putScript(Script script) {
    _downloads.remove(script.id);
    ref.read(scriptsProvider.notifier).put(script);
    _applyIfInUse(script.id);
  }

  Future<void> deleteScript(int scriptId) async {
    _downloads.remove(scriptId);
    final scripts = ref.listen(scriptsProvider, (_, _) {});
    try {
      await ref.read(backupActionProvider.notifier)._archives.run(() async {
        final rows = await ref.read(scriptsProvider.future);
        final script = rows.get(scriptId);
        if (script == null) return;
        final linked = {
          for (final profile in ref.read(profilesProvider))
            if (profile.scriptId == scriptId) profile.id,
        };
        await ref.read(scriptsProvider.notifier).delAndWait(scriptId);
        if (linked.contains(ref.read(currentProfileIdProvider))) {
          ref
              .read(setupActionProvider.notifier)
              .applyProfileDebounce(silence: true);
        }
        await File(await script.path).safeDelete();
      });
    } finally {
      scripts.close();
    }
  }

  Future<void> updateScript(Script script) async {
    await _write(script, (current) async {
      if (current == null || current.url == null) {
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      return (current, await current.download());
    }, refreshing: true);
  }

  Future<void> changeScriptUrl(Script original, String url) async {
    await _write(original, (current) async {
      final draft = current!.copyWith(url: url);
      return (draft, await draft.download());
    });
  }

  Future<Script> saveScript(
    Script draft,
    Future<String> Function() read, {
    required bool creating,
  }) async {
    final saved = await _write(draft, (current) async {
      final content = await read();
      if (creating && draft.url != null && content.trim().isEmpty) {
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      return (draft, content);
    }, creating: creating);
    if (saved == null) {
      throw MessageException(currentAppLocalizations.updateFailed);
    }
    return saved;
  }

  bool _sameSource(Script? current, Script? original) =>
      current?.id == original?.id &&
      current?.url == original?.url &&
      _samePersistedTime(current?.lastUpdateTime, original?.lastUpdateTime);

  Future<Script?> _write(
    Script script,
    Future<(Script, String)> Function(Script? current) prepare, {
    bool creating = false,
    bool refreshing = false,
  }) async {
    final updatingKeys = ref.read(updatingKeysProvider.notifier);
    final scripts = ref.listen(scriptsProvider, (_, _) {});
    int? operation;
    try {
      final List<Script> rows =
          ref.read(scriptsProvider).value ??
          await ref.read(scriptsProvider.future);
      final original = rows.get(script.id);
      if (refreshing) {
        if (_downloads.containsKey(script.id)) return null;
      } else if (!_sameSource(original, creating ? null : script)) {
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      operation = updatingKeys.start(script.updatingKey);
      _downloads[script.id] = operation;
      final (draft, content) = await prepare(original);
      final path = await script.path;
      final staged = File('$path.$uniqueId.tmp');
      try {
        await staged.safeWriteAsString(content);
        Script? latest() => ref.read(scriptsProvider).value?.get(script.id);
        final saved = await ref
            .read(backupActionProvider.notifier)
            ._publishFile<Script>(
              staged,
              File(path),
              current: () =>
                  _downloads[script.id] == operation &&
                  _sameSource(latest(), original),
              persist: () async {
                final updated = draft.copyWith(
                  order: latest()?.order,
                  lastUpdateTime: DateTime.now(),
                );
                await ref.read(scriptsProvider.notifier).putAndWait(updated);
                return updated;
              },
            );
        if (saved == null || latest() == null) return null;
        _applyIfInUse(script.id);
        return saved;
      } finally {
        await staged.safeDelete();
      }
    } finally {
      scripts.close();
      if (operation != null) {
        if (_downloads[script.id] == operation) _downloads.remove(script.id);
        updatingKeys.stop(script.updatingKey, operation);
      }
    }
  }

  void _applyIfInUse(int scriptId) {
    if (ref.read(currentProfileProvider)?.scriptId != scriptId) {
      return;
    }
    ref.read(setupActionProvider.notifier).applyProfileDebounce(silence: true);
  }
}
