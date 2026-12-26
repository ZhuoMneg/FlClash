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

  Future<void> updateScript(Script script) async {
    final updatingKeys = ref.read(updatingKeysProvider.notifier);
    final operation = updatingKeys.start(script.updatingKey);
    _downloads[script.id] = operation;
    final scripts = ref.listen(scriptsProvider, (_, _) {});
    try {
      final original = (await ref.read(scriptsProvider.future)).get(script.id);
      if (original == null ||
          original.lastUpdateTime != script.lastUpdateTime) {
        throw MessageException(currentAppLocalizations.updateFailed);
      }
      final content = await script.download();
      final path = await script.path;
      final staged = File('$path.$uniqueId.tmp');
      try {
        await staged.safeWriteAsString(content);
        final latest = ref.read(scriptsProvider).value?.get(script.id);
        if (_downloads[script.id] != operation ||
            latest == null ||
            latest.url != original.url ||
            latest.lastUpdateTime != original.lastUpdateTime) {
          return;
        }
        staged.renameSync(path);
        putScript(
          latest.copyWith(url: script.url, lastUpdateTime: DateTime.now()),
        );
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
