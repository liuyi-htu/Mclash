import '../shared/client_memory.dart';
import '../shared/outbound_route.dart';
import '../shared/single_page_config.dart';
import '../shared/interface_strings.dart';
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
import '../shared/management_style.dart';
import 'app_selector_page.dart';
import 'network_test_page.dart';
import 'config_page.dart';
import 'core_update_page.dart';
import 'network_sharing_dialog.dart';
import 'device_registration_page.dart';
import 'proxy_panel_page.dart';
import '../shared/glass_style.dart';
import '../shared/remote_icon_cache.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with WidgetsBindingObserver, RouteAware {
  final _service = NativeProxyService.instance;
  NetworkSpeedTestController? _networkSpeedTest;
  final _configMenuPreferences = ConfigMenuPreferences();
  final _homeVisibilityPreferences = HomeVisibilityPreferences();
  final _panelVisibilityPreferences = PanelVisibilityPreferences();
  final _singlePageMenuPreferences = SinglePageMenuPreferences();
  final _sharedExits = SharedExitController();
  static const _emptyTraffic =
      (rxBytes: 0, txBytes: 0, download: 0.0, upload: 0.0);
  final _traffic = ValueNotifier(_emptyTraffic);
  static const ({int? memoryBytes, double? cpuPercent}) _emptyCoreResources =
      (memoryBytes: null, cpuPercent: null);
  final _coreResources =
      ValueNotifier<({int? memoryBytes, double? cpuPercent})>(
          _emptyCoreResources);

  final _proxyStatus = ValueNotifier<ProxyStatus>(ProxyStatus.starting);
  ProxyStatus get _status => _proxyStatus.value;
  set _status(ProxyStatus value) {
    if (value != ProxyStatus.running) {
      _lastRxBytes = null;
      _lastTxBytes = null;
      _lastTrafficSample = null;
      _traffic.value = _emptyTraffic;
      _coreResources.value = _emptyCoreResources;
    }
    _proxyStatus.value = value;
  }

  bool _refreshInProgress = false;
  ConfigInfo _config = const ConfigInfo(exists: false);
  bool _debugLoggingEnabled = false;
  final ValueNotifier<String> _coreMemoryProfile = ValueNotifier('low');
  bool _developerModeEnabled = false;
  bool _hideFromRecents = false;
  bool _recentsLoaded = false;
  bool _savingRecents = false;
  VpnTunnelSettings? _vpnTunnelSettings;
  AndroidProxySettings _androidProxySettings = const AndroidProxySettings();
  bool _androidSettingsLoaded = false;
  bool _savingAndroidSettings = false;
  bool _bootAutoStart = false;
  bool _savingBootAutoStart = false;
  String? _activeServiceMode;
  String? _appVersion;

  bool get _rootSelected => _androidProxySettings.transport.requiresRoot;
  bool get _rootRunning =>
      _status == ProxyStatus.running &&
      _activeServiceMode != null &&
      _activeServiceMode != 'VPN';
  bool _savingTunnelSettings = false;
  int _aboutTitleTapCount = 0;
  DateTime? _lastAboutTitleTap;
  Timer? _trafficTimer;
  PageRoute<dynamic>? _observedRoute;
  bool _routeActive = true;
  bool _statusChecking = false;
  bool _trafficChecking = false;
  int? _lastRxBytes;
  int? _lastTxBytes;
  DateTime? _lastTrafficSample;
  String _proxyMode = 'rule';
  bool _changingProxyMode = false;
  bool _toggling = false;
  int _transitionGeneration = 0;
  int _selectedHomeTab = 0;
  bool _singlePageStyle = false;

  final _memory = ClientMemory();

  Future<int?> _resolveIconPort() async {
    if (!mounted) return null;
    final route = await OutboundRoute.resolve(_service, requireProxy: true);
    return route.connection?.mixedPort;
  }

  @override
  void didHaveMemoryPressure() => _memory.pressure();

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    final hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    _memory.apply('low', hidden: hidden);
    RemoteIconCache.instance.configure(proxyResolver: _resolveIconPort);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _showUsageNoticeIfNeeded();
      unawaited(_loadAppVersion());
      await _loadStartupSettings();
      await _refresh();
      _startTrafficUpdates();
    });
  }

  @override
  void dispose() {
    RemoteIconCache.instance.detach(_resolveIconPort);
    _networkSpeedTest?.dispose();
    _trafficTimer?.cancel();
    vpnRouteObserver.unsubscribe(this);
    _traffic.dispose();
    _coreResources.dispose();
    _proxyStatus.dispose();
    _coreMemoryProfile.dispose();
    _homeVisibilityPreferences.dispose();
    _panelVisibilityPreferences.dispose();
    _singlePageMenuPreferences.dispose();
    _sharedExits.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _singlePageStyle =
        AppearanceScope.maybeOf(context)?.style == InterfaceStyle.singlePage;
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _observedRoute) {
      vpnRouteObserver.unsubscribe(this);
      _observedRoute = route;
      vpnRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    _routeActive = false;
    _trafficTimer?.cancel();
    _trafficTimer = null;
  }

  @override
  void didPopNext() {
    _routeActive = true;
    unawaited(_refresh());
    _startTrafficUpdates();
  }

  bool get _canPoll {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        _routeActive &&
        (state == null || state == AppLifecycleState.resumed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) {
      _memory.lifecycle(state != AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
      _startTrafficUpdates();
    } else {
      _trafficTimer?.cancel();
      _trafficTimer = null;
    }
  }

  void _startTrafficUpdates() {
    if (!_canPoll) return;
    if (_trafficTimer?.isActive ?? false) return;
    _lastRxBytes = null;
    _lastTxBytes = null;
    _lastTrafficSample = null;
    unawaited(_updateTrafficSpeed());
    _trafficTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateTrafficSpeed(),
    );
  }

  Future<void> _pollStatus() async {
    if (_statusChecking || _toggling || !_canPoll || _refreshInProgress) return;
    _statusChecking = true;
    final generation = _transitionGeneration;
    try {
      final status =
          await _service.getProxyStatus().timeout(const Duration(seconds: 5));
      if (!_canPoll || _toggling || generation != _transitionGeneration) return;
      if (status == _status) return;
      setState(() => _status = status);
      if (status == ProxyStatus.running) {
        unawaited(_refresh());
      }
    } catch (_) {
      // Retry on the next foreground sample. Native write guards remain authoritative.
    } finally {
      _statusChecking = false;
    }
  }

  Future<void> _updateTrafficSpeed() async {
    if (_trafficChecking || !_canPoll) return;
    _trafficChecking = true;
    try {
      unawaited(_pollStatus());
      if (_singlePageStyle ||
          _selectedHomeTab != 0 ||
          _status != ProxyStatus.running) {
        return;
      }
      final generation = _transitionGeneration;
      final stats = await _service.getTrafficStats();
      if (!_canPoll ||
          _singlePageStyle ||
          _selectedHomeTab != 0 ||
          _status != ProxyStatus.running ||
          generation != _transitionGeneration) {
        return;
      }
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
      _traffic.value = (
        rxBytes: rx,
        txBytes: tx,
        download: download.toDouble(),
        upload: upload.toDouble(),
      );
      if (!_homeVisibilityPreferences.current
          .contains(HomeHiddenItem.coreResources)) {
        try {
          final resources = await _service.getCoreResourceStats();
          if (_canPoll &&
              !_singlePageStyle &&
              _selectedHomeTab == 0 &&
              _status == ProxyStatus.running &&
              generation == _transitionGeneration &&
              !_homeVisibilityPreferences.current
                  .contains(HomeHiddenItem.coreResources)) {
            _coreResources.value = resources;
          }
        } catch (_) {
          // Keep the last resource values if sampling is unavailable.
        }
      } else if (_coreResources.value != _emptyCoreResources) {
        _coreResources.value = _emptyCoreResources;
      }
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

  String _formatMemory(int? bytes) {
    if (bytes == null || bytes < 0) return '--';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  String _formatCpu(double? percent) {
    if (percent == null || !percent.isFinite || percent < 0) return '--';
    return '${percent.toStringAsFixed(1)}%';
  }

  Future<void> _loadStartupSettings() async {
    bool? developerMode;
    bool? hideFromRecents;
    VpnTunnelSettings? vpnTunnelSettings;
    AndroidProxySettings? androidProxySettings;
    bool? bootAutoStart;
    final errors = <Object>[];

    await Future.wait([
      () async {
        try {
          developerMode = await _service.getDeveloperModeEnabled();
        } catch (_) {
          // Developer options remain hidden if the native preference is unavailable.
        }
      }(),
      () async {
        try {
          hideFromRecents = await _service.getHideFromRecents();
        } catch (error) {
          errors.add(error);
        }
      }(),
      () async {
        try {
          vpnTunnelSettings = await _service.getVpnTunnelSettings();
        } catch (error) {
          if (error is! MissingPluginException) errors.add(error);
        }
      }(),
      () async {
        try {
          final settings = await _service.getAndroidProxySettings();
          final bootEnabled = await _service.getBootAutoStartEnabled();
          androidProxySettings = settings;
          bootAutoStart = bootEnabled;
        } catch (error) {
          if (error is! MissingPluginException) errors.add(error);
        }
      }(),
      _homeVisibilityPreferences.load(),
    ]);

    if (!mounted) return;
    final hasStateChange = developerMode != null ||
        hideFromRecents != null ||
        vpnTunnelSettings != null ||
        androidProxySettings != null;
    if (hasStateChange) {
      setState(() {
        if (developerMode case final enabled?) {
          _developerModeEnabled = enabled;
        }
        if (hideFromRecents case final hidden?) {
          _hideFromRecents = hidden;
          _recentsLoaded = true;
        }
        if (vpnTunnelSettings case final settings?) {
          _vpnTunnelSettings = settings;
        }
        if (androidProxySettings case final settings?) {
          _androidProxySettings = settings;
          _androidSettingsLoaded = true;
          _bootAutoStart = bootAutoStart ?? _bootAutoStart;
        }
      });
    }
    for (final error in errors) {
      _showError(error);
    }
  }

  Future<bool> _setHideFromRecents(bool hidden) async {
    if (!_recentsLoaded || _savingRecents) return false;
    if (hidden == _hideFromRecents) return true;
    setState(() => _savingRecents = true);
    try {
      await _service.setHideFromRecents(hidden);
      if (mounted) setState(() => _hideFromRecents = hidden);
      return true;
    } catch (error) {
      if (mounted) _showError(error);
      return false;
    } finally {
      if (mounted) setState(() => _savingRecents = false);
    }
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
              title: const UiText('使用声明与合规承诺', textAlign: TextAlign.center),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const UiText(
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
                        title: const UiText(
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
                  child: const UiText('不同意并退出'),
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
                              SnackBar(content: UiText('保存声明状态失败：$error')),
                            );
                          }
                        },
                  child: saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const UiText('同意并继续'),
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
      final config = await _service.getConfigInfo();
      final status = await _service.getProxyStatus();
      final debugLoggingEnabled = await _service.getDebugLoggingEnabled();
      final coreMemoryProfile = await _service.getCoreMemoryProfile();
      if (!mounted) return;
      setState(() {
        _config = config;
        if (status == ProxyStatus.running) {
          _activeServiceMode = switch (config.runtimeMode) {
            'mixed' ||
            'system' ||
            'gvisor' ||
            'mips' =>
              AndroidProxyTransport.fromName(config.runtimeMode).label,
            'tproxy' => 'TProxy',
            'tun' => 'TUN',
            _ => 'VPN',
          };
        }
        if (!_toggling && generation == _transitionGeneration) {
          _status = status;
        }
        _debugLoggingEnabled = debugLoggingEnabled;
        _coreMemoryProfile.value = coreMemoryProfile;
        _memory.update(coreMemoryProfile);
      });
      if (status == ProxyStatus.running) await _loadProxyMode();
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      _refreshInProgress = false;
    }
  }

  Future<void> _openAppSelector() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(
        builder: (_) =>
            AppSelectorPage(proxyRunning: _status != ProxyStatus.stopped)));
  }

  Future<void> _openNetworkTest() async {
    final speedTest =
        _networkSpeedTest ??= NetworkSpeedTestController(_service);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NetworkTestPage(
          proxyRunning: _status != ProxyStatus.stopped,
          speedTest: speedTest,
          sharedExits: _sharedExits,
        ),
      ),
    );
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
      final text = await utf8.decodeStream(response);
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

  String _normalProxyMode(String mode) => switch (mode) {
        'global' => 'global',
        'direct' => 'direct',
        _ => 'rule',
      };

  Future<void> _loadProxyMode() async {
    try {
      final configs = await _proxyControllerRequest('GET');
      final mode = configs['mode']?.toString().toLowerCase();
      if (!mounted || mode == null) return;
      setState(() => _proxyMode = _normalProxyMode(mode));
      if (_rootRunning) {
        unawaited(
            _service.rememberProxyMode(_proxyMode).catchError((Object _) {}));
      }
    } catch (_) {
      // Keep the last known mode while mihomo is still becoming available.
    }
  }

  Future<void> _setProxyMode(String mode) async {
    if (_changingProxyMode || mode == _proxyMode) return;
    final previous = _proxyMode;
    setState(() {
      _changingProxyMode = true;
      _proxyMode = mode;
    });
    try {
      await _proxyControllerRequest(
        'PATCH',
        body: <String, Object>{'mode': mode},
      );
      if (_rootRunning) {
        unawaited(_service.rememberProxyMode(mode).catchError((Object _) {}));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _proxyMode = previous);
      _showError(error);
    } finally {
      if (mounted) setState(() => _changingProxyMode = false);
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
            context, const SnackBar(content: UiText('设置已保存，下次启动代理生效')));
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  bool _useGlassSheet(BuildContext context) =>
      !InterfaceTheme.isStandard(context) &&
      (AppearanceScope.maybeOf(context)?.translucentBars ?? false);

  Future<void> _showDeveloperSettings() async {
    final glass = _useGlassSheet(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: !glass,
      isScrollControlled: true,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      builder: (sheetContext) => glassModalSheetFrame(
        sheetContext,
        child: DialogTypography(
          child: SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    UiText(
                      '开发者选项',
                      style: InterfaceTheme.isStandard(sheetContext)
                          ? Theme.of(sheetContext).textTheme.titleLarge
                          : Theme.of(sheetContext)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                  fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    _settingsTile(
                      context: sheetContext,
                      icon: Icons.devices_outlined,
                      title: '设备登记',
                      subtitle: '生成并导出本设备登记文件',
                      onTap: _openDeviceRegistration,
                    ),
                    _settingsTile(
                        context: sheetContext,
                        icon: Icons.settings_ethernet_rounded,
                        title: '内核连接设置',
                        subtitle: '控制接口、密钥与代理端口',
                        onTap: _showCoreConnectionSettings),
                    ValueListenableBuilder<String>(
                      valueListenable: _coreMemoryProfile,
                      builder: (_, profile, __) => _settingsTile(
                        context: sheetContext,
                        icon: Icons.memory_rounded,
                        title: '内核内存策略',
                        subtitle: _memoryProfileSummary(profile),
                        onTap: _showMemoryProfileSettings,
                        dismissSheet: false,
                      ),
                    ),
                    if (AppearanceScope.maybeOf(context)?.style !=
                        InterfaceStyle.singlePage)
                      _settingsTile(
                        context: sheetContext,
                        icon: Icons.visibility_off_outlined,
                        title: '隐藏',
                        subtitle: '首页、配置菜单项、面板',
                        onTap: _showHiddenSettings,
                        dismissSheet: false,
                      ),
                    _settingsTile(
                      context: sheetContext,
                      icon: Icons.article_outlined,
                      title: '调试日志',
                      onTap: _showDebugLogSettings,
                      dismissSheet: false,
                    ),
                    const Divider(height: 20),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          textStyle: Theme.of(sheetContext)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(fontSize: 14)),
                      onPressed: () async {
                        await _service.disableDeveloperMode();
                        if (!mounted) return;
                        setState(() => _developerModeEnabled = false);
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
                        showTopSnackBar(
                          context,
                          const SnackBar(content: UiText('开发者选项已关闭')),
                        );
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: const UiText('关闭开发者选项'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _memoryProfileSummary(String profile) => switch (profile) {
        'balanced' => '均衡（GOGC=50 · 128 MiB）',
        'performance' => '性能（GOGC=100 · 256 MiB）',
        _ => '低内存（GOGC=30 · 64 MiB）',
      };

  Future<void> _showMemoryProfileSettings() async {
    var selected = _coreMemoryProfile.value;
    final glass = _useGlassSheet(context);
    const options = <({String id, String title, String subtitle})>[
      (
        id: 'low',
        title: '低内存（默认）',
        subtitle: 'GOGC=30 · 64 MiB，优先降低后台内存占用',
      ),
      (
        id: 'balanced',
        title: '均衡',
        subtitle: 'GOGC=50 · 128 MiB，降低 GC 频率与波动',
      ),
      (
        id: 'performance',
        title: '性能',
        subtitle: 'GOGC=100 · 256 MiB，高并发与吞吐优先',
      ),
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: !glass,
      isScrollControlled: true,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => glassModalSheetFrame(
          sheetContext,
          child: DialogTypography(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    UiText(
                      '内核内存策略',
                      style: InterfaceTheme.isStandard(sheetContext)
                          ? Theme.of(sheetContext).textTheme.titleLarge
                          : Theme.of(sheetContext)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                    ),
                    const SizedBox(height: 6),
                    UiText(
                      '调整 Mihomo 内核 GC 与内存软上限，下次启动代理生效。',
                      style: Theme.of(sheetContext).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    for (final option in options)
                      ListTile(
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        leading: Icon(
                          selected == option.id
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          color: selected == option.id
                              ? Theme.of(sheetContext).colorScheme.primary
                              : Theme.of(sheetContext)
                                  .colorScheme
                                  .onSurfaceVariant,
                        ),
                        title: UiText(
                          option.title,
                          style: Theme.of(sheetContext).textTheme.bodyMedium,
                        ),
                        subtitle: UiText(
                          option.subtitle,
                          style: Theme.of(sheetContext).textTheme.bodySmall,
                        ),
                        onTap: () {
                          setSheetState(() => selected = option.id);
                          Navigator.of(sheetContext).pop(option.id);
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || picked == null || picked == _coreMemoryProfile.value) {
      return;
    }
    try {
      await _service.setCoreMemoryProfile(picked);
      if (!mounted) return;
      _coreMemoryProfile.value = picked;
      _memory.update(picked);
      showTopSnackBar(
        context,
        const SnackBar(content: UiText('内存策略已保存，下次启动代理生效')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _showHiddenSettings() async {
    var hiddenHome = await _homeVisibilityPreferences.load();
    var hiddenMenu = await _configMenuPreferences.load();
    var hiddenPanel = await _panelVisibilityPreferences.load();
    if (!mounted) return;
    final glass = _useGlassSheet(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: !glass,
      isScrollControlled: true,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => glassModalSheetFrame(
          sheetContext,
          child: DialogTypography(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    UiText(
                      '隐藏',
                      style: InterfaceTheme.isStandard(sheetContext)
                          ? Theme.of(sheetContext).textTheme.titleLarge
                          : Theme.of(sheetContext)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                    ),
                    const SizedBox(height: 10),
                    _settingsTile(
                      context: sheetContext,
                      icon: Icons.home_outlined,
                      title: '首页',
                      subtitle: hiddenHome.isEmpty
                          ? '未隐藏任何首页项'
                          : '已隐藏 ${hiddenHome.length} 项',
                      dismissSheet: false,
                      onTap: () async {
                        try {
                          final updated = await showHiddenHomeItemsDialog(
                            sheetContext,
                            _homeVisibilityPreferences,
                          );
                          if (updated != null && sheetContext.mounted) {
                            setSheetState(() => hiddenHome = updated);
                            if (updated
                                .contains(HomeHiddenItem.coreResources)) {
                              _coreResources.value = _emptyCoreResources;
                            } else if (_status == ProxyStatus.running) {
                              unawaited(_updateTrafficSpeed());
                            }
                          }
                        } catch (error) {
                          if (mounted) _showError(error);
                        }
                      },
                    ),
                    _settingsTile(
                      context: sheetContext,
                      icon: Icons.tune_rounded,
                      title: '配置菜单项',
                      subtitle: hiddenMenu.isEmpty
                          ? '未隐藏任何菜单项'
                          : '已隐藏 ${hiddenMenu.length} 项',
                      dismissSheet: false,
                      onTap: () async {
                        try {
                          final updated = await showHiddenConfigMenuDialog(
                            sheetContext,
                            _configMenuPreferences,
                          );
                          if (updated != null && sheetContext.mounted) {
                            setSheetState(() => hiddenMenu = updated);
                          }
                        } catch (error) {
                          if (mounted) _showError(error);
                        }
                      },
                    ),
                    _settingsTile(
                      context: sheetContext,
                      icon: Icons.dashboard_outlined,
                      title: '面板',
                      subtitle: hiddenPanel.isEmpty
                          ? '未隐藏任何面板项'
                          : '已隐藏 ${hiddenPanel.length} 项',
                      dismissSheet: false,
                      onTap: () async {
                        try {
                          final updated = await showHiddenPanelItemsDialog(
                            sheetContext,
                            _panelVisibilityPreferences,
                          );
                          if (updated != null && sheetContext.mounted) {
                            setSheetState(() => hiddenPanel = updated);
                          }
                        } catch (error) {
                          if (mounted) _showError(error);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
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
    bool dismissSheet = true,
    required Future<void> Function() onTap,
  }) {
    return ListTile(
      leading: Icon(icon,
          size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
      title: UiText(title,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(fontSize: 14, fontWeight: FontWeight.w400)),
      subtitle: subtitle == null
          ? null
          : UiText(subtitle, style: Theme.of(context).textTheme.bodySmall),
      onTap: () async {
        if (dismissSheet) Navigator.of(context).pop();
        await onTap();
      },
    );
  }

  Future<void> _saveAndroidProxySettings({
    AndroidProxyTransport? transport,
    bool? bypassLan,
    bool? ipv6,
  }) async {
    if (!_androidSettingsLoaded ||
        _savingAndroidSettings ||
        !_settingsEditable) {
      return;
    }
    setState(() => _savingAndroidSettings = true);
    try {
      final settings = await _service.saveAndroidProxySettings(
        transport: transport,
        bypassLan: bypassLan,
        ipv6: ipv6,
      );
      if (!mounted) return;
      setState(() => _androidProxySettings = settings);
      _settingsSavedNotice();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _savingAndroidSettings = false);
    }
  }

  Future<void> _setBootAutoStart(bool enabled) async {
    if (_savingBootAutoStart) return;
    setState(() => _savingBootAutoStart = true);
    try {
      await _service.setBootAutoStartEnabled(enabled);
      if (mounted) setState(() => _bootAutoStart = enabled);
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _savingBootAutoStart = false);
    }
  }

  Future<void> _saveVpnTunnelSettings({
    int? mtu,
    int? tcpBufferSize,
    bool? ipv6Enabled,
    bool? bypassLan,
  }) async {
    if (_savingTunnelSettings) return;
    setState(() => _savingTunnelSettings = true);
    try {
      final settings = await _service.saveVpnTunnelSettings(
        mtu: mtu,
        tcpBufferSize: tcpBufferSize,
        ipv6Enabled: ipv6Enabled,
        bypassLan: bypassLan,
      );
      if (!mounted) return;
      setState(() => _vpnTunnelSettings = settings);
      showTopSnackBar(
        context,
        const SnackBar(content: UiText('VPN 参数已保存，下次启动代理生效')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _savingTunnelSettings = false);
    }
  }

  Future<void> _showVpnTunnelSettings() async {
    try {
      final current = await _service.getVpnTunnelSettings();
      if (!mounted) return;

      final mtuController = TextEditingController(text: '${current.mtu}');
      final bufferController = TextEditingController(
        text: '${current.tcpBufferSize}',
      );
      var reset = false;
      String? validationMessage;

      final save = await showSettingsSheet<bool>(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, setDialogState) => DialogTypography(
                  child: SettingsSheetContent(
                title: UiText('VPN 参数',
                    style: pulseDialogTitleStyle(dialogContext)),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        style: Theme.of(dialogContext).textTheme.bodyMedium,
                        controller: mtuController,
                        decoration:
                            managementFieldDecoration(dialogContext, 'VPN MTU')
                                .copyWith(hintText: '1500'),
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        style: Theme.of(dialogContext).textTheme.bodyMedium,
                        controller: bufferController,
                        decoration:
                            managementFieldDecoration(dialogContext, 'TCP 缓冲大小')
                                .copyWith(hintText: '262144'),
                        keyboardType: TextInputType.number,
                      ),
                      if (validationMessage != null) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            validationMessage!,
                            style: Theme.of(dialogContext)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color:
                                      Theme.of(dialogContext).colorScheme.error,
                                ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    style: TextButton.styleFrom(
                        textStyle: Theme.of(dialogContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 14)),
                    onPressed: () {
                      mtuController.text = '1500';
                      bufferController.text = '262144';
                      setDialogState(() {
                        reset = true;
                        validationMessage = null;
                      });
                    },
                    child: const UiText('恢复默认'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        textStyle: Theme.of(dialogContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 14)),
                    onPressed: () {
                      final mtu = int.tryParse(mtuController.text.trim());
                      final tcpBuffer = int.tryParse(
                        bufferController.text.trim(),
                      );
                      if (mtu == null || mtu < 576 || mtu > 9000) {
                        setDialogState(
                          () => validationMessage = 'MTU 必须在 576 到 9000 之间',
                        );
                        return;
                      }
                      if (tcpBuffer == null ||
                          tcpBuffer < 4096 ||
                          tcpBuffer > 1048576) {
                        setDialogState(
                          () =>
                              validationMessage = 'TCP 缓冲必须在 4096 到 1048576 之间',
                        );
                        return;
                      }
                      Navigator.of(dialogContext).pop(true);
                    },
                    child: const UiText('保存'),
                  ),
                ],
              )),
            ),
          ) ??
          false;

      final mtu = int.tryParse(mtuController.text.trim());
      final tcpBuffer = int.tryParse(bufferController.text.trim());
      mtuController.dispose();
      bufferController.dispose();

      if (!save || mtu == null || tcpBuffer == null) {
        return;
      }
      await _saveVpnTunnelSettings(
        mtu: mtu,
        tcpBufferSize: tcpBuffer,
        ipv6Enabled: reset ? false : null,
        bypassLan: reset ? true : null,
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    }
  }

  Future<void> _loadAppVersion() async {
    try {
      final version = await _readAppVersion();
      if (mounted) setState(() => _appVersion = version);
    } catch (_) {
      // Optional metadata in environments without package_info_plus.
    }
  }

  Future<String> _readAppVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    final buildSuffix =
        packageInfo.buildNumber.isEmpty ? '' : '+${packageInfo.buildNumber}';
    return '${packageInfo.version}$buildSuffix';
  }

  Future<void> _showAbout() async {
    final version = await _readAppVersion();
    if (!mounted) return;
    await showSettingsSheet<void>(
      context: context,
      builder: (dialogContext) => DialogTypography(
          child: SettingsSheetContent(
        title: UiText('关于', style: pulseDialogTitleStyle(dialogContext)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleAboutTitleTap(dialogContext),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Mclash',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 8),
            UiText('版本：$version',
                style: Theme.of(dialogContext).textTheme.bodyMedium),
            const SizedBox(height: 12),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.code_rounded, size: 18),
                SizedBox(width: 9),
                Expanded(
                  child: UiText(
                    '本项目完全透明开源，构建脚本与完整源码均随发布包提供。',
                    style: TextStyle(fontSize: 14, height: 1.45),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const UiText('开源地址',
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
      showTopSnackBar(context, const SnackBar(content: UiText('无法打开源码链接')));
    }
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
    await _service.enableDeveloperMode();
    if (!mounted) return;
    setState(() => _developerModeEnabled = true);
    if (dialogContext.mounted) {
      showTopSnackBar(context, const SnackBar(content: UiText('开发者选项已启用')));
    }
  }

  Future<void> _toggle() async {
    if (_status == ProxyStatus.starting || _status == ProxyStatus.stopping) {
      return;
    }

    _toggling = true;
    _transitionGeneration++;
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
      final granted = await _service.prepareVpn();
      if (!granted) {
        if (!mounted) return;
        setState(() => _status = ProxyStatus.stopped);
        return;
      }
      await _service.start();
      if (!mounted) return;
      setState(() {
        _activeServiceMode = _androidProxySettings.transport.serviceLabel;
        _status = ProxyStatus.running;
      });
      await _loadProxyMode();
    } catch (error) {
      if (!mounted) return;
      try {
        final actualStatus = await _service.getProxyStatus();
        if (!mounted) return;
        setState(() => _status = actualStatus);
      } catch (_) {
        // Keep the last transition until native state can be read again.
      }
      if (mounted) _showError(error);
    } finally {
      _toggling = false;
      _transitionGeneration++;
    }
  }

  bool get _settingsEditable =>
      !_toggling &&
      (_status == ProxyStatus.stopped || _status == ProxyStatus.running);

  void _settingsSavedNotice() {
    if (mounted && _status == ProxyStatus.running) {
      showTopSnackBar(
          context, const SnackBar(content: UiText('设置已保存，下次启动代理生效')));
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
            title: UiText('调试日志', style: pulseDialogTitleStyle(dialogContext)),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: UiText('启用调试日志',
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
                    subtitle: UiText('服务启动、停止和控制日志',
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    onTap: () => Navigator.of(dialogContext).pop('Mclash.log'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.memory_rounded, size: 20),
                    title: Text('mihomo.log',
                        style: Theme.of(dialogContext).textTheme.bodyMedium),
                    subtitle: UiText('mihomo 内核运行日志',
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    onTap: () => Navigator.of(dialogContext).pop('mihomo.log'),
                  ),
                  if (!(_status == ProxyStatus.running
                      ? _rootRunning
                      : _rootSelected))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading:
                          const Icon(Icons.swap_vert_circle_outlined, size: 20),
                      title: Text('hev.log',
                          style: Theme.of(dialogContext).textTheme.bodyMedium),
                      subtitle: UiText('IPv4/IPv6 TUN 转发日志',
                          style: Theme.of(dialogContext).textTheme.bodySmall),
                      onTap: () => Navigator.of(dialogContext).pop('hev.log'),
                    )
                  else
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.memory_rounded, size: 20),
                      title: const Text('supervisor.log'),
                      subtitle: const UiText('Root 代理守护进程日志'),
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
                label: const UiText('清除'),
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
            title:
                UiText('清除调试日志', style: pulseDialogTitleStyle(dialogContext)),
            content: const UiText(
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
                child: const UiText('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                    textStyle: Theme.of(dialogContext)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 14)),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const UiText('清除'),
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
      showTopSnackBar(context, const SnackBar(content: UiText('调试日志已清除')));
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
          title: Text(name, style: pulseDialogTitleStyle(dialogContext)),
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
                  const SnackBar(content: UiText('日志已复制')),
                );
              },
              icon: const Icon(Icons.copy, size: 20),
              label: const UiText('复制'),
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
        ProxyStatus.starting => '正在启动',
        ProxyStatus.running => '运行中',
        ProxyStatus.stopping => '正在停止',
      };

  Widget _settingsPage({bool inDrawer = false}) => _SettingsPage(
        inDrawer: inDrawer,
        hideFromRecents: _hideFromRecents,
        onRecentsChanged:
            _recentsLoaded && !_savingRecents ? _setHideFromRecents : null,
        developerModeEnabled: _developerModeEnabled,
        androidSettings: _androidProxySettings,
        bootAutoStart: _bootAutoStart,
        onTransport: !_androidSettingsLoaded ||
                _savingAndroidSettings ||
                !_settingsEditable
            ? null
            : (value) => _saveAndroidProxySettings(transport: value),
        onBootAutoStart:
            _rootRunning && _androidSettingsLoaded && !_savingBootAutoStart
                ? _setBootAutoStart
                : null,
        onNetworkSharing: _rootRunning
            ? () => showSettingsSheet<void>(
                  context: context,
                  builder: (_) =>
                      NetworkSharingDialog(proxyStatus: _proxyStatus),
                )
            : null,
        onCoreUpdate: _rootRunning
            ? () async {
                await showSettingsSheet<void>(
                  context: context,
                  builder: (_) => CoreUpdateDialog(proxyStatus: _proxyStatus),
                );
                await _refresh();
              }
            : null,
        onVpnSettings: _showVpnTunnelSettings,
        bypassLan: _rootSelected
            ? _androidProxySettings.bypassLan
            : _vpnTunnelSettings?.bypassLan ?? true,
        ipv6: _rootSelected
            ? _androidProxySettings.ipv6
            : _vpnTunnelSettings?.ipv6Enabled ?? false,
        onBypassLan: _rootSelected
            ? (_savingAndroidSettings || !_settingsEditable
                ? null
                : (value) => _saveAndroidProxySettings(bypassLan: value))
            : (_savingTunnelSettings || _vpnTunnelSettings == null
                ? null
                : (value) => _saveVpnTunnelSettings(bypassLan: value)),
        onIpv6: _rootSelected
            ? (_savingAndroidSettings || !_settingsEditable
                ? null
                : (value) => _saveAndroidProxySettings(ipv6: value))
            : (_savingTunnelSettings || _vpnTunnelSettings == null
                ? null
                : (value) => _saveVpnTunnelSettings(ipv6Enabled: value)),
        onAppSelector: _openAppSelector,
        onNetworkTest: _openNetworkTest,
        onDeveloperSettings: _showDeveloperSettings,
        onAbout: _showAbout,
      );

  bool _checkingSinglePageConfig = false;

  Future<void> _toggleFromSinglePage(String? profileId) async {
    if (_checkingSinglePageConfig) return;
    if (_status == ProxyStatus.stopped) {
      if (profileId == null) {
        _showError('请先添加机场配置');
        return;
      }
      setState(() => _checkingSinglePageConfig = true);
      try {
        final configs = await _service.getConfigs();
        final airport = configs
            .where((item) => item.id == profileId && item.isSubscription)
            .firstOrNull;
        if (airport != null && !airport.active) {
          await _service.selectConfig(airport.id);
        }
        _config = await _service.getConfigInfo();
      } catch (error) {
        if (mounted) _showError(error);
        return;
      } finally {
        if (mounted) setState(() => _checkingSinglePageConfig = false);
      }
    }
    if (mounted) await _toggle();
  }

  @override
  Widget build(BuildContext context) {
    final busy =
        _status == ProxyStatus.starting || _status == ProxyStatus.stopping;
    final running = _status == ProxyStatus.running;

    if (AppearanceScope.maybeOf(context)?.style == InterfaceStyle.singlePage) {
      return ConfigPage(
        proxyRunning: _status != ProxyStatus.stopped,
        singlePageMenuPreferences: _singlePageMenuPreferences,
        singlePageBuilder: (config) => ProxyPanelPage(
          proxyRunning: running,
          proxyMode: _proxyMode,
          panelVisibilityPreferences: _panelVisibilityPreferences,
          singlePageMenuPreferences: _singlePageMenuPreferences,
          sharedExits: _sharedExits,
          singlePage: config,
          singlePageSettings: _settingsPage(inDrawer: true),
          singlePageStatus: _statusText,
          onSinglePageToggle: busy || _checkingSinglePageConfig
              ? null
              : () => _toggleFromSinglePage(config.profileId),
        ),
      );
    }

    final tab = _selectedHomeTab;
    final navIndex = const [0, 2, 3, 1][tab];

    void handleDestination(int index) {
      if (index == _selectedHomeTab) return;
      setState(() => _selectedHomeTab = index);
      _lastRxBytes = null;
      _lastTxBytes = null;
      _lastTrafficSample = null;
      if (index == 0) {
        _refresh();
        unawaited(_updateTrafficSpeed());
      }
    }

    return Scaffold(
      extendBody: true,
      body: PulseNavigation(
        index: navIndex,
        onSelected: (index) => handleDestination(const [0, 3, 1, 2][index]),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            if (velocity.abs() < 180) return;
            final forward = (velocity < 0) ==
                (Directionality.of(context) == TextDirection.ltr);
            final nextNav = navIndex + (forward ? 1 : -1);
            if (nextNav >= 0 && nextNav < 4) {
              handleDestination(const [0, 3, 1, 2][nextNav]);
            }
          },
          child: IndexedStack(
            index: tab,
            children: [
              PulseScrollingPage(
                title: 'Mclash',
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _traffic,
                    _coreResources,
                    _homeVisibilityPreferences,
                  ]),
                  builder: (context, _) {
                    final traffic = _traffic.value;
                    final resources = _coreResources.value;
                    final showCoreResources = !_homeVisibilityPreferences
                        .current
                        .contains(HomeHiddenItem.coreResources);
                    return PulseDashboard(
                      running: running,
                      busy: busy,
                      status: _statusText,
                      version: _appVersion,
                      detail: running
                          ? _activeServiceMode ?? 'VPN'
                          : _androidProxySettings.transport.serviceLabel,
                      download: _formatSpeed(traffic.download),
                      downloadTotal: _formatSpeed(traffic.rxBytes.toDouble())
                          .replaceAll('/s', ''),
                      uploadTotal: _formatSpeed(traffic.txBytes.toDouble())
                          .replaceAll('/s', ''),
                      upload: _formatSpeed(traffic.upload),
                      showCoreResources: showCoreResources,
                      coreMemory:
                          running ? _formatMemory(resources.memoryBytes) : '--',
                      coreCpu:
                          running ? _formatCpu(resources.cpuPercent) : '--',
                      coreCpuPercent: running ? resources.cpuPercent : null,
                      mode: _proxyMode,
                      changingMode: _changingProxyMode,
                      onToggle: _toggle,
                      onMode: _setProxyMode,
                      onRefresh: _refresh,
                    );
                  },
                ),
              ),
              PulseScrollingPage(
                title: '配置与订阅',
                child: ConfigPage(
                  proxyRunning: _status != ProxyStatus.stopped,
                  menuPreferences: _configMenuPreferences,
                  singlePageMenuPreferences: _singlePageMenuPreferences,
                ),
              ),
              PulseScrollingPage(
                title: '设置',
                child: _settingsPage(),
              ),
              TickerMode(
                enabled: tab == 3,
                child: ProxyPanelPage(
                  proxyRunning: running,
                  proxyMode: _proxyMode,
                  visible: tab == 3,
                  panelVisibilityPreferences: _panelVisibilityPreferences,
                  singlePageMenuPreferences: _singlePageMenuPreferences,
                  sharedExits: _sharedExits,
                ),
              ),
            ],
          ),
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
    required this.inDrawer,
    required this.hideFromRecents,
    required this.onRecentsChanged,
    required this.developerModeEnabled,
    required this.onVpnSettings,
    required this.androidSettings,
    required this.onTransport,
    required this.bootAutoStart,
    required this.onBootAutoStart,
    required this.onNetworkSharing,
    required this.onCoreUpdate,
    required this.bypassLan,
    required this.ipv6,
    required this.onBypassLan,
    required this.onIpv6,
    required this.onAppSelector,
    required this.onNetworkTest,
    required this.onDeveloperSettings,
    required this.onAbout,
  });

  final bool inDrawer;
  final bool hideFromRecents;
  final Future<bool> Function(bool)? onRecentsChanged;
  final AndroidProxySettings androidSettings;
  final ValueChanged<AndroidProxyTransport>? onTransport;
  final bool bootAutoStart;
  final ValueChanged<bool>? onBootAutoStart;
  final Future<void> Function()? onNetworkSharing;
  final Future<void> Function()? onCoreUpdate;
  final bool bypassLan;
  final bool ipv6;
  final ValueChanged<bool>? onBypassLan;
  final ValueChanged<bool>? onIpv6;
  final bool developerModeEnabled;
  final Future<void> Function() onVpnSettings;
  final Future<void> Function() onAppSelector;
  final Future<void> Function() onNetworkTest;
  final Future<void> Function() onDeveloperSettings;
  final Future<void> Function() onAbout;

  @override
  Widget build(BuildContext context) {
    final requiresRoot = androidSettings.transport.requiresRoot;
    const switchPadding =
        EdgeInsets.symmetric(horizontal: PulseSettingsGroup.rowInset);
    final rowHeight = PulseSettingsGroup.rowHeightOf(context);
    final settingLabelStyle = InterfaceTheme.isStandard(context)
        ? null
        : TextStyle(fontSize: Theme.of(context).textTheme.bodyMedium?.fontSize);
    Widget switchRow(String title, bool value, ValueChanged<bool>? onChanged) {
      return SizedBox(
        height: rowHeight,
        child: SwitchListTile.adaptive(
          contentPadding: switchPadding,
          minTileHeight: rowHeight,
          title: UiText(title,
              style: settingLabelStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          value: value,
          onChanged: onChanged,
        ),
      );
    }

    final children = <Widget>[
      const PulseSectionLabel('代理接管'),
      PulseSettingsGroup(children: [
        SettingsDropdown<AndroidProxyTransport>(
          label: '代理模式',
          value: androidSettings.transport,
          options: {
            for (final mode in AndroidProxyTransport.values) mode: mode.label,
          },
          onSelected: onTransport,
        ),
        SettingsCard(
          icon:
              requiresRoot ? Icons.wifi_tethering_rounded : Icons.tune_rounded,
          title: requiresRoot ? '网络共享' : 'VPN 参数',
          onTap: requiresRoot ? onNetworkSharing : onVpnSettings,
        ),
        switchRow('绕过局域网', bypassLan, onBypassLan),
        switchRow('IPv6', ipv6, onIpv6),
        SettingsCard(
            icon: Icons.apps_rounded, title: '分应用代理', onTap: onAppSelector),
      ]),
      const PulseSectionLabel('工具'),
      PulseSettingsGroup(children: [
        SettingsCard(
          icon: Icons.network_check_rounded,
          title: '网络测试',
          onTap: onNetworkTest,
        ),
        if (!requiresRoot)
          _RecentsSwitch(
            initialValue: hideFromRecents,
            onChanged: onRecentsChanged,
          ),
        if (requiresRoot) ...[
          switchRow('开机自启', bootAutoStart, onBootAutoStart),
          SettingsCard(
            icon: Icons.system_update_alt_rounded,
            title: '更新内核',
            onTap: onCoreUpdate,
          ),
        ],
      ]),
      const PulseSectionLabel('界面'),
      PulseSettingsGroup(children: [
        const AppearanceTile(),
      ]),
      const PulseSectionLabel('关于'),
      PulseSettingsGroup(children: [
        if (developerModeEnabled)
          SettingsCard(
              icon: Icons.developer_mode_rounded,
              title: '开发者选项',
              onTap: onDeveloperSettings),
        SettingsCard(
            icon: Icons.info_outline_rounded,
            title: '关于 Mclash',
            onTap: onAbout),
      ]),
    ];
    if (inDrawer) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
              MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
              PulseScrollingPage.topInsetOf(context),
              MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
              18 + MediaQuery.paddingOf(context).bottom),
          sliver: SliverList.list(
            children: children,
          ),
        ),
        const PulseCollapseSlack(),
      ],
    );
  }
}

class _RecentsSwitch extends StatefulWidget {
  const _RecentsSwitch({required this.initialValue, required this.onChanged});

  final bool initialValue;
  final Future<bool> Function(bool)? onChanged;

  @override
  State<_RecentsSwitch> createState() => _RecentsSwitchState();
}

class _RecentsSwitchState extends State<_RecentsSwitch> {
  late bool _hidden = widget.initialValue;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _RecentsSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && oldWidget.initialValue != widget.initialValue) {
      _hidden = widget.initialValue;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rowHeight = PulseSettingsGroup.rowHeightOf(context);
    final settingLabelStyle = InterfaceTheme.isStandard(context)
        ? null
        : TextStyle(fontSize: Theme.of(context).textTheme.bodyMedium?.fontSize);
    return SizedBox(
      height: rowHeight,
      child: SwitchListTile.adaptive(
        key: const ValueKey('hide-from-recents'),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: PulseSettingsGroup.rowInset),
        minTileHeight: rowHeight,
        title: UiText('隐藏多任务卡片',
            style: settingLabelStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        value: _hidden,
        onChanged: widget.onChanged == null || _saving
            ? null
            : (value) async {
                setState(() => _saving = true);
                final saved = await widget.onChanged!(value);
                if (!mounted) return;
                setState(() {
                  if (saved) _hidden = value;
                  _saving = false;
                });
              },
      ),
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
                UiText(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: warning ? colors.error : colors.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                UiText(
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
