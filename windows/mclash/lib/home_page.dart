import 'client_memory.dart';
import 'outbound_route.dart';
import 'single_page_config.dart';
import 'interface_strings.dart';
import 'config_menu_settings.dart';
import 'settings_sheet.dart';
import 'dialog_typography.dart';
import 'core_update_panel.dart';
import 'management_panel.dart';
import 'app_appearance.dart';
import 'glass_style.dart';
import 'pulse_dashboard.dart';
import 'core_connection_form.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_notice.dart';
import 'config_page.dart';
import 'proxy_panel_page.dart';
import 'models.dart';
import 'native_proxy_service.dart';
import 'network_test_page.dart';
import 'proxy_platform_service.dart';
import 'remote_icon_cache.dart';

enum _HomeTab { overview, proxies, configs, settings }

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.service,
    this.configMenuPreferences,
    this.homeVisibilityPreferences,
    this.panelVisibilityPreferences,
    this.singlePageMenuPreferences,
  });

  final ProxyPlatformService? service;
  final ConfigMenuPreferences? configMenuPreferences;
  final HomeVisibilityPreferences? homeVisibilityPreferences;
  final PanelVisibilityPreferences? panelVisibilityPreferences;
  final SinglePageMenuPreferences? singlePageMenuPreferences;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final _configMenuPreferences =
      widget.configMenuPreferences ?? ConfigMenuPreferences();
  late final _homeVisibilityPreferences =
      widget.homeVisibilityPreferences ?? HomeVisibilityPreferences();
  late final _panelVisibilityPreferences =
      widget.panelVisibilityPreferences ?? PanelVisibilityPreferences();
  late final _singlePageMenuPreferences =
      widget.singlePageMenuPreferences ?? SinglePageMenuPreferences();
  late final ProxyPlatformService _service =
      widget.service ?? NativeProxyService.instance;
  NetworkSpeedTestController? _networkSpeedTest;
  final _sharedExits = SharedExitController();

  final _statusNotifier = ValueNotifier(ProxyStatus.checking);
  ProxyStatus get _status => _statusNotifier.value;
  set _status(ProxyStatus value) => _statusNotifier.value = value;
  ConfigInfo _config = const ConfigInfo(exists: false);
  bool _debugLoggingEnabled = false;
  bool _serviceAutoStartEnabled = false;
  bool _ipv6Enabled = false;
  bool _bypassLanEnabled = true;
  NetworkMode _networkMode = NetworkMode.tun;
  NetworkMode _savedNetworkMode = NetworkMode.tun;
  CoreType _coreType = CoreType.mihomo;
  bool _operationDialogOpen = false;
  Timer? _statusTimer;
  Timer? _trafficTimer;
  HttpClient? _trafficClient;
  bool _windowHidden = false;
  bool _samplingTraffic = false;
  _HomeTab _selectedHomeTab = _HomeTab.overview;
  bool _singlePageStyle = false;
  double _downloadBytesPerSecond = 0;
  double _uploadBytesPerSecond = 0;
  double _downloadBytesTotal = 0;
  double _uploadBytesTotal = 0;
  String? _appVersion;
  ({int? memoryBytes, double? cpuPercent})? _coreResources;
  bool get _showCoreResources => !_homeVisibilityPreferences.current
      .contains(HomeHiddenItem.coreResources);
  String _proxyMode = 'rule';
  bool _changingProxyMode = false;
  Future<void>? _statusPoll;
  bool _refreshing = false;
  int _operationGeneration = 0;
  String? _statusError;
  final _coreBusy = ValueNotifier(false);
  final _coreUpdateSignal = ValueNotifier<int>(0);
  final _coreDownloadUrlController =
      TextEditingController(text: defaultCoreDownloadUrl);
  final _coreMirrorUrlController =
      TextEditingController(text: defaultCoreMirrorUrl);
  bool _coreUseMirror = true;
  String _activeCore = '';
  int _activeCoreQuery = 0;
  List<String> _customCores = const [];
  final Map<String, Map<String, dynamic>> _coreForms = {};
  CoreUpdateInfo? _coreInfo;
  bool _coreUpdating = false;
  String? _coreMessage;
  final _settingsBusy = ValueNotifier(false);
  bool get _canEditSettings => _canOperate;

  bool get _canOperate =>
      !_changingProxyMode &&
      !_settingsBusy.value &&
      !_coreBusy.value &&
      (_status == ProxyStatus.running || _status == ProxyStatus.stopped);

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
    _homeVisibilityPreferences.addListener(_onHomeVisibilityChanged);
    unawaited(_homeVisibilityPreferences.load());
    unawaited(CustomCoreStore.load().then((cores) {
      if (mounted && cores.isNotEmpty) setState(() => _customCores = cores);
    }));
    unawaited(_refreshActiveCore());
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    final hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    _memory.apply('balanced', hidden: hidden);
    _windowHidden = hidden;
    RemoteIconCache.instance.configure(proxyResolver: _resolveIconPort);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      unawaited(_readAppVersion().then((version) {
        if (mounted) setState(() => _appVersion = version);
      }));
      await _showUsageNoticeIfNeeded();
      await _refresh();
      if (!mounted) return;
      _startTimers();
    });
    _startStatusTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _singlePageStyle =
        AppearanceScope.maybeOf(context)?.style == InterfaceStyle.singlePage;
  }

  void _selectHomeTab(int index) {
    final tab = _HomeTab.values[index];
    if (_selectedHomeTab == tab) return;
    setState(() => _selectedHomeTab = tab);
    if (tab == _HomeTab.overview) unawaited(_refresh());
  }

  void _openNetworkTest() {
    final speedTest =
        _networkSpeedTest ??= NetworkSpeedTestController(_service);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NetworkTestPage(
          proxyRunning: _status == ProxyStatus.running,
          service: _service,
          speedTest: speedTest,
          sharedExits: _sharedExits,
        ),
      ),
    );
  }

  void _startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _pollStatus(),
    );
  }

  void _startTimers() {
    if (_windowHidden) return;
    _trafficTimer?.cancel();
    _trafficTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateTrafficSpeed(),
    );
    if (_statusTimer == null || !_statusTimer!.isActive) {
      _startStatusTimer();
    }
  }

  void _stopTimers() {
    _statusTimer?.cancel();
    _statusTimer = null;
    _trafficTimer?.cancel();
    _trafficTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) {
      _memory.lifecycle(state != AppLifecycleState.resumed);
    }
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _windowHidden = true;
      _stopTimers();
      _trafficClient?.close(force: true);
      _trafficClient = null;
    } else if (state == AppLifecycleState.resumed) {
      if (_windowHidden) {
        _windowHidden = false;
        _startTimers();
        unawaited(_pollStatus());
      }
      if (_status == ProxyStatus.running) {
        unawaited(_loadProxyMode());
      }
    }
  }

  Future<void> _pollStatus() {
    if (_statusPoll != null) return _statusPoll!;
    if (_operationDialogOpen) return Future.value();
    final task = _detectStatus();
    _statusPoll = task;
    return task.whenComplete(() {
      if (identical(_statusPoll, task)) _statusPoll = null;
    });
  }

  Future<void> _statusAfterOperation() async {
    if (_statusPoll != null) await _statusPoll;
    if (mounted) await _pollStatus();
  }

  Future<void> _detectStatus() async {
    final generation = _operationGeneration;
    final resources = !_singlePageStyle &&
            _showCoreResources &&
            _selectedHomeTab == _HomeTab.overview
        ? _service
            .getCoreResourceStats()
            .onError((_, __) => (memoryBytes: null, cpuPercent: null))
        : null;
    try {
      final next =
          await _service.getProxyStatus().timeout(const Duration(seconds: 12));
      final coreResources =
          next == ProxyStatus.running ? await resources : null;
      if (!mounted || generation != _operationGeneration) return;
      final previous = _status;
      if (previous != next ||
          _statusError != null ||
          _coreResources != coreResources) {
        setState(() {
          _status = next;
          _statusError = null;
          _coreResources = coreResources;
        });
      }
      if (next == ProxyStatus.stopped && previous != next) {
        await _service.syncSystemProxy();
      }
      if (next == ProxyStatus.running && previous != next) {
        unawaited(_loadProxyMode());
      }
    } catch (error) {
      if (!mounted || generation != _operationGeneration) return;
      setState(() {
        _status = ProxyStatus.failed;
        _statusError = error.toString();
      });
    }
  }

  @override
  void dispose() {
    RemoteIconCache.instance.detach(_resolveIconPort);
    _networkSpeedTest?.dispose();
    _sharedExits.dispose();
    _homeVisibilityPreferences.removeListener(_onHomeVisibilityChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopTimers();
    _trafficClient?.close(force: true);
    _trafficClient = null;
    _statusNotifier.dispose();
    _coreBusy.dispose();
    _coreUpdateSignal.dispose();
    _coreDownloadUrlController.dispose();
    _coreMirrorUrlController.dispose();
    for (final form in _coreForms.values) {
      (form['dl'] as TextEditingController).dispose();
      (form['mirror'] as TextEditingController).dispose();
    }
    _settingsBusy.dispose();
    if (widget.configMenuPreferences == null) _configMenuPreferences.dispose();
    if (widget.homeVisibilityPreferences == null) {
      _homeVisibilityPreferences.dispose();
    }
    if (widget.panelVisibilityPreferences == null) {
      _panelVisibilityPreferences.dispose();
    }
    if (widget.singlePageMenuPreferences == null) {
      _singlePageMenuPreferences.dispose();
    }
    super.dispose();
  }

  void _onHomeVisibilityChanged() {
    if (!mounted) return;
    setState(() {});
    if (_showCoreResources) unawaited(_pollStatus());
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
                            AppNotice.show(
                              dialogContext,
                              '保存声明状态失败：$error',
                              error: true,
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
        exit(0);
      }
    } catch (error) {
      if (!mounted) return;
      _showError('读取使用声明状态失败：$error');
    }
  }

  Future<void> _refreshActiveCore() async {
    final request = ++_activeCoreQuery;
    try {
      final core = await _service.getActiveCore();
      if (!mounted || request != _activeCoreQuery || core == _activeCore) {
        return;
      }
      setState(() => _activeCore = core);
      _coreUpdateSignal.value++;
    } catch (_) {
      // A failed status query must not change the last confirmed selection.
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    await _pollStatus();
    try {
      final config = await _service.getConfigInfo();
      final debugLoggingEnabled = await _service.getDebugLoggingEnabled();
      final serviceAutoStartEnabled =
          await _service.getServiceAutoStartEnabled();
      final ipv6Enabled = await _service.getIpv6Enabled();
      final bypassLanEnabled = await _service.getBypassLanEnabled();
      final networkMode = await _service.getNetworkMode();
      final coreType = await _service.getCoreType();
      if (_status != ProxyStatus.failed) await _service.syncSystemProxy();
      if (!mounted) return;
      setState(() {
        _config = config;
        _debugLoggingEnabled = debugLoggingEnabled;
        _serviceAutoStartEnabled = serviceAutoStartEnabled;
        _ipv6Enabled = ipv6Enabled;
        _bypassLanEnabled = bypassLanEnabled;
        _savedNetworkMode = networkMode;
        _networkMode = _status == ProxyStatus.running
            ? (config.runtimeMode == 'tun'
                ? NetworkMode.tun
                : config.runtimeMode == 'proxy'
                    ? NetworkMode.proxy
                    : networkMode)
            : networkMode;
        _coreType = coreType;
      });
      await _refreshActiveCore();
      if (_status == ProxyStatus.running) await _loadProxyMode();
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _updateTrafficSpeed() async {
    if (_samplingTraffic || !mounted || _windowHidden) return;
    if (_status != ProxyStatus.running) {
      if (_downloadBytesPerSecond != 0 ||
          _uploadBytesPerSecond != 0 ||
          _downloadBytesTotal != 0 ||
          _uploadBytesTotal != 0) {
        setState(() {
          _downloadBytesPerSecond = 0;
          _uploadBytesPerSecond = 0;
          _downloadBytesTotal = 0;
          _uploadBytesTotal = 0;
        });
      }
      return;
    }
    if (_singlePageStyle || _selectedHomeTab != _HomeTab.overview) return;
    _samplingTraffic = true;
    final client = _trafficClient ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    try {
      final connection = await _service.getRunningCoreConnectionSettings();
      final request =
          await client.getUrl(connection.endpoint.replace(path: '/traffic'));
      if (connection.secret.isNotEmpty) {
        request.headers.set(
            HttpHeaders.authorizationHeader, 'Bearer ${connection.secret}');
      }
      final response =
          await request.close().timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return;
      }
      final line = await response
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 3));
      if (_windowHidden || _singlePageStyle || client != _trafficClient) return;
      final stats = jsonDecode(line) as Map;
      if (!mounted || _status != ProxyStatus.running) return;
      setState(() {
        _downloadBytesPerSecond = (stats['down'] as num? ?? 0).toDouble();
        _uploadBytesPerSecond = (stats['up'] as num? ?? 0).toDouble();
        _downloadBytesTotal = (stats['downTotal'] as num? ?? 0).toDouble();
        _uploadBytesTotal = (stats['upTotal'] as num? ?? 0).toDouble();
      });
    } catch (_) {
      // The controller may be unavailable while the service is restarting.
      _trafficClient?.close(force: true);
      _trafficClient = null;
    } finally {
      _samplingTraffic = false;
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
    } catch (_) {
      // Keep the last known mode while mihomo is still becoming available.
    }
  }

  Future<void> _setProxyMode(String mode) async {
    if (!_canOperate || _status != ProxyStatus.running || mode == _proxyMode) {
      return;
    }
    final previous = _proxyMode;
    setState(() {
      _changingProxyMode = true;
      _proxyMode = mode;
    });
    try {
      final status = await _service.getProxyStatus();
      if (!mounted) return;
      if (status != ProxyStatus.running) {
        setState(() {
          _status = status;
          _proxyMode = previous;
        });
        return;
      }
      await _proxyControllerRequest(
        'PATCH',
        body: <String, Object>{'mode': mode},
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _proxyMode = previous);
      _showError(error);
    } finally {
      if (mounted) setState(() => _changingProxyMode = false);
    }
  }

  Future<bool> _confirmSettingsEditable() async {
    late final ProxyStatus status;
    try {
      status =
          await _service.getProxyStatus().timeout(const Duration(seconds: 12));
    } catch (error) {
      if (mounted) {
        setState(() {
          _status = ProxyStatus.failed;
          _statusError = error.toString();
        });
      }
      rethrow;
    }
    if (!mounted) return false;
    setState(() => _status = status);
    if (status == ProxyStatus.stopped || status == ProxyStatus.running) {
      return true;
    }
    _showError('代理正在切换状态，请稍后修改设置');
    return false;
  }

  Future<void> _changeSetting(Future<void> Function() action) async {
    if (!_canEditSettings) return;
    setState(() => _settingsBusy.value = true);
    try {
      if (!await _confirmSettingsEditable()) return;
      await action();
      if (mounted && _status == ProxyStatus.running) {
        AppNotice.show(context, '设置已保存，下次启动代理生效');
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _settingsBusy.value = false);
    }
  }

  Future<void> _switchRunMode(CoreType core, NetworkMode target) async {
    if (!_canEditSettings) return;
    final savedMode = await _service.getNetworkMode();
    if (!mounted) return;
    if (target == savedMode && core == _coreType) return;
    await _changeSetting(() async {
      await _service.setCoreType(core);
      await _service.setNetworkMode(target);
      if (_status == ProxyStatus.stopped) {
        await _service.syncSystemProxy();
      }
      if (!mounted) return;
      setState(() {
        _savedNetworkMode = target;
        if (_status == ProxyStatus.stopped) _networkMode = target;
        _coreType = core;
      });
      if (_status == ProxyStatus.stopped) {
        AppNotice.show(
            context, '已切换到 ${target == NetworkMode.tun ? 'TUN' : '系统代理'}');
      }
    });
  }

  Future<void> _showDeveloperSettings() async {
    await showSettingsSheet<void>(
        context: context,
        builder: (sheetContext) => AnimatedBuilder(
            animation:
                Listenable.merge([_statusNotifier, _coreBusy, _settingsBusy]),
            builder: (_, child) => SettingsSheetContent(
                  title: UiText('开发者选项', style: pulseDialogTitleStyle(context)),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    ListTile(
                        leading: const Icon(Icons.settings_ethernet_rounded),
                        title: UiText('内核连接设置',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                    fontSize: 14, fontWeight: FontWeight.w400)),
                        subtitle: const UiText('控制接口、密钥与代理端口'),
                        onTap: _canEditSettings
                            ? _showCoreConnectionSettings
                            : null),
                    if (AppearanceScope.maybeOf(context)?.style !=
                        InterfaceStyle.singlePage)
                      ListTile(
                        leading: const Icon(Icons.visibility_off_outlined),
                        title: const UiText('隐藏'),
                        subtitle: const UiText('首页、配置菜单项、面板'),
                        onTap: () => _showHiddenSettings(sheetContext),
                      ),
                  ]),
                )));
  }

  Future<void> _showHiddenSettings(BuildContext developerContext) async {
    var hiddenHome = await _homeVisibilityPreferences.load();
    var hiddenMenu = await _configMenuPreferences.load();
    var hiddenPanel = await _panelVisibilityPreferences.load();
    if (!developerContext.mounted ||
        ModalRoute.of(developerContext)?.isCurrent != true) {
      return;
    }
    await showSettingsSheet<void>(
      context: developerContext,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final theme = Theme.of(sheetContext);

          Widget option<T>({
            required IconData icon,
            required String title,
            required String emptyLabel,
            required Set<T> hidden,
            required Future<Set<T>?> Function() edit,
            required ValueChanged<Set<T>> onSaved,
          }) =>
              ListTile(
                leading: Icon(icon,
                    size: 20, color: theme.colorScheme.onSurfaceVariant),
                title: UiText(title,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontSize: 14, fontWeight: FontWeight.w400)),
                subtitle: UiText(
                    hidden.isEmpty ? emptyLabel : '已隐藏 ${hidden.length} 项',
                    style: theme.textTheme.bodySmall),
                onTap: () async {
                  try {
                    final updated = await edit();
                    if (updated != null && sheetContext.mounted) {
                      setSheetState(() => onSaved(updated));
                    }
                  } catch (error) {
                    if (mounted) _showError(error);
                  }
                },
              );

          return DialogTypography(
            child: SettingsSheetContent(
              title: UiText('隐藏', style: pulseDialogTitleStyle(sheetContext)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  option(
                    icon: Icons.home_outlined,
                    title: '首页',
                    emptyLabel: '未隐藏任何首页项',
                    hidden: hiddenHome,
                    edit: () => showHiddenHomeItemsDialog(
                        sheetContext, _homeVisibilityPreferences),
                    onSaved: (updated) => hiddenHome = updated,
                  ),
                  option(
                    icon: Icons.tune_rounded,
                    title: '配置菜单项',
                    emptyLabel: '未隐藏任何菜单项',
                    hidden: hiddenMenu,
                    edit: () => showHiddenConfigMenuDialog(
                        sheetContext, _configMenuPreferences),
                    onSaved: (updated) => hiddenMenu = updated,
                  ),
                  option(
                    icon: Icons.dashboard_outlined,
                    title: '面板',
                    emptyLabel: '未隐藏任何面板项',
                    hidden: hiddenPanel,
                    edit: () => showHiddenPanelItemsDialog(
                        sheetContext, _panelVisibilityPreferences),
                    onSaved: (updated) => hiddenPanel = updated,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showCoreConnectionSettings() async {
    if (!_canEditSettings) return;
    try {
      final current = await _service.getCoreConnectionSettings();
      if (!mounted) return;
      final saved = await showSettingsSheet<bool>(
          context: context,
          builder: (_) => CoreConnectionForm(
              initial: current,
              onSave: (settings) async {
                if (!_canEditSettings) throw StateError('代理正在启动或停止，请稍后保存设置');
                await _service.saveCoreConnectionSettings(settings);
              }));
      if (saved == true && mounted) AppNotice.show(context, '设置已保存，下次启动代理生效');
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Widget _settingsSwitchRow({
    required BuildContext context,
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final standard = InterfaceTheme.isStandard(context);
    final rowHeight = PulseSettingsGroup.rowHeightOf(context);
    return SizedBox(
      height: rowHeight,
      child: SwitchListTile.adaptive(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: PulseSettingsGroup.rowInset),
        minTileHeight: rowHeight,
        title: UiText(
          title,
          style: standard ? null : Theme.of(context).textTheme.bodyMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }

  Map<String, dynamic> _coreFormFor(String coreId) {
    if (coreId == 'mihomo') {
      return {
        'dl': _coreDownloadUrlController,
        'mirror': _coreMirrorUrlController,
        'useMirror': _coreUseMirror,
      };
    }
    return _coreForms.putIfAbsent(
      coreId,
      () => {
        'dl': TextEditingController(),
        'mirror': TextEditingController(text: defaultCoreMirrorUrl),
        'useMirror': true,
        'info': null,
        'message': null,
      },
    );
  }

  Future<void> _openCoreManagementPage() async {
    var selectedCoreId = 'mihomo';
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (pageContext) => StatefulBuilder(
          builder: (pageContext, setPageState) => AnimatedBuilder(
            animation: Listenable.merge(
              [_statusNotifier, _coreBusy, _coreUpdateSignal, _settingsBusy],
            ),
            builder: (pageContext, _) {
              final allCores = ['mihomo', 'mclash', ..._customCores];
              final activeIdx = allCores.indexOf(selectedCoreId);
              final safeIdx = activeIdx >= 0 ? activeIdx : 0;
              String activeCoreId() => allCores[safeIdx];
              Widget corePanel(String coreId, {VoidCallback? onDelete}) {
                final isMihomo = coreId == 'mihomo';
                final form = _coreFormFor(coreId);
                final info =
                    isMihomo ? _coreInfo : form['info'] as CoreUpdateInfo?;
                final message =
                    isMihomo ? _coreMessage : form['message'] as String?;
                return PulseSettingsGroup(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (onDelete != null)
                            Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                tooltip: pageContext.tr('删除'),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 20,
                                  color:
                                      Theme.of(pageContext).colorScheme.error,
                                ),
                                onPressed: _coreBusy.value ? null : onDelete,
                              ),
                            ),
                          CoreUpdatePanel(
                            coreLabel: coreId,
                            currentVersion: info?.currentVersion,
                            latestVersion: info?.latestVersion,
                            isPrerelease: info?.isPrerelease ?? false,
                            busy: _coreBusy.value,
                            updating: _coreUpdating,
                            proxyEnabled:
                                _canOperate && _status == ProxyStatus.running,
                            message: message,
                            downloadUrlController:
                                form['dl'] as TextEditingController,
                            mirrorUrlController:
                                form['mirror'] as TextEditingController,
                            useMirror: form['useMirror'] as bool,
                            onUseMirrorChanged: (value) {
                              if (isMihomo) {
                                setState(() => _coreUseMirror = value);
                              } else {
                                form['useMirror'] = value;
                                setPageState(() {});
                              }
                              _coreUpdateSignal.value++;
                            },
                            onCheck: !_canOperate
                                ? null
                                : () => _runCoreOperation(
                                      update: false,
                                      coreId: coreId,
                                    ),
                            onUpdate: !_canOperate
                                ? null
                                : () => _runCoreOperation(
                                      update: true,
                                      coreId: coreId,
                                    ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }

              return PopScope(
                canPop: !_coreBusy.value,
                child: ManagementPanelShell(
                  title: '内核管理',
                  loading: false,
                  activeIndex: safeIdx,
                  onSelect: (index) {
                    if (index >= 0 && index < allCores.length) {
                      setPageState(() => selectedCoreId = allCores[index]);
                    }
                  },
                  pills: [
                    for (final id in allCores)
                      ManagementPillItem(
                        label: id,
                        highlighted: id == _activeCore,
                      ),
                  ],
                  actions: [
                    ManagementToolbarButton(
                      tooltip: '添加内核',
                      icon: Icons.add_rounded,
                      onPressed: _coreBusy.value
                          ? null
                          : () async {
                              final existing = {
                                'mihomo',
                                'mclash',
                                ..._customCores.map((e) => e.toLowerCase()),
                              };
                              final added = await showAddCustomCoreDialog(
                                pageContext,
                                existingLower: existing,
                              );
                              if (added == null || !mounted) return;
                              final next = [..._customCores, added];
                              setState(() => _customCores = next);
                              if (pageContext.mounted) {
                                setPageState(() => selectedCoreId = added);
                              }
                              _coreUpdateSignal.value++;
                              await CustomCoreStore.save(next);
                              if (pageContext.mounted) {
                                AppNotice.show(pageContext, '已添加自定义内核：$added');
                              }
                            },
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
                      enabled: !_coreBusy.value,
                      tooltip: pageContext.tr('更多操作'),
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: (value) {
                        if (value == 'restore') {
                          final coreId = activeCoreId();
                          if (coreId == 'mihomo') {
                            setState(() {
                              _coreDownloadUrlController.text =
                                  defaultCoreDownloadUrl;
                              _coreMirrorUrlController.text =
                                  defaultCoreMirrorUrl;
                              _coreUseMirror = true;
                              _coreMessage = null;
                            });
                          } else {
                            final form = _coreFormFor(coreId);
                            (form['dl'] as TextEditingController).text = '';
                            (form['mirror'] as TextEditingController).text =
                                defaultCoreMirrorUrl;
                            form['useMirror'] = true;
                            form['message'] = null;
                            setPageState(() {});
                          }
                          _coreUpdateSignal.value++;
                          AppNotice.show(pageContext, '已恢复默认');
                        }
                      },
                      itemBuilder: (context) => [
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
                  bodyBuilder: (pageContext, topInset, bottomInset) {
                    final side = MediaQuery.sizeOf(pageContext).width < 380
                        ? 12.0
                        : 16.0;
                    final padding =
                        EdgeInsets.fromLTRB(side, topInset, side, bottomInset);
                    final currentId = activeCoreId();
                    final isCustom =
                        currentId != 'mihomo' && currentId != 'mclash';
                    return ListView(
                      padding: padding,
                      children: [
                        corePanel(
                          currentId,
                          onDelete: !isCustom
                              ? null
                              : () async {
                                  try {
                                    await _service.deleteCustomCore(currentId);
                                  } catch (error) {
                                    if (pageContext.mounted) {
                                      AppNotice.show(
                                        pageContext,
                                        '$error',
                                        error: true,
                                      );
                                    }
                                    return;
                                  }
                                  final next = _customCores
                                      .where((e) => e != currentId)
                                      .toList();
                                  final removed = _coreForms.remove(currentId);
                                  (removed?['dl'] as TextEditingController?)
                                      ?.dispose();
                                  (removed?['mirror'] as TextEditingController?)
                                      ?.dispose();
                                  if (!mounted) return;
                                  setState(() => _customCores = next);
                                  if (pageContext.mounted) {
                                    setPageState(
                                        () => selectedCoreId = 'mihomo');
                                  }
                                  _coreUpdateSignal.value++;
                                  await CustomCoreStore.save(next);
                                },
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _runCoreOperation({
    required bool update,
    String coreId = 'mihomo',
  }) async {
    if (_coreBusy.value ||
        _status == ProxyStatus.starting ||
        _status == ProxyStatus.stopping ||
        _status == ProxyStatus.checking ||
        _status == ProxyStatus.recovering) {
      return;
    }
    final isMihomo = coreId == 'mihomo';
    final form = _coreFormFor(coreId);
    final downloadUrl = (form['dl'] as TextEditingController).text.trim();
    final mirrorUrl = (form['mirror'] as TextEditingController).text.trim();
    final useMirror = form['useMirror'] as bool;
    setState(() {
      _coreUpdating = update;
      if (isMihomo) {
        _coreMessage = null;
      } else {
        form['message'] = null;
      }
      _coreBusy.value = true;
    });
    _coreUpdateSignal.value++;
    try {
      final info = await _service.checkCoreUpdate(
        CoreType.mihomo,
        coreId: coreId,
        downloadUrl: downloadUrl,
        useMirror: useMirror,
        mirrorUrl: mirrorUrl,
      );
      if (isMihomo) {
        _coreInfo = info;
      } else {
        form['info'] = info;
      }
      if (update && info.updateAvailable) {
        if (!mounted ||
            _status == ProxyStatus.starting ||
            _status == ProxyStatus.stopping) {
          throw StateError('代理正在启动或停止，请稍后再更新内核');
        }
        await _service.updateCore(
          CoreType.mihomo,
          coreId: coreId,
          downloadUrl: downloadUrl,
          useMirror: useMirror,
          mirrorUrl: mirrorUrl,
        );
        final doneMessage = '$coreId 内核更新完成';
        if (isMihomo) {
          _coreMessage = doneMessage;
        } else {
          form['message'] = doneMessage;
        }
        try {
          final refreshed = await _service.checkCoreUpdate(
            CoreType.mihomo,
            coreId: coreId,
            downloadUrl: downloadUrl,
            useMirror: useMirror,
            mirrorUrl: mirrorUrl,
          );
          if (isMihomo) {
            _coreInfo = refreshed;
          } else {
            form['info'] = refreshed;
          }
        } catch (error) {
          final errMessage = '内核更新完成，但读取版本失败：$error';
          if (isMihomo) {
            _coreInfo = null;
            _coreMessage = errMessage;
          } else {
            form['info'] = null;
            form['message'] = errMessage;
          }
        }
        await _refreshActiveCore();
        await _pollStatus();
      } else {
        final msg = info.updateAvailable ? '发现新版本' : '当前已是最新稳定版';
        if (isMihomo) {
          _coreMessage = msg;
        } else {
          form['message'] = msg;
        }
      }
    } catch (error) {
      if (mounted) {
        final msg = '${update ? '更新' : '检测'}失败：$error';
        if (isMihomo) {
          _coreMessage = msg;
        } else {
          form['message'] = msg;
        }
        if (update) {
          await _showCoreUpdateFailure(coreId, error);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _coreUpdating = false;
          _coreBusy.value = false;
        });
        _coreUpdateSignal.value++;
      }
    }
  }

  Future<void> _showCoreUpdateFailure(String name, Object error) async {
    String updateLog;
    if (!_debugLoggingEnabled) {
      updateLog = '调试日志未开启，本次更新未写入日志。';
    } else {
      try {
        updateLog = await _service.getDebugLogContent('update.log');
      } catch (logError) {
        updateLog = '读取 update.log 失败：$logError';
      }
    }
    if (!mounted) return;

    final lines = updateLog.trimRight().split('\n');
    final recentLog =
        (lines.length > 80 ? lines.sublist(lines.length - 80) : lines).join(
      '\n',
    );
    final logTitle = _debugLoggingEnabled ? '最近的 update.log' : '调试日志';
    final details = '错误：$error\n\n$logTitle：\n$recentLog';

    await showSettingsSheet<void>(
      context: context,
      builder: (dialogContext) => DialogTypography(
          child: SettingsSheetContent(
        title:
            UiText('$name 内核更新失败', style: pulseDialogTitleStyle(dialogContext)),
        content: SizedBox(
          width: 640,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 520),
            child: SingleChildScrollView(
              child: SelectableText(
                details,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: details));
              if (!dialogContext.mounted) return;
              AppNotice.show(dialogContext, '失败日志已复制');
            },
            icon: const Icon(Icons.copy),
            label: const UiText('复制日志'),
          ),
        ],
      )),
    );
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
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'Mclash',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
      AppNotice.show(dialogContext, '无法打开源码链接');
    }
  }

  Future<void> _toggle() async {
    if (!_canOperate) {
      return;
    }

    _operationGeneration++;
    try {
      if (_status == ProxyStatus.running) {
        setState(() => _status = ProxyStatus.stopping);
        _showOperationWaitDialog('正在停止代理', 3);
        try {
          await _service.stop();
        } finally {
          _closeOperationWaitDialog();
        }
        if (!mounted) return;
        await _statusAfterOperation();
        return;
      }

      if (!_config.exists) {
        _showError('请先上传 mihomo YAML 配置');
        return;
      }

      setState(() => _status = ProxyStatus.starting);
      _showOperationWaitDialog('正在启动代理', 5);
      try {
        await _service.start();
      } finally {
        _closeOperationWaitDialog();
      }
      if (!mounted) return;
      await _statusAfterOperation();
    } catch (error) {
      _closeOperationWaitDialog();
      if (!mounted) return;
      _showError(error);
      await _statusAfterOperation();
    }
  }

  void _showOperationWaitDialog(String title, int seconds) {
    _operationDialogOpen = true;
    unawaited(
      showSettingsSheet<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: DialogTypography(
              child: SettingsSheetContent(
            content: Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      UiText(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      UiText('预计约 $seconds 秒'),
                    ],
                  ),
                ),
              ],
            ),
          )),
        ),
      ).whenComplete(() => _operationDialogOpen = false),
    );
  }

  void _closeOperationWaitDialog() {
    if (!_operationDialogOpen || !mounted) return;
    _operationDialogOpen = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _showDebugLogSettings() async {
    var enabled = _debugLoggingEnabled;
    late final List<DebugLogFile> logs;
    try {
      logs = await _service.getDebugLogs();
    } catch (error) {
      if (mounted) _showError(error);
      return;
    }
    if (!mounted) return;

    final action = await showSettingsSheet<String>(
      context: context,
      builder: (dialogContext) => AnimatedBuilder(
        animation:
            Listenable.merge([_statusNotifier, _coreBusy, _settingsBusy]),
        builder: (_, child) => StatefulBuilder(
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
                    onChanged: !_canEditSettings
                        ? null
                        : (value) => _changeSetting(() async {
                              await _service.setDebugLoggingEnabled(value);
                              if (!mounted) return;
                              setState(() => _debugLoggingEnabled = value);
                              if (dialogContext.mounted) {
                                setDialogState(() => enabled = value);
                              }
                            }),
                  ),
                  const Divider(height: 24),
                  for (final log in logs)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        log.id == 'update.log'
                            ? Icons.system_update_alt_rounded
                            : log.id == 'core.log'
                                ? Icons.memory_rounded
                                : Icons.settings_applications_outlined,
                      ),
                      title: UiText(log.displayName,
                          style: Theme.of(dialogContext).textTheme.bodyMedium),
                      subtitle: UiText(log.description,
                          style: Theme.of(dialogContext).textTheme.bodySmall),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _showDebugLog(log),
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
                onPressed: !_canEditSettings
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
    }
  }

  Future<void> _confirmClearDebugLogs() async {
    if (!_canEditSettings) return;
    final confirmed = await showSettingsSheet<bool>(
          context: context,
          builder: (dialogContext) => AnimatedBuilder(
            animation:
                Listenable.merge([_statusNotifier, _coreBusy, _settingsBusy]),
            builder: (_, child) => DialogTypography(
                child: SettingsSheetContent(
              title:
                  UiText('清除调试日志', style: pulseDialogTitleStyle(dialogContext)),
              content: const UiText(
                '将清空服务日志、mihomo 日志和内核更新日志。'
                '此操作不会删除配置文件。',
                style: TextStyle(fontSize: 14, height: 1.45),
              ),
              actions: [
                FilledButton(
                  style: FilledButton.styleFrom(
                      textStyle: Theme.of(dialogContext)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(fontSize: 14)),
                  onPressed: !_canEditSettings
                      ? null
                      : () => Navigator.of(dialogContext).pop(true),
                  child: const UiText('清除'),
                ),
              ],
            )),
          ),
        ) ??
        false;

    if (!confirmed) return;

    await _changeSetting(() async {
      await _service.clearDebugLogs();
      if (!mounted) return;
      AppNotice.show(context, '调试日志已清除');
    });
  }

  Future<void> _showDebugLog(DebugLogFile file) async {
    try {
      final log = await _service.getDebugLogContent(file.id);
      if (!mounted) return;

      await showSettingsSheet<void>(
        context: context,
        builder: (dialogContext) => DialogTypography(
            child: SettingsSheetContent(
          title: UiText(file.displayName,
              style: pulseDialogTitleStyle(dialogContext)),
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
                AppNotice.show(dialogContext, '日志已复制');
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
    AppNotice.show(context, error.toString(), error: true);
  }

  String get _statusText => switch (_status) {
        ProxyStatus.checking => '检测中',
        ProxyStatus.recovering => '恢复中',
        ProxyStatus.failed => '检测失败',
        ProxyStatus.stopped => '未启动',
        ProxyStatus.starting => '正在启动',
        ProxyStatus.running => '运行中',
        ProxyStatus.stopping => '正在停止',
      };

  Widget _settingsPage(BuildContext context, {bool inDrawer = false}) {
    final children = <Widget>[
      const PulseSectionLabel('代理接管'),
      PulseSettingsGroup(children: [
        SettingsDropdown<NetworkMode>(
          label: '代理模式',
          value: _savedNetworkMode,
          options: const {
            NetworkMode.proxy: '系统代理',
            NetworkMode.tun: 'TUN',
          },
          onSelected: _canEditSettings
              ? (mode) => _switchRunMode(CoreType.mihomo, mode)
              : null,
        ),
        _settingsSwitchRow(
          context: context,
          title: '绕过局域网',
          value: _bypassLanEnabled,
          onChanged: !_canEditSettings
              ? null
              : (enabled) => _changeSetting(() async {
                    await _service.setBypassLanEnabled(enabled);
                    if (_status == ProxyStatus.stopped) {
                      await _service.syncSystemProxy();
                    }
                    if (mounted) {
                      setState(() => _bypassLanEnabled = enabled);
                    }
                  }),
        ),
        _settingsSwitchRow(
          context: context,
          title: 'IPv6',
          value: _ipv6Enabled,
          onChanged: !_canEditSettings
              ? null
              : (enabled) => _changeSetting(() async {
                    await _service.setIpv6Enabled(enabled);
                    if (mounted) {
                      setState(() => _ipv6Enabled = enabled);
                    }
                  }),
        ),
      ]),
      const PulseSectionLabel('工具'),
      PulseSettingsGroup(children: [
        SettingsCard(
            icon: Icons.network_check_rounded,
            title: '网络测试',
            onTap: _openNetworkTest),
        _settingsSwitchRow(
          context: context,
          title: '开机自启',
          value: _serviceAutoStartEnabled,
          onChanged: !_canEditSettings
              ? null
              : (enabled) => _changeSetting(() async {
                    await _service.setServiceAutoStartEnabled(enabled);
                    if (mounted) {
                      setState(() => _serviceAutoStartEnabled = enabled);
                    }
                  }),
        ),
        SettingsDropdown<String>(
          label: '切换内核',
          value: _activeCore,
          options: {
            if (_activeCore.isEmpty) '': '未安装',
            'mihomo': 'mihomo',
            'mclash': 'mclash',
            for (final name in _customCores) name: name,
            if (_activeCore.isNotEmpty &&
                _activeCore != 'mihomo' &&
                _activeCore != 'mclash' &&
                !_customCores.contains(_activeCore))
              _activeCore: _activeCore,
          },
          onSelected: !_canOperate || _status != ProxyStatus.stopped
              ? null
              : (core) async {
                  if (core == _activeCore) return;
                  try {
                    await _service.selectCore(core);
                    if (!mounted) return;
                    _activeCoreQuery++;
                    setState(() => _activeCore = core);
                    final info = core == 'mihomo'
                        ? _coreInfo
                        : _coreFormFor(core)['info'] as CoreUpdateInfo?;
                    final notice = (info?.isPrerelease ?? false) ? '（预览版）' : '';
                    if (context.mounted) {
                      AppNotice.show(context, '已切换内核：$core$notice');
                    }
                    await _pollStatus();
                  } catch (error) {
                    if (mounted) _showError(error);
                  }
                },
        ),
        SettingsCard(
          icon: Icons.memory_rounded,
          title: '内核管理',
          onTap: _openCoreManagementPage,
        ),
        SettingsCard(
            icon: Icons.article_outlined,
            title: '调试日志',
            onTap: _showDebugLogSettings),
      ]),
      const PulseSectionLabel('界面'),
      PulseSettingsGroup(children: [
        const AppearanceTile(),
      ]),
      const PulseSectionLabel('关于'),
      PulseSettingsGroup(children: [
        SettingsCard(
            icon: Icons.developer_mode_rounded,
            title: '开发者选项',
            onTap: _showDeveloperSettings),
        SettingsCard(
            icon: Icons.info_outline_rounded,
            title: '关于 Mclash',
            onTap: _showAbout),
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
            18 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.list(children: children),
        ),
        const PulseCollapseSlack(),
      ],
    );
  }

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
    final busy = _coreBusy.value ||
        (_status != ProxyStatus.running &&
            _status != ProxyStatus.stopped &&
            _status != ProxyStatus.failed);
    final running = _status == ProxyStatus.running;

    final serviceMode = _networkMode == NetworkMode.proxy ? '系统代理' : 'TUN';
    final dashboardBusy = busy || _changingProxyMode || _settingsBusy.value;
    if (AppearanceScope.maybeOf(context)?.style == InterfaceStyle.singlePage) {
      return ConfigPage(
        proxyRunning: _status != ProxyStatus.stopped,
        service: _service,
        proxyStatus: _statusNotifier,
        singlePageMenuPreferences: _singlePageMenuPreferences,
        singlePageBuilder: (config) => ProxyPanelPage(
          proxyRunning: running,
          proxyMode: _proxyMode,
          panelVisibilityPreferences: _panelVisibilityPreferences,
          singlePageMenuPreferences: _singlePageMenuPreferences,
          sharedExits: _sharedExits,
          service: _service,
          singlePage: config,
          singlePageSettings: Builder(
            builder: (context) => _settingsPage(context, inDrawer: true),
          ),
          singlePageStatus: _statusText,
          onSinglePageToggle: dashboardBusy || !_canOperate
              ? null
              : () => _toggleFromSinglePage(config.profileId),
        ),
      );
    }

    final tab = _selectedHomeTab;
    final memory = running ? _coreResources?.memoryBytes : null;
    final cpu = running ? _coreResources?.cpuPercent : null;

    return Scaffold(
      extendBody: true,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: PulseNavigation(
            mobileLayout: true,
            index: tab.index,
            onSelected: _selectHomeTab,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity.abs() < 180) return;
                final forward = (velocity < 0) ==
                    (Directionality.of(context) == TextDirection.ltr);
                final nextNav = tab.index + (forward ? 1 : -1);
                if (nextNav >= 0 && nextNav < _HomeTab.values.length) {
                  _selectHomeTab(nextNav);
                }
              },
              child: IndexedStack(
                index: tab.index,
                children: [
                  PulseScrollingPage(
                    title: 'Mclash',
                    child: PulseDashboard(
                      running: running,
                      busy: dashboardBusy,
                      status: _statusText,
                      version: _appVersion,
                      showCoreResources: _showCoreResources,
                      coreMemory: memory == null
                          ? null
                          : '${(memory / (1024 * 1024)).toStringAsFixed(1)} MB',
                      coreCpu:
                          cpu == null ? null : '${cpu.toStringAsFixed(1)}%',
                      coreCpuPercent: cpu,
                      detail: _statusError == null
                          ? '$serviceMode · ${_config.fileName ?? '未选择配置'}'
                          : '状态检测失败：$_statusError',
                      download: _formatSpeed(_downloadBytesPerSecond),
                      upload: _formatSpeed(_uploadBytesPerSecond),
                      downloadTotal:
                          _formatSpeed(_downloadBytesTotal).split('/').first,
                      uploadTotal:
                          _formatSpeed(_uploadBytesTotal).split('/').first,
                      mode: _proxyMode,
                      changingMode: _changingProxyMode,
                      onToggle: _canOperate ? _toggle : null,
                      onMode: _setProxyMode,
                      onRefresh: _refresh,
                    ),
                  ),
                  TickerMode(
                    enabled: tab == _HomeTab.proxies,
                    child: ProxyPanelPage(
                      proxyRunning: running,
                      proxyMode: _proxyMode,
                      visible: tab == _HomeTab.proxies,
                      panelVisibilityPreferences: _panelVisibilityPreferences,
                      singlePageMenuPreferences: _singlePageMenuPreferences,
                      sharedExits: _sharedExits,
                      service: _service,
                    ),
                  ),
                  PulseScrollingPage(
                    title: '配置与订阅',
                    child: ConfigPage(
                      proxyRunning: _status != ProxyStatus.stopped,
                      service: _service,
                      proxyStatus: _statusNotifier,
                      menuPreferences: _configMenuPreferences,
                      singlePageMenuPreferences: _singlePageMenuPreferences,
                    ),
                  ),
                  PulseScrollingPage(
                    title: '设置',
                    child:
                        Builder(builder: (context) => _settingsPage(context)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: PulseBottomBar(index: tab.index, onSelected: _selectHomeTab),
        ),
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
