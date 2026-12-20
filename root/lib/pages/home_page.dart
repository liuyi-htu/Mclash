import '../shared/config_menu_settings.dart';
import '../shared/settings_sheet.dart';
import '../shared/page_visibility.dart';
import '../shared/dialog_typography.dart';
import '../shared/app_appearance.dart';
import '../shared/pulse_dashboard.dart';
import '../shared/core_connection_form.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../services/native_proxy_service.dart';
import '../shared/top_notice.dart';
import 'app_selector_page.dart';
import 'config_page.dart';
import 'core_update_page.dart';
import 'device_registration_page.dart';
import 'network_sharing_dialog.dart';
import 'proxy_panel_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with WidgetsBindingObserver, RouteAware {
  final _service = NativeProxyService.instance;
  final _configMenuPreferences = ConfigMenuPreferences();

  final _proxyStatus = ValueNotifier<ProxyStatus>(ProxyStatus.starting);
  ProxyStatus get _status => _proxyStatus.value;
  set _status(ProxyStatus status) => _proxyStatus.value = status;
  String _rootProxyMode = 'tun';
  bool _toggling = false;
  int _transitionGeneration = 0;
  bool _refreshInProgress = false;
  ConfigInfo _config = const ConfigInfo(exists: false);
  bool _debugLoggingEnabled = false;
  bool _developerModeEnabled = false;
  int _aboutTitleTapCount = 0;
  DateTime? _lastAboutTitleTap;
  Timer? _trafficTimer;
  Timer? _statusTimer;
  ModalRoute<dynamic>? _observedRoute;
  bool _routeActive = true;
  bool _pollingReady = false;
  bool _statusChecking = false;
  bool _trafficChecking = false;
  int? _lastRxBytes;
  int? _lastTxBytes;
  DateTime? _lastTrafficSample;
  double _downloadBytesPerSecond = 0;
  double _uploadBytesPerSecond = 0;
  String? _proxyMode;
  Future<bool>? _proxyModeLoad;
  int _proxyModeGeneration = 0;
  bool _changingProxyMode = false;
  int _selectedHomeTab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _showUsageNoticeIfNeeded();
      await _loadDeveloperMode();
      await _refresh();
      _pollingReady = true;
      _startTrafficUpdates();
    });
  }

  @override
  void dispose() {
    _stopPolling();
    rootRouteObserver.unsubscribe(this);
    _proxyStatus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is! PageRoute<dynamic>) return;
    if (route != _observedRoute) {
      rootRouteObserver.unsubscribe(this);
      _observedRoute = route;
      rootRouteObserver.subscribe(this, route);
    }
  }

  void _stopPolling() {
    _trafficTimer?.cancel();
    _trafficTimer = null;
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  @override
  void didPush() {
    _routeActive = true;
  }

  @override
  void didPop() {
    _routeActive = false;
    _stopPolling();
  }

  @override
  void didPushNext() {
    _routeActive = false;
    _stopPolling();
  }

  @override
  void didPopNext() {
    _routeActive = true;
    if (_pollingReady) unawaited(_refresh());
    _startTrafficUpdates();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
      _startTrafficUpdates();
    } else {
      _stopPolling();
    }
  }

  bool get _canPoll =>
      mounted &&
      _pollingReady &&
      _routeActive &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  void _startTrafficUpdates() {
    if (!_canPoll) return;
    _statusTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
      if (_canPoll) unawaited(_pollStatus());
    });
    if (_selectedHomeTab != 0 || _status != ProxyStatus.running) {
      _trafficTimer?.cancel();
      _trafficTimer = null;
      return;
    }
    if (_trafficTimer?.isActive ?? false) return;
    _lastRxBytes = null;
    _lastTxBytes = null;
    _lastTrafficSample = null;
    unawaited(_updateTrafficSpeed());
    _trafficTimer = Timer.periodic(
        const Duration(seconds: 1), (_) => _updateTrafficSpeed());
  }

  Future<void> _pollStatus() async {
    if (_statusChecking || _toggling || !mounted) return;
    _statusChecking = true;
    final generation = _transitionGeneration;
    try {
      final status =
          await _service.getProxyStatus().timeout(const Duration(seconds: 5));
      if (!_canPoll || _toggling || generation != _transitionGeneration) return;
      final previous = _status;
      setState(() => _status = status);
      _startTrafficUpdates();
      if (status == ProxyStatus.running &&
          (_selectedHomeTab == 0 || _selectedHomeTab == 3)) {
        unawaited(_loadProxyMode());
      } else if (previous != status) {
        _proxyModeGeneration++;
        setState(() => _proxyMode = null);
      }
    } catch (_) {
      // Retry on the next foreground sample. Native write guards remain authoritative.
    } finally {
      _statusChecking = false;
    }
  }

  Future<void> _updateTrafficSpeed() async {
    if (!_canPoll ||
        _selectedHomeTab != 0 ||
        _status != ProxyStatus.running ||
        _trafficChecking) {
      return;
    }
    _trafficChecking = true;
    try {
      final stats = await _service.getTrafficStats();
      if (!_canPoll || _selectedHomeTab != 0) return;
      final now = DateTime.now();
      final rx = stats['rxBytes'] ?? 0;
      final tx = stats['txBytes'] ?? 0;
      final previousTime = _lastTrafficSample;
      final seconds = previousTime == null
          ? 0.0
          : now.difference(previousTime).inMilliseconds / 1000;
      final download = stats['rxBytesPerSecond']?.toDouble() ??
          (seconds > 0 && _lastRxBytes != null
              ? ((rx - _lastRxBytes!) / seconds).clamp(0, double.infinity)
              : 0.0);
      final upload = stats['txBytesPerSecond']?.toDouble() ??
          (seconds > 0 && _lastTxBytes != null
              ? ((tx - _lastTxBytes!) / seconds).clamp(0, double.infinity)
              : 0.0);
      _lastRxBytes = rx;
      _lastTxBytes = tx;
      _lastTrafficSample = now;
      if (!mounted) return;
      setState(() {
        _downloadBytesPerSecond =
            _status == ProxyStatus.running ? download.toDouble() : 0;
        _uploadBytesPerSecond =
            _status == ProxyStatus.running ? upload.toDouble() : 0;
      });
    } catch (_) {
      // Keep the last displayed values if traffic statistics are unavailable.
    } finally {
      _trafficChecking = false;
    }
  }

  String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond >= 1024 * 1024) {
      return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bytesPerSecond >= 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    }
    return '${bytesPerSecond.toStringAsFixed(0)} B/s';
  }

  Future<void> _showUsageNoticeIfNeeded() async {
    try {
      final accepted = await _service.getUsageNoticeAccepted();
      if (!mounted || accepted) return;

      var confirmed = false;
      var saving = false;

      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => PopScope(
            canPop: false,
            child: DialogTypography(
                child: AlertDialog(
              icon: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Theme.of(dialogContext).colorScheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.policy_outlined,
                  size: 30,
                  color: Theme.of(dialogContext).colorScheme.onPrimaryContainer,
                ),
              ),
              title: const Text('使用声明与合规承诺', textAlign: TextAlign.center),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        '使用 Mclash 前，请认真阅读以下声明：',
                        style: TextStyle(fontWeight: FontWeight.w400),
                      ),
                      const SizedBox(height: 14),
                      const _UsageNoticeItem(
                        icon: Icons.code_rounded,
                        title: '完全透明开源',
                        body: '本项目完全透明开源，构建脚本和完整项目源码均随发布包提供，'
                            '可供审查、学习、修改和自行编译。',
                      ),
                      const _UsageNoticeItem(
                        icon: Icons.verified_user_outlined,
                        title: '仅限合法用途',
                        body: '仅可用于学习研究、软件开发、网络调试、个人隐私保护，'
                            '以及已经获得明确授权的网络和设备。',
                      ),
                      const _UsageNoticeItem(
                        icon: Icons.block_outlined,
                        title: '禁止违法滥用',
                        body: '禁止用于未经授权的入侵、攻击、扫描、诈骗、窃取数据、'
                            '侵犯隐私、传播违法内容或其他违法活动。',
                        warning: true,
                      ),
                      const _UsageNoticeItem(
                        icon: Icons.info_outline,
                        title: '责任说明',
                        body: '本项目不提供节点、订阅或内容服务。使用者应遵守法律法规，'
                            '并自行承担配置和使用行为产生的责任。',
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        value: confirmed,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          '我已阅读、理解并同意遵守以上声明',
                          style: TextStyle(fontWeight: FontWeight.w400),
                        ),
                        onChanged: saving
                            ? null
                            : (value) {
                                setDialogState(
                                  () => confirmed = value ?? false,
                                );
                              },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('不同意并退出'),
                ),
                FilledButton(
                  onPressed: !confirmed || saving
                      ? null
                      : () async {
                          setDialogState(() => saving = true);
                          try {
                            await _service.acceptUsageNotice();
                            if (!dialogContext.mounted) return;
                            Navigator.of(dialogContext).pop(true);
                          } catch (error) {
                            if (!dialogContext.mounted) return;
                            setDialogState(() => saving = false);
                            showTopSnackBar(
                              dialogContext,
                              SnackBar(content: Text('保存声明状态失败：$error')),
                            );
                          }
                        },
                  child: saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('同意并继续'),
                ),
              ],
            )),
          ),
        ),
      );

      if (result != true) {
        await SystemNavigator.pop();
      }
    } catch (error) {
      if (!mounted) return;
      _showError('读取使用声明状态失败：$error');
    }
  }

  Future<void> _refresh() async {
    if (!mounted || _refreshInProgress) return;
    _refreshInProgress = true;
    final generation = _transitionGeneration;
    try {
      final values = await Future.wait<Object>([
        _service.getConfigInfo(),
        _service.getProxyStatus(),
        _service.getDebugLoggingEnabled(),
        _service.getRootSettings(),
      ]);
      final config = values[0] as ConfigInfo;
      final status = values[1] as ProxyStatus;
      final debugLoggingEnabled = values[2] as bool;
      if (!mounted) return;
      setState(() {
        _config = config;
        _rootProxyMode = status == ProxyStatus.running
            ? config.runtimeMode ?? (values[3] as RootProxySettings).proxyMode
            : (values[3] as RootProxySettings).proxyMode;
        if (!_toggling && generation == _transitionGeneration) {
          _status = status;
        }
        _debugLoggingEnabled = debugLoggingEnabled;
      });
      if (status == ProxyStatus.running &&
          _routeActive &&
          (_selectedHomeTab == 0 || _selectedHomeTab == 3) &&
          (WidgetsBinding.instance.lifecycleState == null ||
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed)) {
        unawaited(_loadProxyMode());
      } else if (!_toggling && status != ProxyStatus.running) {
        _proxyModeGeneration++;
        setState(() => _proxyMode = null);
      }
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      _refreshInProgress = false;
      _startTrafficUpdates();
    }
  }

  Future<void> _openAppSelector() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(
        builder: (_) =>
            AppSelectorPage(proxyRunning: _status != ProxyStatus.stopped)));
  }

  Future<Map<String, dynamic>> _proxyControllerRequest(
    String method, {
    Map<String, Object>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT';
    try {
      final connection = await _service.getRunningCoreConnectionSettings();
      final request = await client.openUrl(
        method,
        connection.endpoint.replace(path: '/configs'),
      );
      if (connection.secret.isNotEmpty) {
        request.headers.set(
            HttpHeaders.authorizationHeader, 'Bearer ${connection.secret}');
      }
      request.headers.set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
            const Duration(seconds: 8),
          );
      final text = await utf8.decodeStream(response).timeout(
            const Duration(seconds: 8),
          );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Controller ${response.statusCode}: ${text.trim()}');
      }
      if (text.trim().isEmpty) return const <String, dynamic>{};
      final decoded = jsonDecode(text);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : const <String, dynamic>{};
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> _loadProxyMode() {
    if (_changingProxyMode || _status != ProxyStatus.running) {
      return Future.value(false);
    }
    // Foreground refresh and status polling share one controller request.
    return _proxyModeLoad ??= _readProxyMode().whenComplete(() {
      _proxyModeLoad = null;
    });
  }

  Future<bool> _readProxyMode() async {
    final generation = _proxyModeGeneration;
    try {
      final configs = await _proxyControllerRequest('GET');
      final mode = configs['mode']?.toString().toLowerCase();
      if (!const ['rule', 'global', 'direct'].contains(mode)) return false;
      if (!mounted ||
          _status != ProxyStatus.running ||
          _changingProxyMode ||
          generation != _proxyModeGeneration) {
        return false;
      }
      setState(() => _proxyMode = mode);
      // Persistence failure must not hide the live controller's actual mode.
      unawaited(_service.rememberProxyMode(mode!).catchError((Object _) {}));
      return true;
    } catch (_) {
      // The next foreground status sample retries, even if the service stayed up.
      return false;
    }
  }

  Future<void> _setProxyMode(String mode) async {
    if (_changingProxyMode || mode == _proxyMode) return;
    final previous = _proxyMode;
    _proxyModeGeneration++;
    setState(() {
      _changingProxyMode = true;
      _proxyMode = mode;
    });
    try {
      await _proxyControllerRequest(
        'PATCH',
        body: <String, Object>{'mode': mode},
      );
      unawaited(_service.rememberProxyMode(mode).catchError((Object _) {}));
    } catch (error) {
      if (!mounted) return;
      setState(() => _proxyMode = previous);
      _showError(error);
    } finally {
      if (mounted) setState(() => _changingProxyMode = false);
    }
  }

  Future<void> _loadDeveloperMode() async {
    try {
      final enabled = await _service.getDeveloperModeEnabled();
      if (mounted) setState(() => _developerModeEnabled = enabled);
    } catch (_) {
      // Keep the hidden entry disabled if the preference cannot be read.
    }
  }

  Future<void> _showDeveloperSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DialogTypography(
          child: SafeArea(
              child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('开发者选项',
                  style: Theme.of(sheetContext)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              _settingsTile(
                context: sheetContext,
                icon: Icons.badge_outlined,
                title: '设备登记',
                subtitle: '生成并导出本设备登记文件',
                onTap: _openDeviceRegistration,
              ),
              _settingsTile(
                context: sheetContext,
                icon: Icons.settings_ethernet_rounded,
                title: '内核连接设置',
                subtitle: '控制接口、密钥与代理端口',
                onTap: _showCoreConnectionSettings,
              ),
              _settingsTile(
                context: sheetContext,
                icon: Icons.visibility_off_outlined,
                title: '隐藏配置菜单项',
                onTap: () async {
                  if (!mounted) return;
                  await Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => HiddenConfigMenuPage(
                        preferences: _configMenuPreferences),
                  ));
                },
              ),
              const Divider(height: 20),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    textStyle: Theme.of(sheetContext)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 14)),
                onPressed: !_settingsEditable
                    ? null
                    : () async {
                        try {
                          await _service.disableDeveloperMode();
                          if (!mounted) return;
                          setState(() => _developerModeEnabled = false);
                          if (sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                          showTopSnackBar(context,
                              const SnackBar(content: Text('开发者选项已关闭')));
                        } catch (error) {
                          if (mounted) _showError(error);
                        }
                      },
                icon: const Icon(Icons.developer_mode_outlined, size: 18),
                label: const Text('关闭开发者选项'),
              ),
            ],
          ),
        ),
      ))),
    );
  }

  Future<void> _openDeviceRegistration() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const DeviceRegistrationPage()),
    );
  }

  Widget _settingsTile({
    required BuildContext context,
    required IconData icon,
    required String title,
    String? subtitle,
    required Future<void> Function() onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: colors.primaryContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, size: 20, color: colors.onPrimaryContainer),
      ),
      title: Text(title,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(fontSize: 14, fontWeight: FontWeight.w400)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      onTap: () async {
        Navigator.of(context).pop();
        await onTap();
      },
    );
  }

  Future<void> _handleAboutTitleTap(BuildContext dialogContext) async {
    if (_developerModeEnabled) return;
    final now = DateTime.now();
    if (_lastAboutTitleTap == null ||
        now.difference(_lastAboutTitleTap!) > const Duration(seconds: 2)) {
      _aboutTitleTapCount = 0;
    }
    _lastAboutTitleTap = now;
    _aboutTitleTapCount += 1;
    if (_aboutTitleTapCount < 5) return;
    _aboutTitleTapCount = 0;
    try {
      await _service.enableDeveloperMode();
      if (!mounted) return;
      setState(() => _developerModeEnabled = true);
      if (dialogContext.mounted) {
        showTopSnackBar(context, const SnackBar(content: Text('开发者选项已启用')));
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _showCoreConnectionSettings() async {
    if (!_settingsEditable) return;
    try {
      final current = await _service.getCoreConnectionSettings();
      if (!mounted) return;
      final saved = await showSettingsSheet<bool>(
          context: context,
          builder: (_) => CoreConnectionForm(
              initial: current,
              onSave: (settings) async {
                if (!_settingsEditable) throw StateError('代理正在启动或停止，请稍后保存设置');
                await _service.saveCoreConnectionSettings(settings);
              }));
      if (saved == true && mounted) {
        showTopSnackBar(
            context, const SnackBar(content: Text('设置已保存，下次启动代理生效')));
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _showRootSettings() async {
    if (!_settingsEditable) return;
    try {
      final current = await _service.getRootSettings();
      if (!mounted) return;
      var proxyMode = current.proxyMode;
      var tunStack = current.tunStack;
      var bypassLan = current.bypassLan;
      var ipv6 = current.ipv6;
      var saving = false;
      await showSettingsSheet<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => PopScope(
            canPop: !saving,
            child: DialogTypography(
                child: SettingsSheetContent(
              title: Text('代理模式',
                  style: Theme.of(dialogContext)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontSize: 18)),
              content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'tun', label: Text('TUN')),
                      ButtonSegment(value: 'tproxy', label: Text('TProxy')),
                    ],
                    selected: {proxyMode},
                    onSelectionChanged: saving
                        ? null
                        : (selection) async {
                            final previous = proxyMode;
                            setDialogState(() {
                              proxyMode = selection.single;
                              saving = true;
                            });
                            try {
                              final saved = await _service.saveRootSettings(
                                  proxyMode: proxyMode);
                              proxyMode = saved.proxyMode;
                              _settingsSavedNotice();
                              if (mounted && _status == ProxyStatus.stopped) {
                                setState(
                                    () => _rootProxyMode = saved.proxyMode);
                              }
                            } catch (error) {
                              proxyMode = previous;
                              if (mounted) _showError(error);
                            } finally {
                              if (dialogContext.mounted) {
                                setDialogState(() => saving = false);
                              }
                            }
                          },
                  ),
                  if (proxyMode == 'tun') ...[
                    const SizedBox(height: 16),
                    InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'TUN 协议栈',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: tunStack,
                          isExpanded: true,
                          items: RootProxySettings.tunStacks
                              .map(
                                (stack) => DropdownMenuItem(
                                    value: stack, child: Text(stack)),
                              )
                              .toList(),
                          onChanged: saving
                              ? null
                              : (value) async {
                                  if (value == null || value == tunStack) {
                                    return;
                                  }
                                  final previous = tunStack;
                                  setDialogState(() {
                                    tunStack = value;
                                    saving = true;
                                  });
                                  try {
                                    final saved = await _service
                                        .saveRootSettings(tunStack: value);
                                    tunStack = saved.tunStack;
                                    _settingsSavedNotice();
                                  } catch (error) {
                                    tunStack = previous;
                                    if (mounted) _showError(error);
                                  } finally {
                                    if (dialogContext.mounted) {
                                      setDialogState(() => saving = false);
                                    }
                                  }
                                },
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('绕过局域网',
                        style: Theme.of(dialogContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 14)),
                    value: bypassLan,
                    onChanged: saving
                        ? null
                        : (value) async {
                            final previous = bypassLan;
                            setDialogState(() {
                              bypassLan = value;
                              saving = true;
                            });
                            try {
                              await _service.saveRootSettings(bypassLan: value);
                              _settingsSavedNotice();
                            } catch (error) {
                              bypassLan = previous;
                              if (mounted) _showError(error);
                            } finally {
                              if (dialogContext.mounted) {
                                setDialogState(() => saving = false);
                              }
                            }
                          },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('IPv6',
                        style: Theme.of(dialogContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 14)),
                    value: ipv6,
                    onChanged: saving
                        ? null
                        : (value) async {
                            final previous = ipv6;
                            setDialogState(() {
                              ipv6 = value;
                              saving = true;
                            });
                            try {
                              await _service.saveRootSettings(ipv6: value);
                              _settingsSavedNotice();
                            } catch (error) {
                              ipv6 = previous;
                              if (mounted) _showError(error);
                            } finally {
                              if (dialogContext.mounted) {
                                setDialogState(() => saving = false);
                              }
                            }
                          },
                  ),
                ]),
              ),
            )),
          ),
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _showAbout() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (!mounted) return;
    final buildSuffix =
        packageInfo.buildNumber.isEmpty ? '' : '+${packageInfo.buildNumber}';
    await showSettingsSheet<void>(
      context: context,
      builder: (dialogContext) => DialogTypography(
          child: SettingsSheetContent(
        title: Text('关于',
            style: Theme.of(dialogContext)
                .textTheme
                .titleMedium
                ?.copyWith(fontSize: 18)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _settingsEditable
                  ? () => _handleAboutTitleTap(dialogContext)
                  : null,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Mclash Root',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text('版本：${packageInfo.version}$buildSuffix',
                style: Theme.of(dialogContext).textTheme.bodyMedium),
            const SizedBox(height: 12),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.code_rounded, size: 18),
                SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '本项目完全透明开源，构建脚本与完整源码均随发布包提供。',
                    style: TextStyle(fontSize: 14, height: 1.45),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('开源地址',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Semantics(
              link: true,
              child: InkWell(
                onTap: () => _openSourceRepository(dialogContext),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'https://github.com/liuyi-htu/Mclash',
                    style: TextStyle(
                      color: Colors.blue,
                      fontSize: 15,
                      decoration: TextDecoration.underline,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      )),
    );
  }

  Future<void> _openSourceRepository(BuildContext dialogContext) async {
    final opened = await launchUrl(
      Uri.parse('https://github.com/liuyi-htu/Mclash'),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted && dialogContext.mounted) {
      showTopSnackBar(context, const SnackBar(content: Text('无法打开源码链接')));
    }
  }

  Future<void> _toggle() async {
    if (_toggling ||
        _status == ProxyStatus.starting ||
        _status == ProxyStatus.stopping) {
      return;
    }

    _toggling = true;
    _transitionGeneration++;
    _proxyModeGeneration++;
    try {
      if (_status == ProxyStatus.running) {
        setState(() => _status = ProxyStatus.stopping);
        await _service.stop();
        if (!mounted) return;
        setState(() => _status = ProxyStatus.stopped);
        return;
      }

      if (!_config.exists) {
        _showError('请先上传 mihomo YAML 配置');
        return;
      }

      setState(() => _status = ProxyStatus.starting);
      final granted = await _service.prepareRoot();
      if (!granted) {
        if (!mounted) return;
        setState(() => _status = ProxyStatus.stopped);
        return;
      }
      await _service.start();
      if (!mounted) return;
      setState(() => _status = ProxyStatus.running);
      await _loadProxyMode();
    } catch (error) {
      if (!mounted) return;
      // An operation error does not mean the independent Root core has stopped.
      try {
        final actual =
            await _service.getProxyStatus().timeout(const Duration(seconds: 5));
        if (mounted) setState(() => _status = actual);
      } catch (_) {
        // Keep the transitional state until the next authoritative sample.
      }
      if (mounted) _showError(error);
    } finally {
      _toggling = false;
      if (mounted) _startTrafficUpdates();
    }
  }

  bool get _settingsEditable =>
      !_toggling &&
      (_status == ProxyStatus.stopped || _status == ProxyStatus.running);

  void _settingsSavedNotice() {
    if (mounted && _status == ProxyStatus.running) {
      showTopSnackBar(context, const SnackBar(content: Text('设置已保存，下次启动代理生效')));
    }
  }

  Future<void> _showBootAutoStartSettings() async {
    try {
      var enabled = await _service.getBootAutoStartEnabled();
      if (!mounted) return;
      var saving = false;
      await showSettingsSheet<void>(
        context: context,
        builder: (_) => StatefulBuilder(
          builder: (sheetContext, setSheetState) => DialogTypography(
            child: SettingsSheetContent(
              title: const Text('开机自启'),
              content: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('开机后启动代理',
                    style: Theme.of(sheetContext).textTheme.bodyMedium),
                value: enabled,
                onChanged: saving
                    ? null
                    : (value) async {
                        setSheetState(() => saving = true);
                        try {
                          await _service.setBootAutoStartEnabled(value);
                          enabled = value;
                        } catch (error) {
                          if (mounted) _showError(error);
                        } finally {
                          if (sheetContext.mounted) {
                            setSheetState(() => saving = false);
                          }
                        }
                      },
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _showDebugLogSettings() async {
    var enabled = _debugLoggingEnabled;

    final action = await showSettingsSheet<String>(
      context: context,
      builder: (dialogContext) => ValueListenableBuilder<ProxyStatus>(
        valueListenable: _proxyStatus,
        builder: (_, status, child) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => DialogTypography(
              child: SettingsSheetContent(
            title: Text('调试日志',
                style: Theme.of(dialogContext)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontSize: 18)),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('启用调试日志',
                        style: Theme.of(dialogContext).textTheme.bodyMedium),
                    value: enabled,
                    onChanged: !_settingsEditable
                        ? null
                        : (value) async {
                            try {
                              await _service.setDebugLoggingEnabled(value);
                              _settingsSavedNotice();
                              if (!mounted) return;
                              setState(() => _debugLoggingEnabled = value);
                              setDialogState(() => enabled = value);
                            } catch (error) {
                              if (!mounted) return;
                              _showError(error);
                            }
                          },
                  ),
                  const Divider(height: 20),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.settings_applications_outlined,
                        size: 20),
                    title: Text('Mclash.log',
                        style: Theme.of(dialogContext).textTheme.bodyMedium),
                    subtitle: Text('服务启动、停止和控制日志',
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    onTap: () => Navigator.of(dialogContext).pop('Mclash.log'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.memory_rounded, size: 20),
                    title: Text('mihomo.log',
                        style: Theme.of(dialogContext).textTheme.bodyMedium),
                    subtitle: Text('mihomo 内核运行日志',
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    onTap: () => Navigator.of(dialogContext).pop('mihomo.log'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading:
                        const Icon(Icons.swap_vert_circle_outlined, size: 20),
                    title: Text('supervisor.log',
                        style: Theme.of(dialogContext).textTheme.bodyMedium),
                    subtitle: Text('Root 流量接管及清理日志',
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    onTap: () =>
                        Navigator.of(dialogContext).pop('supervisor.log'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton.icon(
                style: TextButton.styleFrom(
                    textStyle: Theme.of(dialogContext)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 14)),
                onPressed: !_settingsEditable
                    ? null
                    : () => Navigator.of(dialogContext).pop('clear'),
                icon: const Icon(Icons.delete_outline, size: 20),
                label: const Text('清除'),
              ),
            ],
          )),
        ),
      ),
    );

    if (!mounted) return;
    if (action == 'clear') {
      await _confirmClearDebugLogs();
    } else if (action != null) {
      await _showDebugLog(action);
    }
  }

  Future<void> _confirmClearDebugLogs() async {
    final confirmed = await showSettingsSheet<bool>(
          context: context,
          builder: (dialogContext) => DialogTypography(
              child: SettingsSheetContent(
            title: Text('清除调试日志',
                style: Theme.of(dialogContext)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontSize: 18)),
            content: const Text(
              '将清空 App 启动日志、mihomo 日志和最近一次启动错误。'
              '此操作不会删除配置文件。',
              style: TextStyle(fontSize: 14, height: 1.45),
            ),
            actions: [
              TextButton(
                style: TextButton.styleFrom(
                    textStyle: Theme.of(dialogContext)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 14)),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                    textStyle: Theme.of(dialogContext)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 14)),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('清除'),
              ),
            ],
          )),
        ) ??
        false;

    if (!confirmed ||
        !const [ProxyStatus.stopped, ProxyStatus.running]
            .contains(await _service.getProxyStatus())) {
      return;
    }

    try {
      await _service.clearDebugLogs();
      if (!mounted) return;
      showTopSnackBar(context, const SnackBar(content: Text('调试日志已清除')));
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    }
  }

  Future<void> _showDebugLog(String name) async {
    try {
      final log = await _service.getDebugLog(name);
      if (!mounted) return;

      await showSettingsSheet<void>(
        context: context,
        builder: (dialogContext) => DialogTypography(
            child: SettingsSheetContent(
          title: Text(name,
              style: Theme.of(dialogContext)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontSize: 18)),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 520),
              child: SingleChildScrollView(
                child: SelectableText(
                  log,
                  style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace', fontSize: 12, height: 1.5),
                ),
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              style: TextButton.styleFrom(
                  textStyle: Theme.of(dialogContext)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontSize: 14)),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: log));
                if (!dialogContext.mounted) return;
                showTopSnackBar(
                  dialogContext,
                  const SnackBar(content: Text('日志已复制')),
                );
              },
              icon: const Icon(Icons.copy, size: 20),
              label: const Text('复制'),
            ),
          ],
        )),
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    }
  }

  void _showError(Object error) {
    showErrorNotice(context, error);
  }

  String get _statusText => switch (_status) {
        ProxyStatus.stopped => '未启动',
        ProxyStatus.starting => '检测状态',
        ProxyStatus.running => '运行中',
        ProxyStatus.stopping => '正在停止',
      };

  @override
  Widget build(BuildContext context) {
    final busy =
        _status == ProxyStatus.starting || _status == ProxyStatus.stopping;
    final running = _status == ProxyStatus.running;

    final tab = _selectedHomeTab;
    final navIndex = const [0, 2, 3, 1][tab];

    void handleDestination(int index) {
      if (index == _selectedHomeTab) return;
      setState(() => _selectedHomeTab = index);
      _startTrafficUpdates();
      if (index == 0) _refresh();
      if (index == 3 && _proxyMode == null) unawaited(_loadProxyMode());
    }

    return Scaffold(
      body: PulseNavigation(
        appBar: tab == 3
            ? null
            : pulseAppBar(context,
                badge: 'Root',
                title: tab == 1
                    ? '配置与订阅'
                    : tab == 2
                        ? '设置'
                        : 'Mclash'),
        index: navIndex,
        onSelected: (index) => handleDestination(const [0, 3, 1, 2][index]),
        child: IndexedStack(
          index: tab,
          children: [
            PulseDashboard(
              running: running,
              busy: busy,
              status: _statusText,
              detail:
                  '${_rootProxyMode == 'tun' ? 'TUN' : 'TProxy'} · ${_config.fileName ?? '未选择配置'}',
              download: _formatSpeed(_downloadBytesPerSecond),
              downloadTotal: _formatSpeed((_lastRxBytes ?? 0).toDouble())
                  .replaceAll('/s', ''),
              uploadTotal: _formatSpeed((_lastTxBytes ?? 0).toDouble())
                  .replaceAll('/s', ''),
              upload: _formatSpeed(_uploadBytesPerSecond),
              mode: _proxyMode,
              changingMode: _changingProxyMode,
              onToggle: _toggle,
              onMode: _setProxyMode,
              onRefresh: _refresh,
            ),
            ConfigPage(
              proxyRunning: _status != ProxyStatus.stopped,
              menuPreferences: _configMenuPreferences,
            ),
            _SettingsPage(
              locked: !_settingsEditable,
              developerModeEnabled: _developerModeEnabled,
              onRootSettings: _showRootSettings,
              onBootAutoStart: _showBootAutoStartSettings,
              sharingAvailable: _status == ProxyStatus.running,
              onNetworkSharing: () async {
                await showSettingsSheet<void>(
                  context: context,
                  builder: (_) =>
                      NetworkSharingDialog(proxyStatus: _proxyStatus),
                );
              },
              onCoreUpdate: () async {
                await showSettingsSheet<void>(
                  context: context,
                  builder: (_) => CoreUpdateDialog(proxyStatus: _proxyStatus),
                );
                await _refresh();
              },
              onAppSelector: _openAppSelector,
              onDebugLogs: _showDebugLogSettings,
              onDeveloperSettings: _showDeveloperSettings,
              onAbout: _showAbout,
            ),
            TickerMode(
              enabled: tab == 3,
              child: ProxyPanelPage(
                proxyRunning: running,
                proxyMode: _proxyMode,
                visible: tab == 3,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MediaQuery.sizeOf(context).width >= 720
          ? null
          : PulseBottomBar(
              index: navIndex,
              onSelected: (index) =>
                  handleDestination(const [0, 3, 1, 2][index]),
            ),
    );
  }
}

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({
    required this.locked,
    required this.developerModeEnabled,
    required this.onRootSettings,
    required this.onBootAutoStart,
    required this.sharingAvailable,
    required this.onNetworkSharing,
    required this.onCoreUpdate,
    required this.onAppSelector,
    required this.onDebugLogs,
    required this.onDeveloperSettings,
    required this.onAbout,
  });

  final bool locked;
  final bool sharingAvailable;
  final Future<void> Function() onNetworkSharing;
  final bool developerModeEnabled;
  final Future<void> Function() onDeveloperSettings;
  final Future<void> Function() onRootSettings;
  final Future<void> Function() onBootAutoStart;
  final Future<void> Function() onCoreUpdate;
  final Future<void> Function() onAppSelector;
  final Future<void> Function() onDebugLogs;
  final Future<void> Function() onAbout;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
          MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
          0,
          MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
          18),
      children: [
        const PulseSectionLabel('代理接管'),
        PulseSettingsGroup(children: [
          SettingsCard(
              icon: Icons.tune_rounded,
              title: '代理模式',
              onTap: locked ? null : onRootSettings),
          SettingsCard(
              icon: Icons.wifi_tethering_rounded,
              title: '网络共享',
              onTap: sharingAvailable ? onNetworkSharing : null),
          SettingsCard(
              icon: Icons.apps_rounded,
              title: '分应用代理',
              onTap: locked ? null : onAppSelector),
        ]),
        const PulseSectionLabel('工具'),
        PulseSettingsGroup(children: [
          SettingsCard(
              icon: Icons.power_settings_new_rounded,
              title: '开机自启',
              onTap: onBootAutoStart),
          SettingsCard(
              icon: Icons.system_update_alt_rounded,
              title: '更新内核',
              subtitle: 'Mihomo',
              onTap: onCoreUpdate),
          SettingsCard(
              icon: Icons.article_outlined, title: '调试日志', onTap: onDebugLogs),
          if (developerModeEnabled)
            SettingsCard(
                icon: Icons.developer_mode_rounded,
                title: '开发者选项',
                onTap: locked ? null : onDeveloperSettings),
        ]),
        const PulseSectionLabel('外观与应用'),
        PulseSettingsGroup(children: [
          const AppearanceTile(),
          SettingsCard(
              icon: Icons.info_outline_rounded,
              title: '关于 Mclash Root',
              onTap: onAbout),
        ]),
      ],
    );
  }
}

class _UsageNoticeItem extends StatelessWidget {
  const _UsageNoticeItem({
    required this.icon,
    required this.title,
    required this.body,
    this.warning = false,
  });

  final IconData icon;
  final String title;
  final String body;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = warning ? colors.error : colors.primary;

    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: accent),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: warning ? colors.error : colors.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    height: 1.45,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
