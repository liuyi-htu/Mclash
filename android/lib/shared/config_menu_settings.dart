import 'interface_strings.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_appearance.dart' show appPreferenceFile;
import 'dialog_typography.dart';
import 'settings_sheet.dart';

enum ConfigMenuAction {
  addNode('节点管理', Icons.add_link),
  host('修改 Host', Icons.dns_outlined),
  prependProxy('链式节点', Icons.link),
  groups('代理组管理', Icons.account_tree_outlined),
  groupIcons('代理组图标', Icons.image_outlined),
  rules('规则管理', Icons.rule),
  dns('DNS 管理', Icons.dns_outlined),
  rename('修改配置名称', Icons.drive_file_rename_outline),
  editContent('修改配置文件', Icons.code_outlined),
  runtime('查看当前运行配置', Icons.visibility_outlined),
  delete('删除', Icons.delete_outline);

  const ConfigMenuAction(this.label, this.icon);

  final String label;
  final IconData icon;

  static const defaultHidden = {host, prependProxy, groupIcons, dns};
}

class ConfigMenuPreferences extends ChangeNotifier {
  ConfigMenuPreferences({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('config-menu.json'));

  final Future<File?> Function() _fileProvider;
  Set<ConfigMenuAction> _current = ConfigMenuAction.defaultHidden;
  Future<Set<ConfigMenuAction>>? _loaded;
  Future<void> _writes = Future.value();

  Set<ConfigMenuAction> get current => _current;

  Future<Set<ConfigMenuAction>> load() => _loaded ??= _read();

  Future<Set<ConfigMenuAction>> _read() async {
    try {
      final file = await _fileProvider();
      if (file != null && await file.exists()) {
        final hidden = jsonDecode(await file.readAsString());
        if (hidden is List) {
          final parsed = Set.unmodifiable(ConfigMenuAction.values
              .where((action) => hidden.contains(action.name)));
          _current = parsed;
          notifyListeners();
          return parsed;
        }
      }
    } on Exception {
      // Use the default menu when preferences are unavailable.
    }
    _current = ConfigMenuAction.defaultHidden;
    notifyListeners();
    return _current;
  }

  Future<void> save(Set<ConfigMenuAction> hidden) {
    final snapshot = Set<ConfigMenuAction>.unmodifiable(hidden);
    final write = _writes.then((_) async {
      final file = await _fileProvider();
      if (file == null) throw const FileSystemException('无法保存配置菜单设置');
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsString(
            jsonEncode([
              for (final action in ConfigMenuAction.values)
                if (snapshot.contains(action)) action.name,
            ]),
            flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      _current = snapshot;
      _loaded = Future.value(snapshot);
      notifyListeners();
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}

enum HomeHiddenItem {
  coreResources('资源占用', Icons.memory_rounded);

  const HomeHiddenItem(this.label, this.icon);

  final String label;
  final IconData icon;

  static const defaultHidden = {coreResources};
}

class HomeVisibilityPreferences extends ChangeNotifier {
  HomeVisibilityPreferences({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('home-visibility.json'));

  final Future<File?> Function() _fileProvider;
  Set<HomeHiddenItem> _current = HomeHiddenItem.defaultHidden;
  Future<Set<HomeHiddenItem>>? _loaded;
  Future<void> _writes = Future.value();

  Set<HomeHiddenItem> get current => _current;

  Future<Set<HomeHiddenItem>> load() => _loaded ??= _read();

  Future<Set<HomeHiddenItem>> _read() async {
    try {
      final file = await _fileProvider();
      if (file != null && await file.exists()) {
        final hidden = jsonDecode(await file.readAsString());
        if (hidden is List) {
          final parsed = Set<HomeHiddenItem>.unmodifiable(
            HomeHiddenItem.values.where((item) => hidden.contains(item.name)),
          );
          _current = parsed;
          notifyListeners();
          return parsed;
        }
      }
    } on Exception {
      // Use defaults when preferences are unavailable.
    }
    _current = HomeHiddenItem.defaultHidden;
    notifyListeners();
    return _current;
  }

  Future<void> save(Set<HomeHiddenItem> hidden) {
    final snapshot = Set<HomeHiddenItem>.unmodifiable(hidden);
    final write = _writes.then((_) async {
      final file = await _fileProvider();
      if (file == null) throw const FileSystemException('无法保存首页隐藏设置');
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsString(
            jsonEncode([
              for (final item in HomeHiddenItem.values)
                if (snapshot.contains(item)) item.name,
            ]),
            flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      _current = snapshot;
      _loaded = Future.value(snapshot);
      notifyListeners();
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}

enum PanelHiddenItem {
  webDashboard('Web 面板按钮', Icons.public_rounded),
  globalGroup('GLOBAL 分组', Icons.hub_outlined);

  const PanelHiddenItem(this.label, this.icon);

  final String label;
  final IconData icon;

  static const defaultHidden = {webDashboard, globalGroup};
}

class PanelVisibilityPreferences extends ChangeNotifier {
  PanelVisibilityPreferences({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('panel-visibility.json'));

  final Future<File?> Function() _fileProvider;
  Set<PanelHiddenItem> _current = PanelHiddenItem.defaultHidden;
  Future<Set<PanelHiddenItem>>? _loaded;
  Future<void> _writes = Future.value();

  Set<PanelHiddenItem> get current => _current;

  Future<Set<PanelHiddenItem>> load() => _loaded ??= _read();

  Future<Set<PanelHiddenItem>> _read() async {
    try {
      final file = await _fileProvider();
      if (file != null && await file.exists()) {
        final hidden = jsonDecode(await file.readAsString());
        if (hidden is List) {
          final parsed = Set<PanelHiddenItem>.unmodifiable(
            PanelHiddenItem.values.where((item) => hidden.contains(item.name)),
          );
          _current = parsed;
          notifyListeners();
          return parsed;
        }
      }
    } on Exception {
      // Use defaults when preferences are unavailable.
    }
    _current = PanelHiddenItem.defaultHidden;
    notifyListeners();
    return _current;
  }

  Future<void> save(Set<PanelHiddenItem> hidden) {
    final snapshot = Set<PanelHiddenItem>.unmodifiable(hidden);
    final write = _writes.then((_) async {
      final file = await _fileProvider();
      if (file == null) throw const FileSystemException('无法保存面板隐藏设置');
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsString(
            jsonEncode([
              for (final item in PanelHiddenItem.values)
                if (snapshot.contains(item)) item.name,
            ]),
            flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      _current = snapshot;
      _loaded = Future.value(snapshot);
      notifyListeners();
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}

class SinglePageMenuState {
  const SinglePageMenuState({
    this.filteredOnly = false,
    this.sortByDelay = false,
    this.showIp = false,
  });

  final bool filteredOnly;
  final bool sortByDelay;
  final bool showIp;

  SinglePageMenuState copyWith({
    bool? filteredOnly,
    bool? sortByDelay,
    bool? showIp,
  }) =>
      SinglePageMenuState(
        filteredOnly: filteredOnly ?? this.filteredOnly,
        sortByDelay: sortByDelay ?? this.sortByDelay,
        showIp: showIp ?? this.showIp,
      );

  Map<String, bool> toJson() => {
        'filteredOnly': filteredOnly,
        'sortByDelay': sortByDelay,
        'showIp': showIp,
      };

  factory SinglePageMenuState.fromJson(Object? raw) {
    if (raw is! Map) return const SinglePageMenuState();
    return SinglePageMenuState(
      filteredOnly: raw['filteredOnly'] == true,
      sortByDelay: raw['sortByDelay'] == true,
      showIp: raw['showIp'] == true,
    );
  }
}

class SinglePageMenuPreferences extends ChangeNotifier {
  SinglePageMenuPreferences({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('single-page-menu.json'));

  final Future<File?> Function() _fileProvider;
  SinglePageMenuState _current = const SinglePageMenuState();
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _ready = false;
  bool _disposed = false;
  bool? _pendingFilter, _pendingSort, _pendingIp;

  SinglePageMenuState get current => _current;

  Future<SinglePageMenuState> load() async {
    try {
      await _ensureLoaded();
    } catch (_) {
      // Keep optimistic edits. A later load or write retries failed I/O.
    }
    return _current;
  }

  Future<void> _ensureLoaded() {
    if (_ready) return Future.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    final file = await _fileProvider();
    if (file == null) throw const FileSystemException('无法读取单页菜单设置');
    var saved = const SinglePageMenuState();
    try {
      saved =
          SinglePageMenuState.fromJson(jsonDecode(await file.readAsString()));
    } on PathNotFoundException {
      // First launch.
    } on FormatException {
      // Malformed JSON can be replaced on the next edit.
    }
    final merged = saved.copyWith(
      filteredOnly: _pendingFilter,
      sortByDelay: _pendingSort,
      showIp: _pendingIp,
    );
    _pendingFilter = _pendingSort = _pendingIp = null;
    _ready = true;
    final changed = merged.filteredOnly != _current.filteredOnly ||
        merged.sortByDelay != _current.sortByDelay ||
        merged.showIp != _current.showIp;
    _current = merged;
    if (!_disposed && changed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> save(SinglePageMenuState state) => update(
      filteredOnly: state.filteredOnly,
      sortByDelay: state.sortByDelay,
      showIp: state.showIp);

  Future<void> update({
    bool? filteredOnly,
    bool? sortByDelay,
    bool? showIp,
  }) {
    if (_disposed) return Future.error(StateError('菜单设置已释放'));
    if (!_ready) {
      _pendingFilter = filteredOnly ?? _pendingFilter;
      _pendingSort = sortByDelay ?? _pendingSort;
      _pendingIp = showIp ?? _pendingIp;
    }
    _current = _current.copyWith(
        filteredOnly: filteredOnly, sortByDelay: sortByDelay, showIp: showIp);
    final write = _writes.then((_) async {
      await _ensureLoaded();
      final state = _current;
      final file = await _fileProvider();
      if (file == null) throw const FileSystemException('无法保存单页菜单设置');
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsString(jsonEncode(state.toJson()), flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    });
    _writes = write.catchError((Object _) {});
    notifyListeners();
    return write;
  }
}

Future<Set<ConfigMenuAction>?> showHiddenConfigMenuDialog(
  BuildContext context,
  ConfigMenuPreferences preferences,
) async {
  final current = await preferences.load();
  if (!context.mounted) return null;
  final selected = Set<ConfigMenuAction>.of(current);
  final next = await showSettingsSheet<Set<ConfigMenuAction>>(
    context: context,
    builder: (sheetContext) => DialogTypography(
      child: StatefulBuilder(
        builder: (sheetContext, update) => SettingsSheetContent(
          title: UiText(
            '选择需要隐藏的配置菜单项',
            style: pulseDialogTitleStyle(sheetContext),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final action in ConfigMenuAction.values)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: UiText(
                    action.label,
                    style: Theme.of(sheetContext).textTheme.bodyMedium,
                  ),
                  value: selected.contains(action),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(action);
                    } else {
                      selected.remove(action);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: const UiText('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const UiText('保存'),
            ),
          ],
        ),
      ),
    ),
  );
  if (next == null) return null;
  await preferences.save(next);
  return next;
}

Future<Set<HomeHiddenItem>?> showHiddenHomeItemsDialog(
  BuildContext context,
  HomeVisibilityPreferences preferences,
) async {
  final current = await preferences.load();
  if (!context.mounted) return null;
  final selected = Set<HomeHiddenItem>.of(current);
  final next = await showSettingsSheet<Set<HomeHiddenItem>>(
    context: context,
    builder: (sheetContext) => DialogTypography(
      child: StatefulBuilder(
        builder: (sheetContext, update) => SettingsSheetContent(
          title: UiText(
            '选择需要隐藏的首页项',
            style: pulseDialogTitleStyle(sheetContext),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in HomeHiddenItem.values)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: UiText(
                    item.label,
                    style: Theme.of(sheetContext).textTheme.bodyMedium,
                  ),
                  value: selected.contains(item),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(item);
                    } else {
                      selected.remove(item);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: const UiText('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const UiText('保存'),
            ),
          ],
        ),
      ),
    ),
  );
  if (next == null) return null;
  await preferences.save(next);
  return next;
}

Future<Set<PanelHiddenItem>?> showHiddenPanelItemsDialog(
  BuildContext context,
  PanelVisibilityPreferences preferences,
) async {
  final current = await preferences.load();
  if (!context.mounted) return null;
  final selected = Set<PanelHiddenItem>.of(current);
  final next = await showSettingsSheet<Set<PanelHiddenItem>>(
    context: context,
    builder: (sheetContext) => DialogTypography(
      child: StatefulBuilder(
        builder: (sheetContext, update) => SettingsSheetContent(
          title: UiText(
            '选择需要隐藏的面板项',
            style: pulseDialogTitleStyle(sheetContext),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in PanelHiddenItem.values)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: UiText(
                    item.label,
                    style: Theme.of(sheetContext).textTheme.bodyMedium,
                  ),
                  value: selected.contains(item),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(item);
                    } else {
                      selected.remove(item);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: const UiText('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const UiText('保存'),
            ),
          ],
        ),
      ),
    ),
  );
  if (next == null) return null;
  await preferences.save(next);
  return next;
}
