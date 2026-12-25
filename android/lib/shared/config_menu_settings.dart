import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_appearance.dart' show appPreferenceFile;
import 'add_action_button.dart';
import 'dialog_typography.dart';
import 'management_style.dart';
import 'settings_sheet.dart';

enum ConfigMenuAction {
  addNode('添加节点', Icons.add_link),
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

class ConfigMenuPreferences {
  ConfigMenuPreferences({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('config-menu.json'));

  final Future<File?> Function() _fileProvider;
  Future<Set<ConfigMenuAction>>? _loaded;
  Future<void> _writes = Future.value();

  Future<Set<ConfigMenuAction>> load() => _loaded ??= _read();

  Future<Set<ConfigMenuAction>> _read() async {
    try {
      final file = await _fileProvider();
      if (file != null && await file.exists()) {
        final hidden = jsonDecode(await file.readAsString());
        if (hidden is List) {
          return Set.unmodifiable(ConfigMenuAction.values
              .where((action) => hidden.contains(action.name)));
        }
      }
    } on Exception {
      // Use the default menu when preferences are unavailable.
    }
    return ConfigMenuAction.defaultHidden;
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
      _loaded = Future.value(snapshot);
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
          title: Text(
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
                  title: Text(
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
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const Text('保存'),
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
          title: Text(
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
                  title: Text(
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
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const Text('保存'),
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
          title: Text(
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
                  title: Text(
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
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, selected),
              child: const Text('保存'),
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

class HiddenConfigMenuPage extends StatefulWidget {
  const HiddenConfigMenuPage({super.key, required this.preferences});

  final ConfigMenuPreferences preferences;

  @override
  State<HiddenConfigMenuPage> createState() => _HiddenConfigMenuPageState();
}

class _HiddenConfigMenuPageState extends State<HiddenConfigMenuPage> {
  Set<ConfigMenuAction>? _hidden;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.preferences.load().then((hidden) {
      if (mounted) setState(() => _hidden = hidden);
    });
  }

  Future<void> _edit() async {
    final selected = Set<ConfigMenuAction>.of(_hidden!);
    final next = await showDialog<Set<ConfigMenuAction>>(
      context: context,
      builder: (context) => DialogTypography(
        child: StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('选择需要隐藏的配置菜单项'),
            content: SizedBox(
              width: 400,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final action in ConfigMenuAction.values)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(action.label),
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
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, selected),
                  child: const Text('保存')),
            ],
          ),
        ),
      ),
    );
    if (!mounted || next == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.preferences.save(next);
      if (mounted) setState(() => _hidden = next);
    } on Exception {
      if (mounted) setState(() => _error = '无法保存配置菜单设置');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hidden = _hidden;
    final editable = hidden != null && !_saving;
    return Scaffold(
      appBar: AppBar(title: const Text('隐藏配置菜单项')),
      floatingActionButtonLocation: floatingActionLocation(context),
      floatingActionButton: AddActionButton(
        tooltip: '设置',
        onPressed: editable ? _edit : null,
        icon: Icons.settings_outlined,
      ),
      body: ManagementBody(
        loading: _saving,
        child: hidden == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(error,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                  Expanded(
                    child: hidden.isEmpty
                        ? const Center(child: Text('暂无隐藏的菜单项'))
                        : ListView(
                            padding: EdgeInsets.fromLTRB(16, 8, 16,
                                floatingActionBottomPadding(context, 96)),
                            children: [
                              for (final action in ConfigMenuAction.values)
                                if (hidden.contains(action))
                                  ManagementCard(
                                    compact: true,
                                    child: ListTile(
                                      leading: Icon(action.icon),
                                      title: Text(action.label),
                                    ),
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
