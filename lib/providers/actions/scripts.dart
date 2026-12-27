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

  void deleteScript(int scriptId) {
    _downloads.remove(scriptId);
    final inUse = ref.read(currentProfileProvider)?.scriptId == scriptId;
    ref.read(scriptsProvider.notifier).del(scriptId);
    ref
        .read(profilesProvider.notifier)
        .updateWhere(
          (profile) => profile.scriptId == scriptId,
          (profile) => profile.copyWith(scriptId: null),
        );
    if (inUse) {
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
  }

  Future<void> updateScript(Script script) =>
      _refreshScript(script, edit: true);

  Future<void> _refreshScript(Script script, {bool edit = false}) async {
    if (!edit && _downloads.containsKey(script.id)) return;
    final updatingKeys = ref.read(updatingKeysProvider.notifier);
    final operation = updatingKeys.start(script.updatingKey);
    _downloads[script.id] = operation;
    final scripts = ref.listen(scriptsProvider, (_, _) {});
    try {
      final original = (await ref.read(scriptsProvider.future)).get(script.id);
      if (original == null || original.url == null) {
        if (!edit) return;
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      if (edit && original.lastUpdateTime != script.lastUpdateTime) {
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      final source = edit ? script : original;
      final content = await source.download();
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
              current: () {
                final row = latest();
                return _downloads[script.id] == operation &&
                    row != null &&
                    row.url == original.url &&
                    row.lastUpdateTime == original.lastUpdateTime;
              },
              persist: () async {
                final updated = latest()!.copyWith(
                  url: source.url,
                  lastUpdateTime: DateTime.now(),
                );
                await ref.read(scriptsProvider.notifier).putAndWait(updated);
                return updated;
              },
            );
        if (saved != null && latest() != null) {
          _applyIfInUse(script.id);
        }
      } finally {
        await staged.safeDelete();
      }
    } finally {
      scripts.close();
      if (_downloads[script.id] == operation) _downloads.remove(script.id);
      updatingKeys.stop(script.updatingKey, operation);
    }
  }

  void _applyIfInUse(int scriptId) {
    if (ref.read(currentProfileProvider)?.scriptId != scriptId) {
      return;
    }
    ref.read(setupActionProvider.notifier).applyProfileDebounce(silence: true);
  }
}
