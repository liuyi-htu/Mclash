import 'dart:convert';

import 'package:flutter/material.dart';

import 'app_appearance.dart';
import 'dialog_typography.dart';
import 'interface_strings.dart';
import 'management_style.dart';
import 'settings_sheet.dart';

const defaultCoreDownloadUrl =
    'https://github.com/MetaCubeX/mihomo/releases/latest';
const defaultCoreMirrorUrl = 'https://v6.gh-proxy.org/';

class CustomCoreStore {
  static Future<List<String>> load() async {
    try {
      final file = await appPreferenceFile('custom_cores.json');
      if (file == null || !await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const [];
      final seen = <String>{'mihomo', 'mclash'};
      final result = <String>[];
      for (final item in decoded) {
        final name = '$item'.trim();
        if (name.isNotEmpty && seen.add(name.toLowerCase())) {
          result.add(name);
        }
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(List<String> names) async {
    final file = await appPreferenceFile('custom_cores.json');
    if (file == null) return;
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(names));
  }
}

Future<String?> showAddCustomCoreDialog(
  BuildContext context, {
  required Set<String> existingLower,
}) async {
  final controller = TextEditingController();
  String? error;
  try {
    return await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => DialogTypography(
          child: AlertDialog(
            title: UiText('添加内核', style: pulseDialogTitleStyle(dialogContext)),
            content: SizedBox(
              width: 360,
              child: TextField(
                controller: controller,
                autofocus: true,
                style: Theme.of(dialogContext).textTheme.bodyMedium,
                decoration:
                    managementFieldDecoration(dialogContext, '内核名称').copyWith(
                  errorText: error == null ? null : dialogContext.tr(error!),
                ),
                onSubmitted: (_) {
                  final name = controller.text.trim();
                  if (name.isEmpty) {
                    setDialogState(() => error = '请输入内核名称');
                    return;
                  }
                  if (existingLower.contains(name.toLowerCase())) {
                    setDialogState(() => error = '该内核名称已存在');
                    return;
                  }
                  Navigator.of(dialogContext).pop(name);
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const UiText('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final name = controller.text.trim();
                  if (name.isEmpty) {
                    setDialogState(() => error = '请输入内核名称');
                    return;
                  }
                  if (existingLower.contains(name.toLowerCase())) {
                    setDialogState(() => error = '该内核名称已存在');
                    return;
                  }
                  Navigator.of(dialogContext).pop(name);
                },
                child: const UiText('添加'),
              ),
            ],
          ),
        ),
      ),
    );
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
  }
}

class CoreUpdatePanel extends StatelessWidget {
  const CoreUpdatePanel({
    super.key,
    this.coreLabel = 'mihomo',
    this.currentVersion,
    this.latestVersion,
    this.isPrerelease = false,
    required this.busy,
    required this.updating,
    required this.proxyEnabled,
    this.message,
    this.downloadUrlController,
    this.mirrorUrlController,
    this.useMirror = true,
    this.onUseMirrorChanged,
    required this.onCheck,
    required this.onUpdate,
  });

  final String coreLabel;

  final String? currentVersion;
  final String? latestVersion;
  final bool isPrerelease;
  final bool busy;
  final bool updating;
  final bool proxyEnabled;
  final String? message;
  final TextEditingController? downloadUrlController;
  final TextEditingController? mirrorUrlController;
  final bool useMirror;
  final ValueChanged<bool>? onUseMirrorChanged;
  final VoidCallback? onCheck;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canAct = !busy;
    Widget version(String label, String? value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 76,
              child: UiText(label, style: theme.textTheme.bodySmall)),
          Expanded(
              child: UiText(value ?? '尚未检测',
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14))),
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
                  Text(coreLabel,
                      style:
                          theme.textTheme.titleMedium?.copyWith(fontSize: 14)),
                  const SizedBox(height: 10),
                  version('当前版本', currentVersion),
                  version('最新版本', latestVersion),
                ]),
          ),
          if (isPrerelease) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: UiText(
                      '预览版',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.onSurface),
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
                    textStyle:
                        theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                child: const UiText('检测版本', maxLines: 1, softWrap: false));
            final update = FilledButton(
                onPressed: canAct ? onUpdate : null,
                style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    textStyle:
                        theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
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
        ]);
  }
}

class CoreUpdateDialogContent extends StatelessWidget {
  const CoreUpdateDialogContent({super.key, required this.panel});
  final Widget panel;

  @override
  Widget build(BuildContext context) => DialogTypography(
          child: SettingsSheetContent(
        title: UiText('更新内核', style: pulseDialogTitleStyle(context)),
        content:
            SizedBox(width: 400, child: SingleChildScrollView(child: panel)),
      ));
}
