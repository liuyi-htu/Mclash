import 'package:flutter/material.dart';

import '../core/core_descriptor.dart';
import 'dialog_typography.dart';
import 'interface_strings.dart';
import 'management_style.dart';
import 'settings_sheet.dart';

export '../core/core_descriptor.dart'
    show
        CoreCapabilities,
        CoreCompatibilityReport,
        CoreDependency,
        CoreDescriptor,
        CoreVerifiedCapabilities,
        allRootProxyModes,
        allRootTunStacks,
        defaultCoreDownloadUrl,
        defaultCoreMirrorUrl,
        isPrereleaseVersion,
        reservedCoreFileNames;

class CoreDependencyControllers {
  CoreDependencyControllers({String url = '', String sha256 = ''})
      : urlController = TextEditingController(text: url),
        sha256Controller = TextEditingController(text: sha256);

  final TextEditingController urlController;
  final TextEditingController sha256Controller;

  void dispose() {
    urlController.dispose();
    sha256Controller.dispose();
  }
}

class _DependencyDraft {
  _DependencyDraft([CoreDependency? source])
      : fileName = TextEditingController(text: source?.fileName ?? ''),
        label = TextEditingController(text: source?.label ?? ''),
        downloadUrl = TextEditingController(text: source?.downloadUrl ?? ''),
        expectedSha256 =
            TextEditingController(text: source?.expectedSha256 ?? ''),
        requiredModes = Set<String>.from(source?.requiredForModes ?? const []),
        requiredStacks =
            Set<String>.from(source?.requiredForTunStacks ?? const []),
        requireSharedObject = source?.requireSharedObject ?? true,
        require16kAlignment = source?.require16kAlignment ?? true;

  final TextEditingController fileName;
  final TextEditingController label;
  final TextEditingController downloadUrl;
  final TextEditingController expectedSha256;
  final Set<String> requiredModes;
  final Set<String> requiredStacks;
  bool requireSharedObject;
  bool require16kAlignment;

  CoreDependency toDependency() => CoreDependency(
        fileName: fileName.text.trim(),
        label: label.text.trim(),
        downloadUrl: downloadUrl.text.trim(),
        expectedSha256: expectedSha256.text.trim(),
        requiredForModes: requiredModes.toList()..sort(),
        requiredForTunStacks: requiredStacks.toList()..sort(),
        requireSharedObject: requireSharedObject,
        require16kAlignment: require16kAlignment,
      );

  void dispose() {
    fileName.dispose();
    label.dispose();
    downloadUrl.dispose();
    expectedSha256.dispose();
  }
}

String? _extractGithubRepoFromUrl(String url) {
  final match = RegExp(
    r'^https://github\.com/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)(?:/|$)',
    caseSensitive: false,
  ).firstMatch(url.trim());
  return match?.group(1);
}

String _slugifyCoreId(String raw) {
  var value = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
  if (value == '.' || value == '..') value = '';
  return value;
}

String _autoCoreId(
  String displayName,
  String url,
  Set<String> existingIdsLower,
) {
  var base = _slugifyCoreId(displayName);
  if (base.isEmpty) {
    final repo = _extractGithubRepoFromUrl(url);
    if (repo != null) {
      base = _slugifyCoreId(repo.split('/').last);
    }
  }
  if (base.isEmpty) base = 'custom-core';
  if (!existingIdsLower.contains(base.toLowerCase())) return base;
  var index = 2;
  while (existingIdsLower.contains('$base-$index'.toLowerCase())) {
    index++;
  }
  return '$base-$index';
}

Future<CoreDescriptor?> showCoreDescriptorDialog(
  BuildContext context, {
  CoreDescriptor? initial,
  required Set<String> existingIdsLower,
}) async {
  final editing = initial != null;
  final initialUrl = initial?.updateChannelUrl.trim().isNotEmpty == true
      ? initial!.updateChannelUrl.trim()
      : (initial?.githubReleaseRepo.trim().isNotEmpty == true
          ? 'https://github.com/${initial!.githubReleaseRepo.trim()}/releases'
          : '');
  final idCtrl = TextEditingController(text: initial?.id ?? '');
  final execCtrl = TextEditingController(text: initial?.executableName ?? '');
  final regexCtrl = TextEditingController(text: initial?.versionRegex ?? '');
  final urlCtrl = TextEditingController(text: initialUrl);
  final assetCtrl =
      TextEditingController(text: initial?.releaseAssetTemplate ?? '');
  var includePrereleases = initial?.includePrereleases ?? false;
  var showAdvanced = false;
  final modes = Set<String>.from(
    initial?.capabilities.supportedProxyModes ??
        CoreCapabilities.customDefault.supportedProxyModes,
  );
  final stacks = Set<String>.from(
    initial?.capabilities.supportedTunStacks ??
        CoreCapabilities.customDefault.supportedTunStacks,
  );
  var supportsIpv6 = initial?.capabilities.supportsIpv6 ??
      CoreCapabilities.customDefault.supportsIpv6;
  var supportsConfigTest = initial?.capabilities.supportsConfigTest ??
      CoreCapabilities.customDefault.supportsConfigTest;
  var supportsVersionFlag = initial?.capabilities.supportsVersionFlag ??
      CoreCapabilities.customDefault.supportsVersionFlag;
  var supportsControlApi = initial?.capabilities.supportsControlApi ??
      CoreCapabilities.customDefault.supportsControlApi;
  final depDrafts = <_DependencyDraft>[
    for (final dep in initial?.dependencies ?? const <CoreDependency>[])
      _DependencyDraft(dep),
  ];
  String? error;

  try {
    return await showDialog<CoreDescriptor>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final theme = Theme.of(dialogContext);
          void submit() {
            final url = urlCtrl.text.trim();
            if (url.isNotEmpty && !url.startsWith('https://')) {
              setDialogState(() => error = '内核下载地址必须使用 HTTPS');
              return;
            }
            final rawId = idCtrl.text.trim();
            final id = rawId.isNotEmpty
                ? rawId
                : (editing
                    ? initial.id
                    : _autoCoreId('', url, existingIdsLower));
            if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(id) ||
                id == '.' ||
                id == '..') {
              setDialogState(() {
                error = '内核 ID 只能包含字母、数字、点、下划线和连字符';
              });
              return;
            }
            if (!editing && existingIdsLower.contains(id.toLowerCase())) {
              setDialogState(() {
                error = '该内核 ID 已存在';
              });
              return;
            }
            final exec = execCtrl.text.trim().isEmpty
                ? CoreDescriptor.defaultExecutableName(id)
                : execCtrl.text.trim();
            if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(exec) ||
                reservedCoreFileNames.contains(exec.toLowerCase())) {
              setDialogState(() {
                showAdvanced = true;
                error = '可执行文件名无效或为保留名称';
              });
              return;
            }
            final repo =
                url.isEmpty ? '' : (_extractGithubRepoFromUrl(url) ?? '');
            final regex = regexCtrl.text.trim();
            if (regex.isNotEmpty) {
              try {
                RegExp(regex);
              } catch (_) {
                setDialogState(() {
                  showAdvanced = true;
                  error = '版本识别正则表达式无效';
                });
                return;
              }
            }
            if (modes.isEmpty) {
              setDialogState(() {
                showAdvanced = true;
                error = '至少需要选择一种代理模式';
              });
              return;
            }
            if (modes.contains('tun') && stacks.isEmpty) {
              setDialogState(() {
                showAdvanced = true;
                error = '启用 TUN 模式时至少需要选择一种协议栈';
              });
              return;
            }
            final deps = <CoreDependency>[];
            final seenDeps = <String>{};
            for (final d in depDrafts) {
              final f = d.fileName.text.trim();
              if (f.isEmpty) {
                setDialogState(() => error = '请填写依赖组件文件名或移除空项');
                return;
              }
              if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(f) ||
                  reservedCoreFileNames.contains(f.toLowerCase())) {
                setDialogState(() => error = '依赖组件文件名无效或为保留名称：$f');
                return;
              }
              final ds = d.expectedSha256.text.trim();
              if (ds.isNotEmpty) {
                final hex = ds.replaceFirst(RegExp(r'^(sha256:|SHA256:)'), '');
                if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
                  setDialogState(() => error = '依赖组件 SHA-256 格式无效：$f');
                  return;
                }
              }
              if (f == exec) {
                setDialogState(() => error = '依赖组件文件名不能与内核可执行文件相同');
                return;
              }
              if (!seenDeps.add(f)) {
                setDialogState(() => error = '依赖组件文件名重复：$f');
                return;
              }
              final du = d.downloadUrl.text.trim();
              if (du.isNotEmpty && !du.startsWith('https://')) {
                setDialogState(() => error = '依赖组件下载地址必须使用 HTTPS');
                return;
              }
              deps.add(d.toDependency());
            }
            Navigator.of(dialogContext).pop(
              CoreDescriptor(
                id: id,
                displayName: id,
                executableName: exec,
                bundled: initial?.bundled ?? false,
                versionRegex: regex,
                updateChannelUrl: url,
                githubReleaseRepo: repo,
                releaseAssetTemplate: assetCtrl.text.trim(),
                includePrereleases: includePrereleases,
                mirrorUrl: initial?.mirrorUrl ?? defaultCoreMirrorUrl,
                useMirror: initial?.useMirror ?? true,
                dependencies: deps,
                capabilities: CoreCapabilities(
                  supportedProxyModes: allRootProxyModes
                      .where(modes.contains)
                      .toList(growable: false),
                  supportedTunStacks: allRootTunStacks
                      .where(stacks.contains)
                      .toList(growable: false),
                  supportsIpv6: supportsIpv6,
                  supportsConfigTest: supportsConfigTest,
                  supportsVersionFlag: supportsVersionFlag,
                  supportsControlApi: supportsControlApi,
                ),
              ),
            );
          }

          return DialogTypography(
            child: AlertDialog(
              title: UiText(
                editing ? '编辑内核配置' : '添加内核',
                style: pulseDialogTitleStyle(dialogContext),
              ),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error != null) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: UiText(
                            error!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: idCtrl,
                        enabled: !editing,
                        autofocus: !editing,
                        autocorrect: false,
                        style: theme.textTheme.bodyMedium,
                        decoration: managementFieldDecoration(
                          dialogContext,
                          '内核 ID（可选）',
                        ).copyWith(hintText: '留空自动生成'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: urlCtrl,
                        autocorrect: false,
                        style: theme.textTheme.bodyMedium,
                        decoration: managementFieldDecoration(
                          dialogContext,
                          '内核下载地址（可选）',
                        ).copyWith(
                          hintText: 'https://github.com/owner/repo/releases',
                        ),
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: UiText(
                          '允许预发行版',
                          style: theme.textTheme.bodyMedium,
                        ),
                        value: includePrereleases,
                        onChanged: (v) =>
                            setDialogState(() => includePrereleases = v),
                      ),
                      const SizedBox(height: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            setDialogState(() => showAdvanced = !showAdvanced),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: UiText(
                                  '高级选项',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              Icon(
                                showAdvanced
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (showAdvanced) ...[
                        const SizedBox(height: 6),
                        TextField(
                          controller: execCtrl,
                          autocorrect: false,
                          style: theme.textTheme.bodyMedium,
                          decoration: managementFieldDecoration(
                            dialogContext,
                            '可执行文件名（可选）',
                          ).copyWith(hintText: 'libcustom.so'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: regexCtrl,
                          autocorrect: false,
                          style: theme.textTheme.bodyMedium,
                          decoration: managementFieldDecoration(
                            dialogContext,
                            '版本识别正则（可选）',
                          ).copyWith(hintText: r'v?([0-9]+\.[0-9]+\.[0-9]+)'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: assetCtrl,
                          autocorrect: false,
                          style: theme.textTheme.bodyMedium,
                          decoration: managementFieldDecoration(
                            dialogContext,
                            '资产模板（可选）',
                          ).copyWith(
                            hintText: 'core-android-{arch}-{version}.gz',
                          ),
                        ),
                        const SizedBox(height: 10),
                        UiText('支持的代理模式', style: theme.textTheme.bodySmall),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final mode in allRootProxyModes)
                              FilterChip(
                                label: Text(mode.toUpperCase()),
                                selected: modes.contains(mode),
                                onSelected: (selected) => setDialogState(() {
                                  if (selected) {
                                    modes.add(mode);
                                  } else {
                                    modes.remove(mode);
                                  }
                                }),
                              ),
                          ],
                        ),
                        if (modes.contains('tun')) ...[
                          const SizedBox(height: 10),
                          UiText('支持的 TUN 协议栈',
                              style: theme.textTheme.bodySmall),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final stack in allRootTunStacks)
                                FilterChip(
                                  label: Text(stack),
                                  selected: stacks.contains(stack),
                                  onSelected: (selected) => setDialogState(() {
                                    if (selected) {
                                      stacks.add(stack);
                                    } else {
                                      stacks.remove(stack);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: UiText('支持 IPv6',
                              style: theme.textTheme.bodyMedium),
                          value: supportsIpv6,
                          onChanged: (v) =>
                              setDialogState(() => supportsIpv6 = v),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: UiText('支持 -t 配置校验',
                              style: theme.textTheme.bodyMedium),
                          value: supportsConfigTest,
                          onChanged: (v) =>
                              setDialogState(() => supportsConfigTest = v),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: UiText('支持 -v 版本检测',
                              style: theme.textTheme.bodyMedium),
                          value: supportsVersionFlag,
                          onChanged: (v) =>
                              setDialogState(() => supportsVersionFlag = v),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: UiText('兼容 Mihomo 控制 API',
                              style: theme.textTheme.bodyMedium),
                          value: supportsControlApi,
                          onChanged: (v) =>
                              setDialogState(() => supportsControlApi = v),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: UiText('依赖组件',
                                  style: theme.textTheme.bodySmall),
                            ),
                            TextButton.icon(
                              onPressed: () => setDialogState(
                                () => depDrafts.add(_DependencyDraft()),
                              ),
                              icon: const Icon(Icons.add, size: 18),
                              label: const UiText('添加组件'),
                            ),
                          ],
                        ),
                        for (var i = 0; i < depDrafts.length; i++) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: theme.colorScheme.outlineVariant),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: depDrafts[i].fileName,
                                        autocorrect: false,
                                        style: theme.textTheme.bodyMedium,
                                        decoration: managementFieldDecoration(
                                          dialogContext,
                                          '组件文件名',
                                        ).copyWith(hintText: 'libdep.so'),
                                      ),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                        color: theme.colorScheme.error,
                                      ),
                                      onPressed: () => setDialogState(() {
                                        depDrafts.removeAt(i).dispose();
                                      }),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: depDrafts[i].label,
                                  style: theme.textTheme.bodyMedium,
                                  decoration: managementFieldDecoration(
                                    dialogContext,
                                    '组件名称（可选）',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: depDrafts[i].downloadUrl,
                                  autocorrect: false,
                                  style: theme.textTheme.bodyMedium,
                                  decoration: managementFieldDecoration(
                                    dialogContext,
                                    '组件下载地址（可选）',
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    for (final m in allRootProxyModes)
                                      FilterChip(
                                        label: Text(m.toUpperCase()),
                                        selected: depDrafts[i]
                                            .requiredModes
                                            .contains(m),
                                        onSelected: (v) => setDialogState(() {
                                          if (v) {
                                            depDrafts[i].requiredModes.add(m);
                                          } else {
                                            depDrafts[i]
                                                .requiredModes
                                                .remove(m);
                                          }
                                        }),
                                      ),
                                    for (final s in allRootTunStacks)
                                      FilterChip(
                                        label: Text('TUN:$s'),
                                        selected: depDrafts[i]
                                            .requiredStacks
                                            .contains(s),
                                        onSelected: (v) => setDialogState(() {
                                          if (v) {
                                            depDrafts[i].requiredStacks.add(s);
                                          } else {
                                            depDrafts[i]
                                                .requiredStacks
                                                .remove(s);
                                          }
                                        }),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const UiText('取消'),
                ),
                FilledButton(
                  onPressed: submit,
                  child: UiText(editing ? '保存' : '添加'),
                ),
              ],
            ),
          );
        },
      ),
    );
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    idCtrl.dispose();
    execCtrl.dispose();
    regexCtrl.dispose();
    urlCtrl.dispose();
    assetCtrl.dispose();
    for (final d in depDrafts) {
      d.dispose();
    }
  }
}

class CoreUpdatePanel extends StatelessWidget {
  const CoreUpdatePanel({
    super.key,
    this.coreLabel = 'mihomo',
    this.executableName,
    this.capabilities,
    this.verifiedCapabilities,
    this.compatibility,
    this.currentVersion,
    this.latestVersion,
    this.installed = false,
    this.active = false,
    this.isPrerelease = false,
    required this.busy,
    required this.updating,
    required this.proxyEnabled,
    this.message,
    this.downloadUrlController,
    this.mirrorUrlController,
    this.sha256Controller,
    this.dependencies = const [],
    this.installedDependencies = const {},
    this.dependencyControllers = const {},
    this.useMirror = true,
    this.onUseMirrorChanged,
    this.onUpdateDependency,
    this.onProbe,
    required this.onCheck,
    required this.onUpdate,
  });

  final String coreLabel;
  final String? executableName;
  final CoreCapabilities? capabilities;
  final CoreVerifiedCapabilities? verifiedCapabilities;
  final CoreCompatibilityReport? compatibility;
  final String? currentVersion;
  final String? latestVersion;
  final bool installed;
  final bool active;
  final bool isPrerelease;
  final bool busy;
  final bool updating;
  final bool proxyEnabled;
  final String? message;
  final TextEditingController? downloadUrlController;
  final TextEditingController? mirrorUrlController;
  final TextEditingController? sha256Controller;
  final List<CoreDependency> dependencies;
  final Map<String, bool> installedDependencies;
  final Map<String, CoreDependencyControllers> dependencyControllers;
  final bool useMirror;
  final ValueChanged<bool>? onUseMirrorChanged;
  final ValueChanged<CoreDependency>? onUpdateDependency;
  final VoidCallback? onProbe;
  final VoidCallback? onCheck;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canAct = !busy;
    Widget infoRow(String label, String? value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 82,
              child: UiText(label, style: theme.textTheme.bodySmall)),
          Expanded(
              child: Text(value ?? '尚未检测',
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5))),
        ]));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.outlineVariant)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      coreLabel,
                      style:
                          theme.textTheme.titleMedium?.copyWith(fontSize: 14),
                    ),
                  ),
                  if (active)
                    _StatusChip(
                      label: '当前使用',
                      color: colors.primary,
                    )
                  else if (installed)
                    _StatusChip(
                      label: '已安装',
                      color: colors.secondary,
                    )
                  else
                    _StatusChip(
                      label: '未安装',
                      color: colors.onSurfaceVariant,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              infoRow('当前版本', currentVersion),
              infoRow('最新版本', latestVersion),
              if (executableName != null && executableName!.isNotEmpty)
                infoRow('可执行文件', executableName),
              if (capabilities != null)
                infoRow('声明模式', capabilities!.modeSummary),
              if (verifiedCapabilities != null)
                infoRow(
                  '实测状态',
                  _verifiedSummary(verifiedCapabilities!),
                ),
              for (final dep in dependencies)
                infoRow(
                  dep.label,
                  installedDependencies[dep.fileName] == true ? '已安装' : '未安装',
                ),
            ],
          ),
        ),
        if (compatibility != null &&
            compatibility!.blockingIssues.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.error.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.error.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final issue in compatibility!.blockingIssues)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.error_outline_rounded,
                            size: 16, color: colors.error),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            context.tr(issue),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: colors.error),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (isPrerelease ||
            (compatibility != null && compatibility!.warnings.isNotEmpty)) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final warning
                    in isPrerelease ? const ['预览版'] : compatibility!.warnings)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 16, color: colors.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            context.tr(warning),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: colors.onSurface),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (downloadUrlController != null) ...[
          const SizedBox(height: 12),
          TextField(
            controller: downloadUrlController,
            enabled: !busy,
            autocorrect: false,
            style: theme.textTheme.bodyMedium,
            decoration: managementFieldDecoration(context, '内核下载地址')
                .copyWith(hintText: defaultCoreDownloadUrl),
          ),
        ],
        if (sha256Controller != null) ...[
          const SizedBox(height: 10),
          TextField(
            controller: sha256Controller,
            enabled: !busy,
            autocorrect: false,
            style: theme.textTheme.bodyMedium,
            decoration: managementFieldDecoration(context, '内核 SHA-256（可选）'),
          ),
        ],
        for (final dep in dependencies) ...[
          if (dependencyControllers[dep.fileName] != null) ...[
            const SizedBox(height: 10),
            TextField(
              controller: dependencyControllers[dep.fileName]!.urlController,
              enabled: !busy,
              autocorrect: false,
              style: theme.textTheme.bodyMedium,
              decoration: managementFieldDecoration(
                context,
                '${dep.fileName} 下载地址（可选）',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: dependencyControllers[dep.fileName]!.sha256Controller,
              enabled: !busy,
              autocorrect: false,
              style: theme.textTheme.bodyMedium,
              decoration: managementFieldDecoration(
                context,
                '${dep.label} SHA-256（可选）',
              ),
            ),
          ],
        ],
        if (onUseMirrorChanged != null) ...[
          const SizedBox(height: 6),
          SwitchListTile.adaptive(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: UiText('加速下载', style: theme.textTheme.bodyMedium),
            value: useMirror,
            onChanged: busy ? null : onUseMirrorChanged,
          ),
        ],
        if (mirrorUrlController != null) ...[
          const SizedBox(height: 6),
          TextField(
            controller: mirrorUrlController,
            enabled: !busy && useMirror,
            autocorrect: false,
            style: theme.textTheme.bodyMedium,
            decoration: managementFieldDecoration(context, '加速下载地址')
                .copyWith(hintText: defaultCoreMirrorUrl),
          ),
        ],
        if (busy) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(minHeight: 3),
          const SizedBox(height: 8),
          UiText(updating ? '正在下载并更新内核，请勿关闭应用…' : '正在检测版本…',
              style: theme.textTheme.bodySmall),
        ],
        if (!proxyEnabled && !busy) ...[
          const SizedBox(height: 10),
          UiText('未启动代理时将直接连接下载。', style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, constraints) {
          final check = OutlinedButton(
              onPressed: canAct ? onCheck : null,
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
              child: const UiText('检测版本', maxLines: 1, softWrap: false));
          final update = FilledButton(
              onPressed: canAct ? onUpdate : null,
              style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
              child: UiText(updating ? '正在更新…' : '更新内核',
                  maxLines: 1, softWrap: false));
          final requiredWidth =
              (MediaQuery.textScalerOf(context).scale(14) * 12 + 72)
                  .clamp(280.0, double.infinity);
          return constraints.maxWidth < requiredWidth
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [check, const SizedBox(height: 8), update])
              : Row(children: [
                  Expanded(child: check),
                  const SizedBox(width: 10),
                  Expanded(child: update)
                ]);
        }),
        if (onProbe != null && installed) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: canAct ? onProbe : null,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const UiText('检测能力', maxLines: 1, softWrap: false),
          ),
        ],
        if (onUpdateDependency != null)
          for (final dep in dependencies) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: canAct ? () => onUpdateDependency!(dep) : null,
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
              child: UiText('仅更新 ${dep.label}', maxLines: 1, softWrap: false),
            ),
          ],
        if (message != null) ...[
          const SizedBox(height: 12),
          Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10)),
              child: SelectableText(context.tr(message!),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.onSurface))),
        ],
      ],
    );
  }
}

String _verifiedSummary(CoreVerifiedCapabilities v) {
  if (!v.checked) return '未验证';
  final parts = <String>[];
  String state(bool? ok) => ok == null ? '未测' : (ok ? '通过' : '失败');
  if (v.elfAbiOk != null) parts.add('ABI:${state(v.elfAbiOk)}');
  if (v.versionFlagOk != null) parts.add('-v:${state(v.versionFlagOk)}');
  if (v.configTestOk != null) parts.add('-t:${state(v.configTestOk)}');
  if (v.controlApiOk != null) parts.add('API:${state(v.controlApiOk)}');
  return parts.isEmpty ? '已检测' : parts.join(' · ');
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: UiText(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class CoreUpdateDialogContent extends StatelessWidget {
  const CoreUpdateDialogContent(
      {super.key, required this.panel, this.onClose, this.busy = false});
  final Widget panel;
  final VoidCallback? onClose;
  final bool busy;

  @override
  Widget build(BuildContext context) => DialogTypography(
          child: SettingsSheetContent(
        title: UiText('更新内核', style: pulseDialogTitleStyle(context)),
        content:
            SizedBox(width: 400, child: SingleChildScrollView(child: panel)),
        actions: onClose == null
            ? null
            : [
                FilledButton(
                    onPressed: busy ? null : onClose,
                    child: const UiText('关闭')),
              ],
      ));
}
