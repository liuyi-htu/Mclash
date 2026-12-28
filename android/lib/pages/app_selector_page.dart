import '../shared/interface_strings.dart';
import 'dart:typed_data';
import '../shared/management_style.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../services/native_proxy_service.dart';
import '../shared/dialog_typography.dart';
import '../shared/top_notice.dart';

class AppSelectorPage extends StatefulWidget {
  const AppSelectorPage({super.key, this.proxyRunning = false});

  final bool proxyRunning;

  @override
  State<AppSelectorPage> createState() => _AppSelectorPageState();
}

class _AppSelectorPageState extends State<AppSelectorPage>
    with WidgetsBindingObserver {
  final _service = NativeProxyService.instance;
  final _searchController = TextEditingController();
  final _icons = <String, Future<Uint8List?>>{};

  List<InstalledApp> _apps = const [];
  Set<String> _selected = <String>{};
  AppProxyMode _mode = AppProxyMode.excludeSelected;
  bool _loading = true;
  bool _saving = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didHaveMemoryPressure() => _icons.clear();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _icons.clear();
    }
  }

  Future<Uint8List?> _iconFor(String package) {
    final cached = _icons.remove(package);
    if (_icons.length >= 96) _icons.remove(_icons.keys.first);
    return _icons[package] = cached ?? _service.getAppIcon(package);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<Object>([
        _service.getInstalledApps(),
        _service.getSelectedPackages(),
        _service.getMode(),
      ]);
      if (!mounted) return;
      setState(() {
        _apps = results[0] as List<InstalledApp>;
        final visiblePackages = _apps.map((app) => app.packageName).toSet();
        _selected = (results[1] as Set<String>).intersection(visiblePackages);
        _mode = results[2] as AppProxyMode;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      showErrorNotice(context, error);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await _service.saveAppFilter(mode: _mode, packageNames: _selected);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      if (widget.proxyRunning) {
        showTopSnackBar(
            context, const SnackBar(content: UiText('分应用代理已保存，下次启动代理生效')));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showErrorNotice(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final matching = _apps.where((app) {
      if (_query.isEmpty) return true;
      final query = _query.toLowerCase();
      return app.label.toLowerCase().contains(query) ||
          app.packageName.toLowerCase().contains(query) ||
          (app.isSystemApp && context.tr('系统应用').toLowerCase().contains(query));
    }).toList(growable: false);
    final filtered = <InstalledApp>[
      ...matching.where((app) => _selected.contains(app.packageName)),
      ...matching.where((app) => !_selected.contains(app.packageName)),
    ];

    return Scaffold(
      appBar: AppBar(
        title: UiText('分应用代理', style: pulseDialogTitleStyle(context)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton.tonalIcon(
              onPressed: _saving || _loading ? null : _save,
              style: FilledButton.styleFrom(
                  textStyle: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontSize: 14),
                  padding: const EdgeInsets.symmetric(horizontal: 12)),
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 19),
              label: const UiText('保存'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: LayoutBuilder(builder: (context, constraints) {
                        final textStyle = Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 13);
                        if (constraints.maxWidth <
                            MediaQuery.textScalerOf(context).scale(13) * 14 +
                                72) {
                          return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final entry in [
                                  (AppProxyMode.excludeSelected, '选中的不代理'),
                                  (AppProxyMode.onlySelected, '仅代理选中的')
                                ])
                                  RadioListTile<AppProxyMode>(
                                    // Keep compatibility with Flutter 3.32 CI.
                                    // ignore: deprecated_member_use
                                    groupValue: _mode,
                                    value: entry.$1,
                                    title: Text(entry.$2, style: textStyle),
                                    contentPadding: EdgeInsets.zero,
                                    // ignore: deprecated_member_use
                                    onChanged: _saving
                                        ? null
                                        : (value) =>
                                            setState(() => _mode = value!),
                                  ),
                              ]);
                        }
                        return SegmentedButton<AppProxyMode>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<AppProxyMode>(
                              value: AppProxyMode.excludeSelected,
                              icon: Icon(Icons.block_outlined, size: 18),
                              label: UiText('选中的不代理'),
                            ),
                            ButtonSegment<AppProxyMode>(
                              value: AppProxyMode.onlySelected,
                              icon: Icon(Icons.check_circle_outline, size: 18),
                              label: UiText('仅代理选中的'),
                            ),
                          ],
                          selected: {_mode},
                          onSelectionChanged: _saving
                              ? null
                              : (selection) {
                                  setState(() => _mode = selection.first);
                                },
                          style: ButtonStyle(
                            textStyle: WidgetStatePropertyAll(textStyle),
                            visualDensity: VisualDensity.comfortable,
                            shape: WidgetStatePropertyAll(
                              RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(13),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                  child: TextField(
                    controller: _searchController,
                    style: Theme.of(context).textTheme.bodyMedium,
                    decoration:
                        managementFieldDecoration(context, '搜索应用').copyWith(
                      hintStyle: Theme.of(context).textTheme.bodySmall,
                      hintText: context.tr('搜索应用名称、包名或“系统应用”'),
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                    onChanged: (value) {
                      setState(() => _query = value.trim());
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Row(
                    children: [
                      UiText(
                        '应用列表',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(
                                fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      UiText(
                        '已选 ${_selected.length} 个',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final app = filtered[index];
                      final selected = _selected.contains(app.packageName);
                      return Card(
                        child: CheckboxListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          value: selected,
                          controlAffinity: ListTileControlAffinity.trailing,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                          title: Text(
                            app.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                    fontSize: 14, fontWeight: FontWeight.w400),
                          ),
                          subtitle: UiText(
                            app.isSystemApp
                                ? '系统应用 · ${app.packageName}'
                                : app.packageName,
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          secondary: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: selected
                                  ? colors.primaryContainer
                                  : colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: FutureBuilder<Uint8List?>(
                              future: _iconFor(app.packageName),
                              builder: (context, snapshot) {
                                final fallback = Icon(Icons.android_rounded,
                                    size: 20,
                                    color: selected
                                        ? colors.onPrimaryContainer
                                        : colors.onSurfaceVariant);
                                final bytes = snapshot.data;
                                if (bytes == null || bytes.isEmpty) {
                                  return fallback;
                                }
                                return ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(bytes,
                                        width: 36,
                                        height: 36,
                                        fit: BoxFit.contain,
                                        cacheWidth: 128,
                                        cacheHeight: 128,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, __, ___) =>
                                            fallback));
                              },
                            ),
                          ),
                          onChanged: _saving
                              ? null
                              : (checked) {
                                  setState(() {
                                    if (checked ?? false) {
                                      _selected.add(app.packageName);
                                    } else {
                                      _selected.remove(app.packageName);
                                    }
                                  });
                                },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
