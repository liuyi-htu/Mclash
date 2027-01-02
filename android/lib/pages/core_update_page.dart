import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../services/native_proxy_service.dart';
import '../shared/app_appearance.dart';
import '../shared/core_update_panel.dart';
import '../shared/interface_strings.dart';
import '../shared/management_panel.dart';
import '../shared/top_notice.dart';

class _CoreFormState {
  _CoreFormState(CoreDescriptor descriptor)
      : downloadUrlController =
            TextEditingController(text: descriptor.updateChannelUrl),
        mirrorUrlController = TextEditingController(text: descriptor.mirrorUrl),
        sha256Controller = TextEditingController(),
        useMirror = descriptor.useMirror {
    syncDependencies(descriptor);
  }

  final TextEditingController downloadUrlController;
  final TextEditingController mirrorUrlController;
  final TextEditingController sha256Controller;
  final Map<String, CoreDependencyControllers> dependencyControllers = {};
  bool useMirror;
  Map<String, dynamic>? info;
  String? message;

  void syncDependencies(CoreDescriptor descriptor) {
    final activeNames = descriptor.dependencies.map((d) => d.fileName).toSet();
    final stale = dependencyControllers.keys
        .where((k) => !activeNames.contains(k))
        .toList();
    for (final k in stale) {
      dependencyControllers.remove(k)?.dispose();
    }
    for (final dep in descriptor.dependencies) {
      dependencyControllers.putIfAbsent(
        dep.fileName,
        () => CoreDependencyControllers(
          url: dep.downloadUrl,
          sha256: dep.expectedSha256,
        ),
      );
    }
  }

  void dispose() {
    downloadUrlController.dispose();
    mirrorUrlController.dispose();
    sha256Controller.dispose();
    for (final c in dependencyControllers.values) {
      c.dispose();
    }
  }
}

class CoreManagementPage extends StatefulWidget {
  const CoreManagementPage({
    super.key,
    required this.proxyStatus,
    this.initialDescriptors = const [],
    this.onDescriptorsChanged,
  });

  final ValueListenable<ProxyStatus> proxyStatus;
  final List<CoreDescriptor> initialDescriptors;
  final ValueChanged<List<CoreDescriptor>>? onDescriptorsChanged;

  @override
  State<CoreManagementPage> createState() => _CoreManagementPageState();
}

class _CoreManagementPageState extends State<CoreManagementPage> {
  final _service = NativeProxyService.instance;
  final Map<String, _CoreFormState> _forms = {};
  late List<CoreDescriptor> _descriptors = widget.initialDescriptors.isNotEmpty
      ? List<CoreDescriptor>.of(widget.initialDescriptors)
      : [CoreDescriptor.bundledDefault()];
  bool _loading = false;
  bool _busy = false;
  bool _updating = false;
  bool _hasManualSelection = false;
  late String? _selectedCoreId = _descriptors
      .firstWhere(
        (d) => d.active,
        orElse: () => _descriptors.first,
      )
      .id;

  bool get _proxyEnabled => widget.proxyStatus.value == ProxyStatus.running;

  @override
  void initState() {
    super.initState();
    _loadDescriptors();
  }

  @override
  void dispose() {
    for (final form in _forms.values) {
      form.dispose();
    }
    super.dispose();
  }

  _CoreFormState _formFor(CoreDescriptor descriptor) {
    final existing = _forms[descriptor.id];
    if (existing != null) {
      existing.syncDependencies(descriptor);
      return existing;
    }
    return _forms.putIfAbsent(
      descriptor.id,
      () => _CoreFormState(descriptor),
    );
  }

  int get _selectedIndex {
    if (_descriptors.isEmpty) return 0;
    final idx = _descriptors.indexWhere((d) => d.id == _selectedCoreId);
    if (idx >= 0) return idx;
    final activeIdx = _descriptors.indexWhere((d) => d.active);
    return activeIdx >= 0 ? activeIdx : 0;
  }

  CoreDescriptor? get _selectedDescriptor =>
      _descriptors.isEmpty ? null : _descriptors[_selectedIndex];

  Future<void> _loadDescriptors() async {
    setState(() => _loading = true);
    try {
      final list = await _service.getCoreDescriptors();
      if (!mounted) return;
      setState(() {
        _descriptors = list;
        if (list.isNotEmpty &&
            (!_hasManualSelection ||
                _selectedCoreId == null ||
                !list.any((d) => d.id == _selectedCoreId))) {
          _selectedCoreId = list
              .firstWhere(
                (d) => d.active,
                orElse: () => list.first,
              )
              .id;
        }
        for (final d in list) {
          _forms[d.id]?.syncDependencies(d);
        }
      });
      widget.onDescriptorsChanged?.call(list);
    } catch (_) {
      // Keep current list on transient load errors.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addOrEditDescriptor({CoreDescriptor? initial}) async {
    final saved = await showCoreDescriptorDialog(
      context,
      initial: initial,
      existingIdsLower: _descriptors.map((e) => e.id.toLowerCase()).toSet(),
    );
    if (saved == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final list = await _service.saveCoreDescriptor(saved);
      if (!mounted) return;
      setState(() {
        _descriptors = list;
        final form = _forms[saved.id];
        if (form != null) {
          form.syncDependencies(saved);
          if (saved.updateChannelUrl.isNotEmpty) {
            form.downloadUrlController.text = saved.updateChannelUrl;
          }
        }
        if (initial == null) {
          _hasManualSelection = true;
          _selectedCoreId = saved.id;
        }
      });
      widget.onDescriptorsChanged?.call(list);
      showTopSnackBar(
        context,
        SnackBar(
          content: UiText(
            initial == null ? '已添加内核：${saved.id}' : '已保存内核配置：${saved.id}',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        showTopSnackBar(context, SnackBar(content: UiText('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addMclashPreset() async {
    setState(() => _busy = true);
    try {
      final list =
          await _service.saveCoreDescriptor(CoreDescriptor.mclashPreset);
      if (!mounted) return;
      setState(() {
        _descriptors = list;
        _hasManualSelection = true;
        _selectedCoreId = CoreDescriptor.mclashPreset.id;
      });
      widget.onDescriptorsChanged?.call(list);
      showTopSnackBar(
        context,
        const SnackBar(content: UiText('已添加 mclash 预设模板')),
      );
    } catch (error) {
      if (mounted) {
        showTopSnackBar(context, SnackBar(content: UiText('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _restoreDefaults() {
    final selected = _selectedDescriptor;
    if (selected == null) return;
    setState(() {
      final form = _formFor(selected);
      form.downloadUrlController.text = selected.updateChannelUrl;
      form.mirrorUrlController.text = selected.mirrorUrl;
      form.useMirror = selected.useMirror;
      form.message = null;
    });
    showTopSnackBar(
      context,
      const SnackBar(content: UiText('已恢复默认')),
    );
  }

  Future<void> _removeCore(CoreDescriptor descriptor) async {
    setState(() => _busy = true);
    try {
      await _service.deleteCustomCore(descriptor.id);
      _forms.remove(descriptor.id)?.dispose();
      await _loadDescriptors();
      if (mounted) {
        showTopSnackBar(
          context,
          SnackBar(content: UiText('已删除内核：${descriptor.id}')),
        );
      }
    } catch (error) {
      if (mounted) {
        showTopSnackBar(context, SnackBar(content: UiText('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check(CoreDescriptor descriptor) async {
    final form = _formFor(descriptor);
    setState(() => _busy = true);
    try {
      final info = await _service.checkCoreUpdate(
        coreId: descriptor.id,
        downloadUrl: form.downloadUrlController.text.trim(),
        useMirror: form.useMirror,
        mirrorUrl: form.mirrorUrlController.text.trim(),
      );
      if (info.containsKey('currentIsPrerelease')) {
        await _loadDescriptors();
      }
      if (mounted) {
        setState(() {
          form.info = {...?form.info, ...info};
          form.message = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => form.message = '检测失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _update(CoreDescriptor descriptor) async {
    final form = _formFor(descriptor);
    setState(() {
      _busy = true;
      _updating = true;
      form.message = null;
    });
    try {
      final status = await _service.getProxyStatus();
      if (status == ProxyStatus.starting || status == ProxyStatus.stopping) {
        throw StateError('代理正在启动或停止，请稍后再更新内核');
      }
      final depUpdates = <String, Map<String, String>>{};
      for (final dep in descriptor.dependencies) {
        final ctrl = form.dependencyControllers[dep.fileName];
        final url = ctrl?.urlController.text.trim() ?? '';
        if (url.isNotEmpty) {
          depUpdates[dep.fileName] = {
            'downloadUrl': url,
            'expectedSha256': ctrl?.sha256Controller.text.trim() ?? '',
          };
        }
      }
      final info = await _service.updateCore(
        coreId: descriptor.id,
        downloadUrl: form.downloadUrlController.text.trim(),
        useMirror: form.useMirror,
        mirrorUrl: form.mirrorUrlController.text.trim(),
        expectedSha256: form.sha256Controller.text.trim(),
        dependencyUpdates: depUpdates,
      );
      await _loadDescriptors();
      if (!mounted) return;
      final isActive = info['active'] == true;
      setState(() {
        form.info = {
          ...?form.info,
          'currentVersion': info['version'],
          'latestVersion': info['version'],
          if (info.containsKey('currentIsPrerelease'))
            'currentIsPrerelease': info['currentIsPrerelease'],
          if (info.containsKey('installedDependencies'))
            'installedDependencies': info['installedDependencies'],
        };
        final shaNote =
            info['sha256Verified'] == false ? '（未提供 SHA-256 校验值）' : '';
        form.message = info['updated'] == true
            ? (isActive && status == ProxyStatus.running
                ? '内核已更新，代理服务已重启$shaNote'
                : '内核更新完成$shaNote')
            : (descriptor.includePrereleases ? '当前已是最新版本' : '当前已是最新稳定版');
      });
    } catch (error) {
      if (mounted) {
        setState(() => form.message = '${descriptor.id} 内核更新失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _updating = false;
        });
      }
    }
  }

  Future<void> _updateDependency(
    CoreDescriptor descriptor,
    CoreDependency dependency,
  ) async {
    final form = _formFor(descriptor);
    final ctrl = form.dependencyControllers[dependency.fileName];
    final url = ctrl?.urlController.text.trim() ?? '';
    if (url.isEmpty) {
      setState(() => form.message = '请填写 ${dependency.fileName} 下载地址');
      return;
    }
    setState(() {
      _busy = true;
      _updating = true;
      form.message = null;
    });
    try {
      final info = await _service.updateCoreDependency(
        coreId: descriptor.id,
        fileName: dependency.fileName,
        downloadUrl: url,
        expectedSha256: ctrl?.sha256Controller.text.trim(),
        useMirror: form.useMirror,
        mirrorUrl: form.mirrorUrlController.text.trim(),
      );
      await _loadDescriptors();
      if (!mounted) return;
      setState(() {
        form.info = {
          ...?form.info,
          if (info.containsKey('installedDependencies'))
            'installedDependencies': info['installedDependencies'],
        };
        form.message = '${dependency.label} 更新完成';
      });
    } catch (error) {
      if (mounted) {
        setState(() => form.message = '${dependency.label} 更新失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _updating = false;
        });
      }
    }
  }

  Future<void> _probe(CoreDescriptor descriptor) async {
    final form = _formFor(descriptor);
    setState(() => _busy = true);
    try {
      final result = await _service.probeCoreCapabilities(descriptor.id);
      await _loadDescriptors();
      if (!mounted) return;
      final compat = CoreCompatibilityReport.fromMap(
        result['compatibility'] as Map<Object?, Object?>?,
      );
      setState(() {
        form.info = {
          ...?form.info,
          'compatibility': result['compatibility'],
          'verifiedCapabilities': result['verifiedCapabilities'],
        };
        form.message = compat.compatible ? '能力探测完成，当前配置兼容' : '能力探测完成，发现不兼容项';
      });
    } catch (error) {
      if (mounted) setState(() => form.message = '能力探测失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _panelCard(CoreDescriptor descriptor) {
    final form = _formFor(descriptor);
    final rawDeps = form.info?['installedDependencies'];
    final installedDeps = rawDeps is Map
        ? rawDeps.map((k, v) => MapEntry(k.toString(), v == true))
        : descriptor.installedDependencies;
    final rawCompat = form.info?['compatibility'];
    final compat = rawCompat is Map
        ? CoreCompatibilityReport.fromMap(rawCompat)
        : descriptor.compatibility;
    return PulseSettingsGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: context.tr('编辑内核配置'),
                    icon: const Icon(Icons.tune_rounded, size: 20),
                    onPressed: _busy
                        ? null
                        : () => _addOrEditDescriptor(initial: descriptor),
                  ),
                  if (!descriptor.bundled && !descriptor.active)
                    IconButton(
                      tooltip: context.tr('删除'),
                      icon: Icon(
                        Icons.delete_outline,
                        size: 20,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      onPressed: _busy ? null : () => _removeCore(descriptor),
                    ),
                ],
              ),
              Builder(builder: (context) {
                final verifiedCaps = form.info?['verifiedCapabilities'] is Map
                    ? CoreVerifiedCapabilities.fromMap(
                        form.info!['verifiedCapabilities']
                            as Map<Object?, Object?>?,
                      )
                    : descriptor.verifiedCapabilities;
                final currentVersion =
                    form.info?['currentVersion']?.toString() ??
                        descriptor.currentVersion;
                final isPrerelease = descriptor.installed &&
                    ((form.info?['currentIsPrerelease'] as bool?) ??
                        verifiedCaps.detectedPrerelease ??
                        isPrereleaseVersion(currentVersion));
                return CoreUpdatePanel(
                  coreLabel: descriptor.id,
                  executableName: descriptor.executableName,
                  capabilities: descriptor.capabilities,
                  verifiedCapabilities: verifiedCaps,
                  compatibility: compat,
                  currentVersion: currentVersion,
                  latestVersion: form.info?['latestVersion']?.toString() ??
                      descriptor.latestCheckedVersion,
                  installed: descriptor.installed,
                  active: descriptor.active,
                  isPrerelease: isPrerelease,
                  busy: _busy,
                  updating: _updating,
                  proxyEnabled: _proxyEnabled,
                  message: form.message,
                  downloadUrlController: form.downloadUrlController,
                  mirrorUrlController: form.mirrorUrlController,
                  sha256Controller: form.sha256Controller,
                  dependencies: descriptor.dependencies,
                  installedDependencies: installedDeps,
                  dependencyControllers: form.dependencyControllers,
                  useMirror: form.useMirror,
                  onUseMirrorChanged: (value) =>
                      setState(() => form.useMirror = value),
                  onUpdateDependency: descriptor.dependencies.isEmpty
                      ? null
                      : (dep) => _updateDependency(descriptor, dep),
                  onProbe: () => _probe(descriptor),
                  onCheck: () => _check(descriptor),
                  onUpdate: () => _update(descriptor),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMclashPreset =
        _descriptors.any((d) => d.id.toLowerCase() == 'mclash');
    final selectedIndex = _selectedIndex;
    final selected = _selectedDescriptor;
    return ValueListenableBuilder<ProxyStatus>(
      valueListenable: widget.proxyStatus,
      builder: (context, status, _) => PopScope(
        canPop: !_busy,
        child: ManagementPanelShell(
          title: '内核管理',
          loading: _loading,
          activeIndex: selectedIndex,
          onSelect: (index) {
            if (index >= 0 && index < _descriptors.length) {
              setState(() {
                _hasManualSelection = true;
                _selectedCoreId = _descriptors[index].id;
              });
            }
          },
          pills: [
            for (final descriptor in _descriptors)
              ManagementPillItem(
                label: descriptor.id,
                highlighted: descriptor.active,
              ),
          ],
          actions: [
            ManagementToolbarButton(
              tooltip: '添加内核',
              icon: Icons.add_rounded,
              onPressed: _busy ? null : () => _addOrEditDescriptor(),
            ),
            PopupMenuButton<String>(
              popUpAnimationStyle: AnimationStyle.noAnimation,
              position: PopupMenuPosition.under,
              offset: const Offset(0, 6),
              elevation: 0,
              shadowColor: Colors.transparent,
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(
                fixedSize: const Size(48, 48),
                padding: EdgeInsets.zero,
              ),
              iconSize: 28,
              enabled: !_busy,
              tooltip: context.tr('更多操作'),
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                if (value == 'restore') _restoreDefaults();
                if (value == 'preset_mclash') _addMclashPreset();
              },
              itemBuilder: (context) => [
                if (!hasMclashPreset)
                  PopupMenuItem(
                    value: 'preset_mclash',
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.extension_outlined, size: 20),
                        const SizedBox(width: 11),
                        Flexible(
                          child: UiText(
                            '添加 mclash 模板',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                PopupMenuItem(
                  value: 'restore',
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.restore_rounded, size: 20),
                      const SizedBox(width: 11),
                      Flexible(
                        child: UiText(
                          '恢复默认',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          bodyBuilder: (context, topInset, bottomInset) {
            final side = MediaQuery.sizeOf(context).width < 380 ? 12.0 : 16.0;
            final padding =
                EdgeInsets.fromLTRB(side, topInset, side, bottomInset);
            if (selected == null) {
              return ListView(
                padding: padding,
                children: [
                  PulseSettingsGroup(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 28,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.memory_rounded,
                              size: 32,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(height: 10),
                            UiText(
                              '暂无可用内核，点击右上角添加。',
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              );
            }
            return ListView(
              padding: padding,
              children: [_panelCard(selected)],
            );
          },
        ),
      ),
    );
  }
}
