import 'interface_strings.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import 'add_action_button.dart';
import 'dialog_typography.dart';
import 'management_style.dart';
import 'proxy_group_icon.dart';
import 'proxy_group_icon_config.dart';
import 'top_notice.dart';

void _showNotice(BuildContext context, String message, {bool error = false}) {
  final colors = Theme.of(context).colorScheme;
  showTopSnackBar(
      context,
      SnackBar(
        backgroundColor: error ? colors.error : null,
        content: UiText(message,
            style: error ? TextStyle(color: colors.onError) : null),
      ));
}

typedef _IconEdit = ({String group, GroupIconSettings settings});

class ProxyGroupIconsPage extends StatefulWidget {
  const ProxyGroupIconsPage({
    super.key,
    required this.loadProfiles,
    required this.loadContent,
    required this.saveContent,
    required this.running,
    this.profileId,
    this.pickFile = pickGroupIconFile,
  });

  final Future<List<ConfigProfile>> Function() loadProfiles;
  final Future<String> Function(String id) loadContent;
  final Future<void> Function(String id, String content) saveContent;
  final bool Function() running;
  final String? profileId;
  final Future<GroupIconFile?> Function() pickFile;

  @override
  State<ProxyGroupIconsPage> createState() => _ProxyGroupIconsPageState();
}

Future<GroupIconFile?> pickGroupIconFile() async {
  final result = await const MethodChannel('mclash/native')
      .invokeMapMethod<String, Object>('pickGroupIcon');
  return result == null
      ? null
      : (name: result['name'] as String, bytes: result['bytes'] as Uint8List);
}

class _ProxyGroupIconsPageState extends State<ProxyGroupIconsPage> {
  ConfigProfile? _profile;
  Map<String, GroupIconSettings> _groups = {};
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<ConfigProfile?> _targetProfile() async {
    final id = widget.profileId;
    return (await widget.loadProfiles())
        .where((profile) =>
            profile.exists && (id == null ? profile.active : profile.id == id))
        .firstOrNull;
  }

  Future<void> _load() async {
    try {
      final profile = await _targetProfile();
      final groups = profile == null
          ? <String, GroupIconSettings>{}
          : readProxyGroupIconSettings(await widget.loadContent(profile.id));
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _groups = groups;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取代理组图标，请检查配置格式');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([String? name]) async {
    final profile = _profile;
    if (_busy || profile == null) return;
    final original = _groups[name];
    final result = await showDialog<_IconEdit>(
      context: context,
      builder: (_) => _GroupIconEditor(
        groups: [
          for (final group in _groups.entries)
            if (group.key == name || group.value.source == null) group.key,
        ],
        originalGroup: name,
        original: original,
        initialPosition: original?.position ??
            (MediaQuery.sizeOf(context).width <= 768 && _groups.length > 1
                ? GroupIconPosition.right
                : GroupIconPosition.left),
        pickFile: widget.pickFile,
      ),
    );
    if (!mounted || result == null) return;
    await _saveEdit(profile, name, original, result);
  }

  Future<void> _toggle(
      String name, GroupIconSettings original, bool enabled) async {
    final profile = _profile;
    if (_busy || profile == null) return;
    await _saveEdit(profile, name, original, (
      group: name,
      settings: (
        source: original.source,
        position: original.position,
        enabled: enabled
      ),
    ));
  }

  Future<void> _saveEdit(ConfigProfile profile, String? name,
      GroupIconSettings? original, _IconEdit result) async {
    final settings = result.settings;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final target = await _targetProfile();
      if (target == null || target.id != profile.id) {
        throw StateError(
            widget.profileId == null ? '配置已切换，请重新打开代理组图标' : '配置已删除或文件不存在');
      }
      var content = await widget.loadContent(profile.id);
      final current = readProxyGroupIconSettings(content);
      if (!current.containsKey(result.group) ||
          (name != null &&
              (!current.containsKey(name) || current[name] != original)) ||
          (result.group != name && current[result.group]?.source != null)) {
        _groups = current;
        throw StateError('代理组或图标已变化，请重新编辑');
      }
      if (name != null && name != result.group) {
        content = writeProxyGroupIcon(content, name, null);
      }
      final next = writeProxyGroupIcon(content, result.group, settings.source,
          position: settings.position, enabled: settings.enabled);
      if (next != content || name != null && name != result.group) {
        await widget.saveContent(profile.id, next);
      }
      if (!mounted) return;
      setState(() => _groups = readProxyGroupIconSettings(next));
      final message = switch (settings) {
        (source: null, position: _, enabled: _) => '图标已删除',
        _ when original?.enabled != settings.enabled && name == result.group =>
          settings.enabled ? '图标已启用' : '图标已关闭',
        _ => '图标已保存',
      };
      _showNotice(context,
          widget.running() && target.active ? '$message，下次启动代理生效' : message);
    } catch (error) {
      if (mounted) {
        _showNotice(
            context, error is StateError ? error.message : '无法保存代理组图标，请检查配置格式',
            error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = _groups.values.any((icon) => icon.source == null);
    return Scaffold(
      appBar: AppBar(title: const UiText('代理组图标')),
      floatingActionButtonLocation: managementAddButtonLocation(context),
      floatingActionButton: _profile == null
          ? null
          : AddActionButton(
              tooltip: '新增图标',
              onPressed: _busy || !available ? null : () => _edit()),
      body: ManagementBody(
        loading: _busy,
        child: Column(
          children: [
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.all(12),
                child: UiText(error,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (_profile == null && !_busy && _error == null)
              Expanded(
                  child: Center(
                      child: UiText(widget.profileId == null
                          ? '请先选用一份配置'
                          : '配置已删除或文件不存在')))
            else if (_profile != null &&
                !_groups.values.any((icon) => icon.source != null))
              Expanded(
                  child: Center(
                      child: UiText(_groups.isEmpty ? '当前配置没有代理组' : '暂无代理组图标')))
            else
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                      16, 8, 16, floatingActionBottomPadding(context, 100)),
                  children: [
                    for (final group in _groups.entries)
                      if (group.value.source case final icon?)
                        ManagementCard(
                          compact: true,
                          child: ListTile(
                            minTileHeight: 64,
                            leading: SizedBox.square(
                              dimension: 32,
                              child: ProxyGroupIcon(source: icon, size: 32),
                            ),
                            title: Tooltip(
                              message: context.proxyGroupLabel(group.key),
                              child: Text(context.proxyGroupLabel(group.key),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _mutedStyle(
                                      context, group.value.enabled)),
                            ),
                            subtitle: Text(groupIconLabel(icon),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    _mutedStyle(context, group.value.enabled)),
                            enabled: !_busy,
                            onTap: _busy ? null : () => _edit(group.key),
                            trailing: Tooltip(
                              message: context.tr(
                                  '${context.proxyGroupLabel(group.key)} 图标开关'),
                              child: Switch(
                                value: group.value.enabled,
                                onChanged: _busy
                                    ? null
                                    : (enabled) => _toggle(
                                        group.key, group.value, enabled),
                              ),
                            ),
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

TextStyle? _mutedStyle(BuildContext context, bool enabled) => enabled
    ? null
    : TextStyle(
        color: Theme.of(context)
            .colorScheme
            .onSurfaceVariant
            .withValues(alpha: 0.75));

class _GroupIconEditor extends StatefulWidget {
  const _GroupIconEditor({
    required this.groups,
    required this.originalGroup,
    required this.original,
    required this.initialPosition,
    required this.pickFile,
  });

  final List<String> groups;
  final String? originalGroup;
  final GroupIconSettings? original;
  final GroupIconPosition initialPosition;
  final Future<GroupIconFile?> Function() pickFile;

  @override
  State<_GroupIconEditor> createState() => _GroupIconEditorState();
}

class _GroupIconEditorState extends State<_GroupIconEditor> {
  late String? _group = widget.originalGroup;
  late bool _upload = widget.original?.source?.startsWith('data:') ?? false;
  late String? _embedded = _upload ? widget.original?.source : null;
  late final _url =
      TextEditingController(text: _upload ? '' : widget.original?.source);
  late String _previewUrl = _url.text;
  Timer? _previewTimer;
  bool _picking = false;
  late GroupIconPosition _position = widget.initialPosition;

  @override
  void dispose() {
    _previewTimer?.cancel();
    _url.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final file = await widget.pickFile();
      if (file == null) return;
      final encoded = await encodeGroupIcon(file);
      if (mounted) setState(() => _embedded = encoded);
    } catch (error) {
      if (mounted) {
        _showNotice(
            context, error is FormatException ? error.message : '无法读取图片',
            error: true);
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _save() {
    final group = _group;
    final source = _upload ? _embedded : _url.text.trim();
    if (group == null) {
      _showNotice(context, '请选择代理组', error: true);
    } else if (_upload ? source == null : !isGroupIconUrl(source!)) {
      _showNotice(context, _upload ? '请选择图片' : '请输入有效的 HTTP 或 HTTPS 图片链接',
          error: true);
    } else {
      Navigator.pop<_IconEdit>(context, (
        group: group,
        settings: (
          source: source,
          position: _position,
          enabled: widget.original?.enabled ?? true,
        )
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _previewUrl.trim();
    final source = _upload
        ? _embedded
        : isGroupIconUrl(url)
            ? url
            : null;
    return DialogTypography(
      child: AlertDialog(
        title: UiText(widget.originalGroup == null ? '新增图标' : '编辑图标',
            style: pulseDialogTitleStyle(context)),
        shape: pulseDialogShape(context, radius: 20),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _group,
                  isExpanded: true,
                  decoration: managementFieldDecoration(context, '代理组'),
                  items: [
                    for (final group in widget.groups)
                      DropdownMenuItem(
                        value: group,
                        child: Text(context.proxyGroupLabel(group),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _picking
                      ? null
                      : (group) => setState(() => _group = group),
                ),
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: UiText('图片链接')),
                    ButtonSegment(value: true, label: UiText('本地上传')),
                  ],
                  selected: {_upload},
                  onSelectionChanged: _picking
                      ? null
                      : (selection) =>
                          setState(() => _upload = selection.single),
                ),
                const SizedBox(height: 8),
                SegmentedButton<GroupIconPosition>(
                  segments: const [
                    ButtonSegment(
                        value: GroupIconPosition.left, label: UiText('左边显示')),
                    ButtonSegment(
                        value: GroupIconPosition.right, label: UiText('右边显示')),
                  ],
                  selected: {_position},
                  onSelectionChanged: _picking
                      ? null
                      : (selection) =>
                          setState(() => _position = selection.single),
                ),
                const SizedBox(height: 12),
                if (_upload)
                  OutlinedButton(
                      onPressed: _picking ? null : _pick,
                      child: UiText(
                          _embedded == null
                              ? '选择图片'
                              : groupIconLabel(_embedded!),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis))
                else
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    decoration: managementFieldDecoration(context, '图片地址'),
                    onChanged: (value) {
                      _previewTimer?.cancel();
                      _previewTimer =
                          Timer(const Duration(milliseconds: 400), () {
                        if (mounted) setState(() => _previewUrl = value);
                      });
                    },
                  ),
                if (source != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child:
                        Center(child: ProxyGroupIcon(source: source, size: 48)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const UiText('取消')),
          if (widget.originalGroup case final group?)
            TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: _picking
                    ? null
                    : () => Navigator.pop<_IconEdit>(context, (
                          group: group,
                          settings: (
                            source: null,
                            position: null,
                            enabled: true,
                          )
                        )),
                child: const UiText('删除')),
          FilledButton(
              onPressed: _picking ? null : _save, child: const UiText('保存')),
        ],
      ),
    );
  }
}
