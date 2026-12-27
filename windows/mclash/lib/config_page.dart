import 'interface_strings.dart';
import 'browser_loading_overlay.dart';
import 'pulse_dashboard.dart';
import 'settings_sheet.dart';
import 'config_menu_settings.dart';
import 'proxy_group_icons_page.dart';
import 'config_qr_scanner.dart';
import 'config_qr_value.dart';
import 'dns_management.dart';
import 'subscription_changes.dart';
import 'dialog_typography.dart';
import 'app_appearance.dart';
import 'proxy_edit_access.dart';
import 'management_style.dart';
import 'mclash_refresh_indicator.dart';
import 'add_action_button.dart';
import 'config_management.dart'
    show configActionOrder, validateConfigGroupChains;
import 'proxy_chain.dart';
import 'proxy_chain_page.dart';
import 'config_management_page.dart';
import 'subscription_links.dart';
import 'subscription_management_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, rootBundle;
import 'node_link.dart';
import 'manual_node_edit.dart';
import 'add_node_page.dart';
import 'subscription_host.dart';
import 'subscription_host_dialog.dart';

import 'app_notice.dart';
import 'models.dart';
import 'native_proxy_service.dart';
import 'proxy_platform_service.dart';
import 'config_editor_page.dart';
import 'glass_style.dart';

enum _AddConfigAction { scan, clipboard, local, subscription }

class ConfigPage extends StatefulWidget {
  const ConfigPage(
      {super.key,
      required this.proxyRunning,
      this.service,
      this.proxyStatus,
      this.scanCode,
      this.menuPreferences});

  final ProxyPlatformService? service;

  final bool proxyRunning;
  final ConfigMenuPreferences? menuPreferences;
  final Future<String?> Function(BuildContext context)? scanCode;
  final ValueNotifier<ProxyStatus>? proxyStatus;

  @override
  State<ConfigPage> createState() => _ConfigPageState();
}

class _ConfigPageState extends State<ConfigPage> {
  late final ProxyPlatformService _service =
      widget.service ?? NativeProxyService.instance;

  List<ConfigProfile> _profiles = const [];
  bool _loading = true;
  bool _working = false;
  bool _readingConfig = false;
  bool _profilesExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ConfigPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.proxyRunning) _profilesExpanded = false;
  }

  Future<void> _load() async {
    try {
      var profiles = await _service.getConfigs();
      if (profiles.isNotEmpty &&
          !profiles.any((profile) => profile.active) &&
          !widget.proxyRunning) {
        await _service.selectConfig(profiles.first.id);
        profiles = await _service.getConfigs();
      }
      if (!mounted) return;
      setState(() {
        _profiles = profiles;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError(error);
    }
  }

  Future<void> _handleAdd(_AddConfigAction action) async {
    if (_loading || _working || _locked) return;

    switch (action) {
      case _AddConfigAction.scan:
        await _importLink(() => (widget.scanCode ?? scanConfigCode)(context));
        return;
      case _AddConfigAction.clipboard:
        await _importLink(() async {
          final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
          if (text == null || text.trim().isEmpty) {
            throw const FormatException('粘贴板没有可导入的文本');
          }
          return text;
        });
        return;
      case _AddConfigAction.local:
        await _importLocal();
        return;
      case _AddConfigAction.subscription:
        await _showSubscriptionEditor();
        return;
    }
  }

  bool get _locked =>
      _loading ||
      (widget.proxyStatus != null &&
          ![ProxyStatus.stopped, ProxyStatus.running]
              .contains(widget.proxyStatus!.value));

  Widget _watchAccess(Widget Function(BuildContext) builder) =>
      ProxyEditAccess.wrap(widget.proxyStatus, builder);

  bool _ensureEditable() => !_locked;

  bool get _proxyStopped => widget.proxyStatus != null
      ? widget.proxyStatus!.value == ProxyStatus.stopped
      : !widget.proxyRunning;

  bool _ensureStopped() {
    if (_proxyStopped) return true;
    _showError('请先停止代理再切换或删除配置');
    return false;
  }

  bool get _runtimeActive => widget.proxyStatus != null
      ? widget.proxyStatus!.value == ProxyStatus.running
      : widget.proxyRunning;

  void _savedNotice() {
    if (!mounted || !_runtimeActive) return;
    AppNotice.show(context, '配置已保存，下次启动代理生效');
  }

  Future<List<ConfigProfile>> _saveContent(
      {required String id, required String content}) async {
    final profiles = await _service.saveConfigContent(id: id, content: content);
    _savedNotice();
    return profiles;
  }

  Future<void> _importLink(Future<String?> Function() readLink) async {
    try {
      final raw = await readLink();
      if (!mounted || raw == null || _working || !_ensureEditable()) return;
      final link = parseConfigQrValue(raw);
      final current = _profiles.where((profile) => profile.active).firstOrNull;
      if (link.node case final node?) {
        setState(() => _working = true);
        try {
          final content = current == null
              ? await _service.getDefaultConfigContent()
              : await _service.getConfigContent(current.id);
          final updated = addNodeLink(content, node);
          final profiles = current == null
              ? await _service.createConfigContent(updated)
              : await _saveContent(id: current.id, content: updated);
          if (!mounted) return;
          setState(() => _profiles = profiles);
          if (!_runtimeActive) AppNotice.show(context, '节点已添加');
        } finally {
          if (mounted) setState(() => _working = false);
        }
        return;
      }

      final url = link.subscription!;
      if (current != null && _airportLinks(current).contains(url)) {
        throw const FormatException('订阅链接重复');
      }
      final name = link.name!;
      await _applyAirportChange(
        () => current == null
            ? _service.addSubscription(
                name: defaultSubscriptionProfileName,
                url: url,
                subscriptionNames: {url: name})
            : _service.editSubscriptionAirport(current.id,
                name: name, url: url),
        message: '机场已添加',
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _importLocal() async {
    try {
      setState(() => _working = true);
      String? previousActiveId;
      for (final profile in _profiles) {
        if (profile.active) previousActiveId = profile.id;
      }
      final profiles = await _service.importConfigs();
      if (!mounted) return;
      setState(() => _profiles = profiles);
      String? activeId;
      for (final profile in profiles) {
        if (profile.active) activeId = profile.id;
      }
      if (activeId != null && activeId != previousActiveId) {
        AppNotice.show(context, '配置已导入并自动选中');
      }
    } catch (error) {
      if (!mounted) return;
      if (!error.toString().contains('未选择配置文件')) {
        _showError(error);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showSubscriptionEditor() async {
    if (!_ensureEditable()) return;
    final subscriptions =
        _profiles.where((profile) => profile.isSubscription).toList();
    final profile = subscriptions.isEmpty
        ? null
        : subscriptions.firstWhere((profile) => profile.active,
            orElse: () => subscriptions.first);
    await _showAirportDialog(profile);
  }

  Future<void> _select(ConfigProfile profile) async {
    if (profile.active || !_ensureStopped()) return;
    try {
      setState(() => _working = true);
      await _service.selectConfig(profile.id);
      await _load();
      if (mounted) setState(() => _profilesExpanded = false);
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _delete(ConfigProfile profile) async {
    if (!_ensureStopped()) return;
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) =>
              _watchAccess((dialogContext) => DialogTypography(
                      child: AlertDialog(
                    title: const UiText('删除配置'),
                    content: UiText(
                        '确定删除“${dialogContext.configProfileLabel(profile)}”吗？'),
                    actions: [
                      DestructiveActionButton(
                        onPressed: !_proxyStopped
                            ? null
                            : () => Navigator.of(dialogContext).pop(true),
                        child: const UiText('删除'),
                      ),
                    ],
                  ))),
        ) ??
        false;
    if (!confirmed || !mounted || !_ensureStopped()) return;

    try {
      setState(() => _working = true);
      final profiles = await _service.deleteConfig(profile.id);
      if (!mounted) return;
      setState(() => _profiles = profiles);
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showConfigDetails(ConfigProfile profile) async {
    if (_locked) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
            builder: (_) => _watchAccess((_) => ConfigEditorPage(
                profile: profile,
                service: _service,
                proxyStatus: widget.proxyStatus))),
      );
      return;
    }

    final colors = Theme.of(context).colorScheme;
    final glass = !InterfaceTheme.isStandard(context) &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: !glass,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      builder: (sheetContext) => glassModalSheetFrame(sheetContext,
          child: DialogTypography(
              child: _watchAccess((sheetContext) => SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: profile.active
                                      ? colors.primaryContainer
                                      : colors.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                child: Icon(
                                  profile.isSubscription
                                      ? Icons.cloud_outlined
                                      : Icons.description_outlined,
                                  color: profile.active
                                      ? colors.onPrimaryContainer
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      context.configProfileLabel(profile),
                                      style: InterfaceTheme.isStandard(
                                              sheetContext)
                                          ? Theme.of(sheetContext)
                                              .textTheme
                                              .titleMedium
                                          : Theme.of(sheetContext)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w600,
                                              ),
                                    ),
                                    const SizedBox(height: 4),
                                    UiText(
                                      profile.isSubscription
                                          ? '机场订阅'
                                          : '本地 YAML 配置',
                                      style: TextStyle(
                                          color: colors.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                              if (profile.active)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.primaryContainer,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: UiText(
                                    '当前使用',
                                    style: TextStyle(
                                      color: colors.onPrimaryContainer,
                                      fontWeight: FontWeight.normal,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (profile.isSubscription &&
                              profile.url != null) ...[
                            const SizedBox(height: 18),
                            const UiText(
                              '订阅链接',
                              style: TextStyle(fontWeight: FontWeight.normal),
                            ),
                            const SizedBox(height: 6),
                            SelectableText(
                              profile.url!,
                              style: TextStyle(
                                  color: colors.onSurfaceVariant, height: 1.4),
                            ),
                          ],
                          const SizedBox(height: 18),
                          UiText(
                            _locked
                                ? '代理运行中：当前页面仅供查看，停止代理后可切换或管理配置。'
                                : '点击非当前配置可切换，长按可管理。',
                            style: TextStyle(
                                color: colors.onSurfaceVariant, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  )))),
    );
  }

  Future<void> _renameProfile(ConfigProfile profile) async {
    if (!_ensureEditable()) return;

    final controller = TextEditingController(text: profile.name);
    String? validationMessage;

    final route = DialogRoute<bool>(
      context: context,
      builder: (dialogContext) => _watchAccess((dialogContext) =>
          StatefulBuilder(
            builder: (dialogContext, setDialogState) =>
                _watchAccess((dialogContext) => DialogTypography(
                        child: AlertDialog(
                      title: const UiText('配置名称'),
                      content: TextField(
                        style: Theme.of(dialogContext).textTheme.bodyMedium,
                        enabled: !_locked,
                        controller: controller,
                        autofocus: true,
                        decoration:
                            managementFieldDecoration(dialogContext, '名称')
                                .copyWith(
                                    errorText: dialogContext
                                        .trOptional(validationMessage)),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) {
                          if (_locked) return;
                          if (controller.text.trim().isEmpty) {
                            setDialogState(() => validationMessage = '请输入配置名称');
                            return;
                          }
                          Navigator.of(dialogContext).pop(true);
                        },
                      ),
                      actions: [
                        FilledButton(
                          onPressed: _locked
                              ? null
                              : () {
                                  if (controller.text.trim().isEmpty) {
                                    setDialogState(
                                        () => validationMessage = '请输入配置名称');
                                    return;
                                  }
                                  Navigator.of(dialogContext).pop(true);
                                },
                          child: const UiText('保存'),
                        ),
                      ],
                    ))),
          )),
    );
    final shouldSave =
        await Navigator.of(context, rootNavigator: true).push(route) ?? false;
    await route.completed;

    final name = controller.text.trim();
    controller.dispose();
    if (!shouldSave) return;

    try {
      setState(() => _working = true);
      if (!_ensureEditable()) return;
      final profiles = await _service.renameConfig(id: profile.id, name: name);
      _savedNotice();
      if (!mounted) return;
      setState(() => _profiles = profiles);
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _manageConfiguration(
      ConfigProfile profile, ConfigManagementMode mode) async {
    if (!_ensureEditable()) return;
    try {
      setState(() {
        _working = true;
        _readingConfig = true;
      });
      final content = await _service.getConfigContent(profile.id);
      if (!mounted) return;
      setState(() {
        _working = false;
        _readingConfig = false;
      });
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => _watchAccess((_) => ConfigManagementPage(
                content: content,
                mode: mode,
                loadDefaultConfig: () =>
                    rootBundle.loadString('assets/default-config.yaml'),
                onSave: (value) async {
                  if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                  await _saveContent(id: profile.id, content: value);
                },
              ))));
      if (mounted) await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
  }

  Future<void> _manageDns(ConfigProfile profile) async {
    if (!_ensureEditable()) return;
    try {
      setState(() {
        _working = true;
        _readingConfig = true;
      });
      final content = await _service.getConfigContent(profile.id);
      if (!mounted) return;
      setState(() {
        _working = false;
        _readingConfig = false;
      });
      final saved = await showDnsManagementDialog(
        context: context,
        content: content,
        onSave: (text) async {
          if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
          final latest = await _service.getConfigContent(profile.id);
          await _saveContent(
              id: profile.id, content: updateConfigDns(latest, text));
        },
      );
      if (saved && mounted) await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
  }

  Future<void> _editSubscriptionHost(ConfigProfile profile) async {
    if (!_ensureEditable()) return;
    try {
      setState(() {
        _working = true;
        _readingConfig = true;
      });
      final content = await _service.getConfigContent(profile.id);
      if (!mounted) return;
      setState(() {
        _working = false;
        _readingConfig = false;
      });
      final saved = await showSubscriptionHostDialog(
        context: context,
        proxyStatus: widget.proxyStatus,
        initialHost: readSubscriptionHost(content),
        onSave: (value) async {
          final latest = await _service.getConfigContent(profile.id);
          if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
          await _saveContent(
            id: profile.id,
            content: editSubscriptionHost(latest, value),
          );
        },
      );
      if (saved && mounted) await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
  }

  Future<void> _addNode(ConfigProfile profile) async {
    if (!_ensureEditable()) return;
    try {
      setState(() {
        _working = true;
        _readingConfig = true;
      });
      final content = await _service.getConfigContent(profile.id);
      if (!mounted) return;
      setState(() {
        _working = false;
        _readingConfig = false;
      });
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _watchAccess((_) => AddNodePage(
              nodes: savedManualNodeNames(content),
              onReadNode: (name) async {
                final latest = await _service.getConfigContent(profile.id);
                final host = readSubscriptionHost(latest);
                final node = name == null ? null : readManualNode(latest, name);
                return (
                  node,
                  host.isNotEmpty || node == null || !usesSubscriptionHost(node)
                      ? host
                      : transportHost(node) ?? ''
                );
              },
              onSaveNode: (node, original) async {
                final latest = await _service.getConfigContent(profile.id);
                if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                final updated =
                    saveManualNode(latest, node, original: original);
                await _saveContent(id: profile.id, content: updated);
                return savedManualNodeNames(updated);
              },
              onReorder: (order) async {
                final latest = await _service.getConfigContent(profile.id);
                final updated = reorderManualNodes(latest, order);
                if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                await _saveContent(id: profile.id, content: updated);
                return savedManualNodeNames(updated);
              },
              onDelete: (name) async {
                final latest = await _service.getConfigContent(profile.id);
                final updated = deleteManualNode(latest, name);
                if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                await _saveContent(id: profile.id, content: updated);
                return savedManualNodeNames(updated);
              },
              onSave: (link) async {
                final content = await _service.getConfigContent(profile.id);
                final updated = addNodeLink(content, link);
                if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                await _saveContent(id: profile.id, content: updated);
                return savedManualNodeNames(updated);
              },
            )),
      ));
      if (mounted) await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
  }

  Future<void> _editProxyChain(ConfigProfile profile) async {
    if (!_ensureEditable()) return;
    try {
      setState(() {
        _working = true;
        _readingConfig = true;
      });
      final content = await _service.getConfigContent(profile.id);
      if (savedProxyNodeNames(content).length < 2) {
        throw const FormatException('请先保存至少两个节点');
      }
      if (!mounted) return;
      setState(() {
        _working = false;
        _readingConfig = false;
      });
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => _watchAccess((_) => ProxyChainPage(
                content: content,
                onSave: (next) async {
                  if (!_ensureEditable()) throw StateError('配置正在加载，请稍后再试');
                  validateConfigGroupChains(next);
                  await _saveContent(id: profile.id, content: next);
                },
              ))));
      if (mounted) await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
  }

  Future<void> _returnToActions(ConfigProfile profile) async {
    if (!mounted) return;
    for (final current in _profiles) {
      if (current.id == profile.id) {
        await _showActions(current);
        return;
      }
    }
  }

  Future<void> _applyAirportChange(
      Future<List<ConfigProfile>> Function() operation,
      {String? message,
      String? updatedProfileId}) async {
    if (!_ensureEditable()) return;
    setState(() => _working = true);
    try {
      final before = updatedProfileId == null
          ? null
          : await _service.getConfigContent(updatedProfileId);
      final profiles = await operation();
      if (!mounted) return;
      setState(() => _profiles = profiles);
      if (updatedProfileId != null && before != null) {
        final after = await _service.getConfigContent(updatedProfileId);
        if (!mounted) return;
        setState(() => _working = false);
        _savedNotice();
        await showSubscriptionChanges(context,
            message: message ?? '订阅更新成功',
            changes: SubscriptionChanges.compare(before, after));
      } else {
        AppNotice.show(context, message ?? '已保存');
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _removeAirport(ConfigProfile profile, String link) async {
    if (!_ensureEditable()) return;
    final links = subscriptionLinks(profile.url ?? '');
    final deletesProfile = links.length == 1;
    if (deletesProfile && !_ensureStopped()) return;
    final name =
        context.subscriptionProviderLabel(profile, link, links.indexOf(link));
    final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) =>
                _watchAccess((dialogContext) => DialogTypography(
                        child: AlertDialog(
                      title: const UiText('删除机场'),
                      content: UiText(
                          '确定删除“$name”吗？${deletesProfile ? '\n这是最后一个机场，会同时删除该配置。' : ''}'),
                      actions: [
                        DestructiveActionButton(
                            onPressed: _locked ||
                                    (deletesProfile && !_proxyStopped)
                                ? null
                                : () => Navigator.of(dialogContext).pop(true),
                            child: const UiText('删除')),
                      ],
                    )))) ??
        false;
    if (!confirmed || !mounted) return;
    if (deletesProfile && !_ensureStopped()) return;
    await _applyAirportChange(() => deletesProfile
        ? _service.deleteConfig(profile.id)
        : _service.editSubscriptionAirport(profile.id, oldUrl: link));
  }

  Future<void> _showAirportDialog(ConfigProfile? profile,
      {String? link}) async {
    if (!_ensureEditable()) return;
    final links =
        profile == null ? <String>[] : subscriptionLinks(profile.url ?? '');
    final index = link == null ? links.length : links.indexOf(link);
    final nameController = TextEditingController(
        text: link == null ? '' : profile!.subscriptionNameFor(link, index));
    final urlController = TextEditingController(text: link ?? '');
    var resolveDomains = profile?.subscriptionResolveDomains[link] ?? false;
    String? error;
    final route = DialogRoute<String>(
        context: context,
        builder: (dialogContext) => _watchAccess((dialogContext) =>
            StatefulBuilder(
              builder: (dialogContext, setDialogState) =>
                  _watchAccess((dialogContext) => DialogTypography(
                          child: AlertDialog(
                        title: UiText(link == null ? '添加机场' : '编辑机场'),
                        insetPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 24),
                        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 20),
                        actionsPadding:
                            const EdgeInsets.fromLTRB(20, 8, 20, 12),
                        shape: pulseDialogShape(dialogContext, radius: 16),
                        content: SizedBox(
                            width: 420,
                            child: SingleChildScrollView(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    title: const UiText('节点域名转 IP',
                                        style: TextStyle(fontSize: 14)),
                                    subtitle: const UiText('更新时解析，失败保留域名',
                                        style: TextStyle(fontSize: 12)),
                                    value: resolveDomains,
                                    onChanged: _locked
                                        ? null
                                        : (value) => setDialogState(
                                            () => resolveDomains = value),
                                  ),
                                  TextField(
                                      style: Theme.of(dialogContext)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                              fontSize: 14,
                                              fontWeight: FontWeight.normal),
                                      enabled: !_locked,
                                      controller: nameController,
                                      decoration: managementFieldDecoration(
                                          dialogContext, '机场名称')),
                                  const SizedBox(height: 12),
                                  TextField(
                                      style: Theme.of(dialogContext)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                              fontSize: 14,
                                              fontWeight: FontWeight.normal),
                                      enabled: !_locked,
                                      controller: urlController,
                                      decoration: managementFieldDecoration(
                                              dialogContext, '订阅链接')
                                          .copyWith(
                                              hintText: 'https://...',
                                              hintStyle:
                                                  const TextStyle(fontSize: 12),
                                              errorText: dialogContext
                                                  .trOptional(error),
                                              errorStyle: const TextStyle(
                                                  fontSize: 12)),
                                      keyboardType: TextInputType.url,
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      smartDashesType: SmartDashesType.disabled,
                                      smartQuotesType:
                                          SmartQuotesType.disabled),
                                ]))),
                        actions: [
                          FilledButton(
                              style: FilledButton.styleFrom(
                                  textStyle: Theme.of(dialogContext)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                          fontSize: 14,
                                          fontWeight: FontWeight.normal)),
                              onPressed: _locked
                                  ? null
                                  : () {
                                      try {
                                        if (nameController.text
                                            .trim()
                                            .isEmpty) {
                                          throw const FormatException(
                                              '请输入机场名称');
                                        }
                                        final entered = subscriptionLinks(
                                            urlController.text);
                                        if (entered.length != 1) {
                                          throw const FormatException(
                                              '每个机场只能有一个订阅链接');
                                        }
                                        if (links.any((other) =>
                                            other != link &&
                                            other == entered.single)) {
                                          throw const FormatException('订阅链接重复');
                                        }
                                        Navigator.of(dialogContext).pop('save');
                                      } on FormatException catch (failure) {
                                        setDialogState(
                                            () => error = failure.message);
                                      }
                                    },
                              child: UiText(link == null ? '添加' : '保存')),
                        ],
                      ))),
            )));
    final action = await Navigator.of(context, rootNavigator: true).push(route);
    await route.completed;
    final name = nameController.text.trim();
    final url = urlController.text.trim();
    nameController.dispose();
    urlController.dispose();
    if (!mounted) return;
    if (action == 'save' && _ensureEditable()) {
      await _applyAirportChange(
          () => profile == null
              ? _service.addSubscription(
                  name: defaultSubscriptionProfileName,
                  url: url,
                  subscriptionNames: {url: name},
                  subscriptionResolveDomains: {url: resolveDomains})
              : _service.editSubscriptionAirport(profile.id,
                  oldUrl: link,
                  name: name,
                  url: url,
                  resolveDomains: resolveDomains),
          message: link == null ? '机场已添加' : '已保存');
    }
  }

  Widget _subscriptionPanel(ConfigProfile profile) {
    ConfigProfile? latestProfile() {
      for (final current in _profiles) {
        if (current.id == profile.id) return current;
      }
      return null;
    }

    return _watchAccess((_) => SubscriptionManagementPage(
          key: ValueKey(profile.id),
          profile: profile,
          proxyRunning: _locked,
          onEdit: (current, link) async {
            await _showAirportDialog(current, link: link);
            return latestProfile();
          },
          onUpdate: (current, link) async {
            final links = subscriptionLinks(current.url ?? '');
            final name = context.subscriptionProviderLabel(
              current,
              link,
              links.indexOf(link),
            );
            await _applyAirportChange(
              () => _service.refreshSubscription(current.id, url: link),
              updatedProfileId: current.id,
              message: '“$name”已更新',
            );
            return latestProfile();
          },
          onDelete: (current, link) async {
            await _removeAirport(current, link);
            return latestProfile();
          },
          onReorder: (current, order) async {
            await _applyAirportChange(() =>
                _service.editSubscriptionAirport(current.id, order: order));
            return latestProfile();
          },
        ));
  }

  Future<void> _showActions(ConfigProfile profile) async {
    if (_working) return;
    var orderedActions = configActionOrder('');
    var hidden = ConfigMenuAction.defaultHidden;
    setState(() {
      _working = true;
      _readingConfig = true;
    });
    try {
      hidden = await widget.menuPreferences?.load() ?? hidden;
      final content = await _service.getConfigContent(profile.id);
      orderedActions = configActionOrder(content);
    } catch (_) {
      // Keep management available when a profile file is missing or unreadable.
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _readingConfig = false;
        });
      }
    }
    if (!mounted) return;
    final actionsByName = ConfigMenuAction.values.asNameMap();
    final editingActions = [
      for (final name in orderedActions) ...[
        if (actionsByName[name] case final action?) action,
        if (name == 'groups') ConfigMenuAction.groupIcons,
      ],
    ]
        .where((action) =>
            !hidden.contains(action) &&
            (action != ConfigMenuAction.host || profile.isSubscription))
        .toList();
    final maintenanceActions = [
      ConfigMenuAction.rename,
      if (!profile.isSubscription) ConfigMenuAction.editContent,
      ConfigMenuAction.runtime,
      ConfigMenuAction.delete,
    ].where((action) => !hidden.contains(action)).toList();

    Widget menuTile(BuildContext sheetContext, ConfigMenuAction action) =>
        ManagementMenuTile(
          title: action.label,
          icon: action.icon,
          destructive: action == ConfigMenuAction.delete,
          enabled: switch (action) {
            ConfigMenuAction.runtime => true,
            ConfigMenuAction.delete => !_locked,
            _ => !_locked,
          },
          onTap: () => Navigator.of(sheetContext).pop(action.name),
        );
    final glass = !InterfaceTheme.isStandard(context) &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: !glass,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      isScrollControlled: true,
      builder: (sheetContext) => glassModalSheetFrame(sheetContext,
          child: DialogTypography(
              child: _watchAccess((sheetContext) => SafeArea(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight:
                              MediaQuery.sizeOf(sheetContext).height * 0.85),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final action in editingActions)
                              menuTile(sheetContext, action),
                            if (editingActions.isNotEmpty &&
                                maintenanceActions.isNotEmpty)
                              const Divider(height: 1),
                            for (final action in maintenanceActions)
                              menuTile(sheetContext, action),
                            if (editingActions.isEmpty &&
                                maintenanceActions.isEmpty)
                              const ListTile(title: UiText('暂无显示的菜单项')),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  )))),
    );

    if (!mounted) return;
    switch (action) {
      case 'groupIcons':
        if (!_ensureEditable()) return;
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => ProxyGroupIconsPage(
            profileId: profile.id,
            loadProfiles: _service.getConfigs,
            loadContent: _service.getConfigContent,
            saveContent: (id, content) async {
              await _service.saveConfigContent(id: id, content: content);
            },
            running: () =>
                widget.proxyStatus?.value == ProxyStatus.running ||
                widget.proxyStatus == null && widget.proxyRunning,
          ),
        ));
        if (!mounted) return;
        await _load();
        await _returnToActions(profile);
        return;
      case 'dns':
        await _manageDns(profile);
        await _returnToActions(profile);
        return;
      case 'rules':
      case 'groups':
        await _manageConfiguration(
            profile,
            action == 'rules'
                ? ConfigManagementMode.rules
                : ConfigManagementMode.groups);
        await _returnToActions(profile);
        return;

      case 'prependProxy':
        await _editProxyChain(profile);
        await _returnToActions(profile);
        return;
      case 'addNode':
        await _addNode(profile);
        await _returnToActions(profile);
        return;
      case 'host':
        await _editSubscriptionHost(profile);
        await _returnToActions(profile);
        return;
      case 'select':
        await _select(profile);
        return;
      case 'runtime':
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ConfigEditorPage(
                profile: profile,
                runtimeView: true,
                service: _service,
                proxyStatus: widget.proxyStatus),
          ),
        );
        return;
      case 'editContent':
        if (profile.isSubscription) return;
        if (!_ensureEditable()) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
              builder: (_) => _watchAccess((_) => ConfigEditorPage(
                  profile: profile,
                  service: _service,
                  proxyStatus: widget.proxyStatus))),
        );
        await _load();
        await _returnToActions(profile);
        return;
      case 'rename':
        await _renameProfile(profile);
        await _returnToActions(profile);
        return;
      case 'delete':
        await _delete(profile);
        await _returnToActions(profile);
        return;
    }
  }

  List<String> _airportLinks(ConfigProfile profile) {
    try {
      return subscriptionLinks(profile.url ?? '');
    } on FormatException {
      return const [];
    }
  }

  void _showError(Object error) {
    AppNotice.show(context, error.toString(), error: true);
  }

  List<ConfigProfile> get _displayProfiles => [
        ..._profiles.where((profile) => profile.active),
        ..._profiles.where((profile) => !profile.active),
      ];

  Widget _configCard(ConfigProfile profile,
      {bool stacked = false, Color? cardColor}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final standard = InterfaceTheme.isStandard(context);
    final description = profile.isSubscription
        ? context.tr('${_airportLinks(profile).length} 个机场')
        : context.tr('本地 YAML');
    final managementHint =
        stacked || _profiles.length == 1 ? context.tr(' · 点按管理') : '';
    final activeColor = theme.brightness == Brightness.dark
        ? const Color(0xFFA6D7B8)
        : const Color(0xFF367151);
    return Card(
        key: ValueKey('config-card-${profile.id}'),
        color: cardColor,
        child: InkWell(
          borderRadius: BorderRadius.circular(standard ? 12 : 20),
          onTap: _working
              ? null
              : () {
                  if (!stacked && profile.active && _profiles.length > 1) {
                    setState(() => _profilesExpanded = false);
                    return;
                  }
                  if (stacked || _profiles.length == 1) {
                    _showActions(profile);
                    return;
                  }
                  if (_locked || profile.active) {
                    _showConfigDetails(profile);
                  } else {
                    _select(profile);
                  }
                },
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: standard ? 16 : 14, vertical: 12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ConstrainedBox(
                  constraints: BoxConstraints(
                      minHeight: (MediaQuery.textScalerOf(context)
                                      .scale(standard ? 16 : 14) *
                                  1.45 +
                              16)
                          .clamp(48, double.infinity)),
                  child: Row(children: [
                    Expanded(
                        child: Text(context.configProfileLabel(profile),
                            style: standard
                                ? theme.textTheme.titleMedium
                                : theme.textTheme.bodyMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis)),
                    if (stacked)
                      TextButton(
                        key: const ValueKey('toggle-config-stack'),
                        style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            textStyle:
                                standard ? null : theme.textTheme.bodyMedium),
                        onPressed: _working || widget.proxyRunning
                            ? null
                            : () => setState(() => _profilesExpanded = true),
                        child: UiText('展开 (${_profiles.length})'),
                      ),
                    if (!stacked && _profiles.length > 1)
                      IconButton(
                        tooltip: context.tr('管理配置'),
                        icon: const Icon(Icons.more_horiz, size: 20),
                        onPressed:
                            _working ? null : () => _showActions(profile),
                      ),
                  ])),
              const SizedBox(height: 4),
              ConstrainedBox(
                  constraints: BoxConstraints(
                      minHeight: MediaQuery.textScalerOf(context)
                              .scale(standard ? 14 : 12) *
                          1.45),
                  child: Row(children: [
                    Expanded(
                      child: Text('$description$managementHint',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: standard
                              ? theme.textTheme.bodyMedium
                                  ?.copyWith(color: colors.onSurfaceVariant)
                              : theme.textTheme.bodySmall),
                    ),
                    if (profile.active) ...[
                      const SizedBox(width: 8),
                      UiText('当前使用',
                          style: standard
                              ? theme.textTheme.labelMedium
                                  ?.copyWith(color: activeColor)
                              : TextStyle(fontSize: 12, color: activeColor)),
                    ],
                  ])),
            ]),
          ),
        ));
  }

  Widget _configCards() {
    final profiles = _displayProfiles;
    if (profiles.length == 1) return _configCard(profiles.first);
    if (_profilesExpanded && !widget.proxyRunning) {
      return Column(children: [
        for (var i = 0; i < profiles.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _configCard(profiles[i]),
        ],
      ]);
    }
    if (InterfaceTheme.isStandard(context)) {
      return KeyedSubtree(
        key: const ValueKey('config-profile-stack'),
        child: _configCard(profiles.first, stacked: true),
      );
    }
    final depth = (profiles.length - 1).clamp(0, 2).toInt();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final baseCardColor = theme.cardTheme.color ?? colors.surfaceContainerLow;
    final topCardColor = baseCardColor.a < 1.0
        ? Color.alphaBlend(baseCardColor, colors.surface)
        : baseCardColor;
    return Stack(key: const ValueKey('config-profile-stack'), children: [
      for (var layer = depth; layer > 0; layer--)
        Positioned(
          left: layer * 10.0,
          right: layer * 10.0,
          top: layer * 7.0 + 10.0,
          bottom: (depth - layer) * 7.0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh.withValues(
                alpha:
                    dark ? (layer == 2 ? .55 : .85) : (layer == 2 ? .50 : .82),
              ),
              borderRadius: BorderRadius.circular(20.0 - layer * 2.0),
              border: Border.all(
                color: colors.outlineVariant
                    .withValues(alpha: layer == 2 ? .45 : .72),
              ),
            ),
          ),
        ),
      Padding(
        padding: EdgeInsets.only(bottom: depth * 7.0),
        child: _configCard(
          profiles.first,
          stacked: true,
          cardColor: topCardColor,
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      if (_profiles.isEmpty)
        Card(
            child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
          child: Column(children: [
            UiText('尚未添加配置',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.normal)),
            const SizedBox(height: 6),
            UiText('使用“＋”添加本地配置或机场配置',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        )),
      if (_profiles.isNotEmpty) ...[
        _configCards(),
        const SizedBox(height: 10),
      ],
      for (final profile in _profiles)
        if (profile.active &&
            profile.isSubscription &&
            _airportLinks(profile).isNotEmpty) ...[
          const PulseSectionLabel('机场订阅', fontWeight: FontWeight.normal),
          _subscriptionPanel(profile),
        ],
    ];
    return Scaffold(
      body: BrowserLoadingOverlay(
        active: _working && !_readingConfig,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : MclashRefreshIndicator(
                edgeOffset: PulseScrollingPage.topInsetOf(context),
                onRefresh: _load,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                          MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
                          PulseScrollingPage.topInsetOf(context),
                          MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
                          floatingActionBottomPadding(context, 88,
                                  includeBottomBar: false) +
                              MediaQuery.paddingOf(context).bottom),
                      sliver: SliverList.list(children: cards),
                    ),
                    const PulseCollapseSlack(),
                  ],
                ),
              ),
      ),
      floatingActionButtonLocation: floatingActionLocation(context),
      floatingActionButton: _addButton(),
    );
  }

  Widget _addButton() => PopupMenuButton<_AddConfigAction>(
        popUpAnimationStyle: AnimationStyle.noAnimation,
        elevation: 0,
        shadowColor: Colors.transparent,
        borderRadius: InterfaceTheme.isStandard(context)
            ? null
            : AddActionIcon.borderRadius,
        enabled: !_working && !_locked,
        tooltip: context.tr('添加配置'),
        onSelected: _handleAdd,
        offset: const Offset(0, -224),
        itemBuilder: (context) {
          final style = InterfaceTheme.isStandard(context)
              ? null
              : Theme.of(context).textTheme.bodyMedium;
          return [
            PopupMenuItem(
              value: _AddConfigAction.scan,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.qr_code_scanner_rounded, size: 21),
                  const SizedBox(width: 11),
                  UiText('扫描二维码', style: style),
                ],
              ),
            ),
            PopupMenuItem(
              value: _AddConfigAction.clipboard,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.content_paste_rounded, size: 21),
                  const SizedBox(width: 11),
                  UiText('从粘贴板导入', style: style),
                ],
              ),
            ),
            PopupMenuItem(
              value: _AddConfigAction.local,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.file_open_outlined, size: 21),
                  const SizedBox(width: 11),
                  UiText('添加本地配置', style: style),
                ],
              ),
            ),
            PopupMenuItem(
              value: _AddConfigAction.subscription,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_download_outlined, size: 21),
                  const SizedBox(width: 11),
                  UiText('添加机场配置', style: style),
                ],
              ),
            ),
          ];
        },
        child: AddActionIcon(enabled: !_working && !_locked),
      );
}
