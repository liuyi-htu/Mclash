import 'yaml_paths.dart';
import 'core_connection_settings.dart';
import 'node_domain_resolver.dart';
import 'group_proxy_chain.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'single_page_categories.dart' show readSubscriptionSourceLinks;
import 'subscription_config.dart';
import 'bundled_dashboard.dart';
import 'subscription_host.dart'
    show
        normalizeSubscriptionHostComment,
        readSubscriptionHost,
        subscriptionHostComment;
import 'config_management.dart'
    show configGroupDefaultsVersionKey, runtimeConfigGroups;
import 'config_rule.dart';
import 'rule_provider_management.dart'
    show
        defaultHttpProviderProxyGroup,
        referencedRuleProvidersInConfigMap,
        runtimeConfigProxyProviders,
        runtimeConfigRuleProviders;
import 'subscription_links.dart';
import 'subscription_network.dart';

import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'models.dart';
import 'proxy_platform_service.dart';
import 'windows_system_proxy_manager.dart';

typedef ServiceProcessRunner = Future<ProcessResult> Function(
    String executable, List<String> arguments);

class WindowsProxyPlatformService implements ProxyPlatformService {
  WindowsProxyPlatformService({
    String? dataDir,
    this.statusTimeout = const Duration(seconds: 5),
    this.controllerHealthCheck,
    this.subscriptionIdleTimeout = const Duration(seconds: 30),
    String? systemProxyBackupPath,
    RegistryProcessRunner? registryProcessRunner,
    ServiceProcessRunner? serviceProcessRunner,
    this.subscriptionDohEndpoint,
  })  : _dataDirOverride = dataDir,
        _systemProxyBackupPathOverride = systemProxyBackupPath,
        _registryProcessRunner = registryProcessRunner,
        _serviceProcessRunner = serviceProcessRunner;

  bool _addingSubscription = false;

  final Duration statusTimeout;
  final Future<bool> Function()? controllerHealthCheck;
  final Duration subscriptionIdleTimeout;
  final Uri? subscriptionDohEndpoint;
  final String? _dataDirOverride;
  final String? _systemProxyBackupPathOverride;
  final RegistryProcessRunner? _registryProcessRunner;
  final ServiceProcessRunner? _serviceProcessRunner;

  static const _loopbackProxyBypass = <String>['localhost', '127.*'];
  static const _privateNetworkCidrs = <String>[
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '169.254.0.0/16',
    'fc00::/7',
    'fe80::/10',
  ];
  static const _privateProxyBypass = <String>[
    '<local>',
    ..._loopbackProxyBypass,
    '10.*',
    '192.168.*',
    '169.254.*',
    '172.16.*',
    '172.17.*',
    '172.18.*',
    '172.19.*',
    '172.20.*',
    '172.21.*',
    '172.22.*',
    '172.23.*',
    '172.24.*',
    '172.25.*',
    '172.26.*',
    '172.27.*',
    '172.28.*',
    '172.29.*',
    '172.30.*',
    '172.31.*',
  ];
  static const _defaultProfileId = 'default.yaml';
  static const _defaultGeoxUrl = <String, String>{
    'geoip':
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat',
    'geosite':
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat',
    'mmdb':
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb',
  };

  static const _configValidationTimeout = Duration(seconds: 60);
  static const _maxDebugLogReadBytes = 128 * 1024;
  static const _maxDebugLogReadLines = 600;

  String get _dataDir =>
      _dataDirOverride ??
      '${File(Platform.resolvedExecutable).parent.path}\\data';
  String get _profilesDir => '$_dataDir\\profiles';
  String get _logsDir => '$_dataDir\\logs';
  String get _settingsPath => '$_dataDir\\settings.json';
  String get _legacyStatePath => '$_dataDir\\state.json';
  int _configWrites = 0;
  bool _deletingConfig = false;
  bool _startingService = false;
  bool _stoppingService = false;
  int _tempFileCounter = 0;
  Future<void> _settingsQueue = Future<void>.value();
  Future<void> _fileWriteQueue = Future<void>.value();

  File _nextTempFile(String targetPath) => File(
        '$targetPath.$pid.${DateTime.now().microsecondsSinceEpoch}.${++_tempFileCounter}.tmp',
      );

  Future<T> _serializeSettings<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _settingsQueue = _settingsQueue.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<T> _serializeFileWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _fileWriteQueue = _fileWriteQueue.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  String get _configPath => '$_dataDir\\config.yaml';
  String get _serviceExe =>
      '${File(Platform.resolvedExecutable).parent.path}\\MclashService.exe';
  String get _systemProxyBackupPath =>
      _systemProxyBackupPathOverride ??
      '${Platform.environment['LOCALAPPDATA'] ?? _dataDir}\\Mclash\\system-proxy-backup.json';
  WindowsSystemProxyManager get _systemProxyManager =>
      WindowsSystemProxyManager(
        backupPath: _systemProxyBackupPath,
        processRunner: _registryProcessRunner,
      );

  Future<void> _ensureDirectories() async {
    await Directory(_profilesDir).create(recursive: true);
    await Directory(_logsDir).create(recursive: true);
  }

  Future<Map<String, dynamic>?> _readJsonMap(File file) async {
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('${file.path} must contain a JSON object.');
    }
    return decoded;
  }

  Future<void> _writeSettingsUnlocked(Map<String, dynamic> settings) async {
    await _ensureDirectories();
    final temporary = _nextTempFile(_settingsPath);
    try {
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert(settings),
        flush: true,
      );
      await temporary.rename(_settingsPath);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> _writeSettings(Map<String, dynamic> settings) =>
      _serializeSettings(() => _writeSettingsUnlocked(settings));

  Future<Map<String, dynamic>> _readSettings() async {
    final current = await _readJsonMap(File(_settingsPath));
    if (current != null) return current;

    final legacy = await _readJsonMap(File(_legacyStatePath));
    if (legacy == null) return <String, dynamic>{};
    legacy.remove('mihomoPid');
    legacy.remove('message');
    await _writeSettings(legacy);
    return legacy;
  }

  Future<void> _updateSettings(Map<String, dynamic> changes) =>
      _serializeSettings(() async {
        final settings = await _readJsonMap(File(_settingsPath)) ??
            await _readJsonMap(File(_legacyStatePath)) ??
            <String, dynamic>{};
        settings.addAll(changes);
        await _writeSettingsUnlocked(settings);
      });

  Future<Map<String, dynamic>>? _statusFlight;
  Future<Map<String, dynamic>> _status() {
    if (_statusFlight != null) return _statusFlight!;
    late final Future<Map<String, dynamic>> task;
    task = _readServiceStatus().whenComplete(() {
      if (identical(_statusFlight, task)) _statusFlight = null;
    });
    _statusFlight = task;
    return task;
  }

  Future<Map<String, dynamic>> _readServiceStatus() async {
    final result = await _runService('status-json', allowFailure: true);
    try {
      final decoded = jsonDecode(result.stdout.toString().trim());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    if (!File(_serviceExe).existsSync()) {
      throw StateError('MclashService.exe was not found next to Mclash.exe.');
    }
    throw StateError(
      result.stderr.toString().trim().isEmpty
          ? 'Unable to read the Windows service status.'
          : result.stderr.toString().trim(),
    );
  }

  Future<ProcessResult> _runService(
    String command, {
    bool allowFailure = false,
    List<String> extraArgs = const [],
  }) async {
    if (_serviceProcessRunner == null && !await File(_serviceExe).exists()) {
      throw StateError('MclashService.exe was not found next to Mclash.exe.');
    }
    final arguments = <String>[
      command,
      '--base',
      File(_serviceExe).parent.path,
      '--data-dir',
      _dataDir,
      ...extraArgs,
    ];
    final timeout = command == 'status-json' || command == 'autostart-json'
        ? statusTimeout
        : const Duration(minutes: 10);
    late ProcessResult result;
    if (_serviceProcessRunner != null) {
      result =
          await _serviceProcessRunner(_serviceExe, arguments).timeout(timeout);
    } else {
      final process =
          await Process.start(_serviceExe, arguments, runInShell: false);
      final stdout = utf8.decodeStream(process.stdout);
      final stderr = utf8.decodeStream(process.stderr);
      try {
        final values =
            await Future.wait<Object>([process.exitCode, stdout, stderr])
                .timeout(timeout);
        result =
            ProcessResult(process.pid, values[0] as int, values[1], values[2]);
      } on TimeoutException {
        process.kill();
        throw TimeoutException('服务命令 $command 超时', timeout);
      }
    }
    if (!allowFailure && result.exitCode != 0) {
      final message = result.stderr.toString().trim();
      throw StateError(
        message.isEmpty ? '$command failed (${result.exitCode}).' : message,
      );
    }
    return result;
  }

  @override
  Future<bool> isRunning() async => (await _status())['state'] == 'running';

  final _coreResourceClock = Stopwatch()..start();
  ({int createdAt, int cpuTime, int elapsedMicros})? _coreResourceSample;

  @override
  Future<({int? memoryBytes, double? cpuPercent})>
      getCoreResourceStats() async {
    final snapshot = await _status();
    final memory = snapshot['memoryBytes'] as int?;
    final createdAt = snapshot['processCreatedAt'] as int?;
    final cpuTime = snapshot['cpuTime100ns'] as int?;
    final previous = _coreResourceSample;
    final now = _coreResourceClock.elapsedMicroseconds;
    double? cpuPercent;
    if (createdAt != null && cpuTime != null) {
      _coreResourceSample =
          (createdAt: createdAt, cpuTime: cpuTime, elapsedMicros: now);
      if (previous != null &&
          previous.createdAt == createdAt &&
          cpuTime >= previous.cpuTime &&
          now > previous.elapsedMicros) {
        final elapsedTicks = (now - previous.elapsedMicros) * 10;
        cpuPercent = ((cpuTime - previous.cpuTime) *
                100 /
                elapsedTicks /
                Platform.numberOfProcessors)
            .clamp(0, 100)
            .toDouble();
      }
    } else {
      _coreResourceSample = null;
    }
    return (memoryBytes: memory, cpuPercent: cpuPercent);
  }

  @override
  Future<ProxyStatus> getProxyStatus() async {
    final snapshot = await _status();
    if (_stoppingService) return ProxyStatus.stopping;
    if (_startingService && snapshot['state'] != 'running') {
      return ProxyStatus.starting;
    }
    switch (snapshot['state']) {
      case 'stopped':
      case 'not_installed':
        return ProxyStatus.stopped;
      case 'start_pending':
        return ProxyStatus.starting;
      case 'stop_pending':
        return ProxyStatus.stopping;
      case 'running':
        if ((snapshot['mihomoPid'] as num? ?? 0) <= 0) {
          return ProxyStatus.recovering;
        }
        return await (controllerHealthCheck?.call() ?? _checkControllerHealth())
                .timeout(statusTimeout)
            ? ProxyStatus.running
            : ProxyStatus.recovering;
      default:
        throw StateError(snapshot['message']?.toString() ?? '无法读取代理服务状态');
    }
  }

  @override
  Future<CoreConnectionSettings> getCoreConnectionSettings() async {
    final state = await _readSettings();
    if (state['coreConnection'] is Map) {
      return CoreConnectionSettings.fromMap(state['coreConnection'] as Map);
    }
    // Keep the existing profile port as the initial value until explicitly saved.
    final active = state['activeProfile']?.toString();
    final source = _profileMatchesCore(active)
        ? File(_profilePath(active!))
        : File(_configPath);
    final document =
        await source.exists() ? loadYaml(await source.readAsString()) : null;
    return CoreConnectionSettings(
        mixedPort: document is Map
            ? _httpProxyPort(document) ??
                CoreConnectionSettings.defaultMixedPort
            : CoreConnectionSettings.defaultMixedPort);
  }

  @override
  Future<CoreConnectionSettings> getRunningCoreConnectionSettings() async {
    final file = File(_configPath);
    if (!await file.exists()) {
      throw StateError('运行配置不存在');
    }
    final config = loadYaml(await file.readAsString());
    if (config is! Map) throw const FormatException('运行配置无效');
    return CoreConnectionSettings(
        controller: config['external-controller']?.toString() ??
            CoreConnectionSettings.defaultController,
        secret: config['secret']?.toString() ?? '',
        mixedPort: _httpProxyPort(config) ?? 0);
  }

  @override
  Future<void> saveCoreConnectionSettings(
      CoreConnectionSettings settings) async {
    settings.validate();
    _configWrites++;
    try {
      await _requireConfigEditable();
      await _updateSettings({'coreConnection': settings.toMap()});
      if (!await _runtimeIsActive()) await _refreshRuntimeConfig();
    } finally {
      _configWrites--;
    }
  }

  Future<bool> _checkControllerHealth() async {
    final client = HttpClient()
      ..connectionTimeout = statusTimeout
      ..findProxy = (_) => 'DIRECT';
    try {
      return await (() async {
        final connection = await getRunningCoreConnectionSettings();
        final request =
            await client.getUrl(connection.endpoint.replace(path: '/version'));
        if (connection.secret.isNotEmpty) {
          request.headers.set(
              HttpHeaders.authorizationHeader, 'Bearer ${connection.secret}');
        }
        final response = await request.close();
        if (response.statusCode != 200) return false;
        final data = jsonDecode(await utf8.decodeStream(response));
        return data is Map && data['version'] is String;
      })()
          .timeout(statusTimeout);
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> getDelayResults() async =>
      (await _readSettings())['delayResults'] as String? ?? '{}';

  @override
  Future<void> setDelayResults(String json) =>
      _updateSettings({'delayResults': json});

  @override
  Future<List<String>> getProxyGroupOrder() async {
    final config = loadYaml(await getRuntimeConfigContent());
    if (config is! Map || config['proxy-groups'] is! List) return [];
    return [
      for (final group in config['proxy-groups'] as List)
        if (group is Map && group['name'] != null) group['name'].toString(),
    ];
  }

  Future<void> _prepareDashboard() async {
    await installBundledDashboard(Directory('$_dataDir\\dashboard'));
    await _refreshRuntimeConfig();
    // Native service readiness must use the generated configuration, never pending preferences.
    await _updateSettings({
      'runtimeController': (await getRunningCoreConnectionSettings()).toMap()
    });
  }

  Future<void> _recordRunningProfile() async {
    final state = await _readSettings();
    final id = state['activeProfile']?.toString();
    await _updateSettings({
      'runningProfileName':
          _stateMap(state, 'profileNames')[id]?.toString() ?? 'config.yaml',
      'runningNetworkMode': _preferredNetworkMode(state).name,
      'runningBypassLanEnabled': state['bypassLanEnabled'] != false
    });
  }

  @override
  Future<void> start() async {
    if (_startingService || _stoppingService || _configWrites > 0) {
      throw StateError('配置正在保存或更新，请完成后再启动代理');
    }
    _startingService = true;
    _statusFlight = null;
    try {
      await _prepareDashboard();
      final status = await _status();
      if (status['installed'] != true) await _runService('install');
      try {
        await _runService('start');
        await syncSystemProxy();
        await _recordRunningProfile();
      } catch (_) {
        await _setSystemProxyEnabled(false);
        await _runService('stop', allowFailure: true);
        rethrow;
      }
    } finally {
      _statusFlight = null;
      _startingService = false;
    }
  }

  @override
  Future<void> stop() async {
    if (_startingService || _stoppingService) throw StateError('代理正在切换状态');
    _stoppingService = true;
    _statusFlight = null;
    try {
      await _setSystemProxyEnabled(false);
      await _runService('stop');
    } finally {
      _statusFlight = null;
      _stoppingService = false;
    }
  }

  @override
  Future<void> restart() async {
    if (_startingService || _stoppingService || _configWrites > 0) {
      throw StateError('配置正在保存或更新，请完成后再启动代理');
    }
    _startingService = true;
    _statusFlight = null;
    try {
      await _prepareDashboard();
      await _setSystemProxyEnabled(false);
      await _runService('restart');
      try {
        await syncSystemProxy();
        await _recordRunningProfile();
      } catch (_) {
        await _runService('stop', allowFailure: true);
        rethrow;
      }
    } finally {
      _statusFlight = null;
      _startingService = false;
    }
  }

  @override
  Future<void> syncSystemProxy() async {
    final state = await _readSettings();
    final running = await isRunning();
    final mode = running && !_startingService
        ? await _runningNetworkMode(state)
        : _preferredNetworkMode(state);
    await _setSystemProxyEnabled(running && mode == NetworkMode.proxy);
  }

  Future<void> _setSystemProxyEnabled(bool enabled) async {
    if (enabled) {
      final port = await _systemProxyPort();
      final state = await _readSettings();
      final bypassLan = await isRunning() && !_startingService
          ? (state['runningBypassLanEnabled'] ?? state['bypassLanEnabled']) !=
              false
          : state['bypassLanEnabled'] != false;
      await _systemProxyManager.enable(
        port: port,
        bypass: (bypassLan ? _privateProxyBypass : _loopbackProxyBypass).join(
          ';',
        ),
      );
    } else {
      await _systemProxyManager.restore();
    }
    await _notifySystemProxyChanged();
  }

  Future<int> _systemProxyPort() async {
    if (!await File(_configPath).exists()) {
      throw StateError('mihomo configuration does not exist.');
    }
    final document = loadYaml(await File(_configPath).readAsString());
    if (document is! YamlMap) {
      throw const FormatException('mihomo configuration must be a YAML map.');
    }
    return _httpProxyPort(document) ??
        (throw StateError('代理模式需要在配置中设置 mixed-port 或 port。'));
  }

  int? _httpProxyPort(Map document) {
    for (final key in const <String>['mixed-port', 'port']) {
      final value = document[key];
      final port = value is int ? value : int.tryParse(value?.toString() ?? '');
      if (port != null && port >= 1 && port <= 65535) return port;
    }
    return null;
  }

  bool _hasProxyPortSetting(Map document) =>
      const ['mixed-port', 'port', 'socks-port'].any(document.containsKey);

  bool _hasProxyGroupNamed(Object? groups, String name) {
    if (groups is! List) return false;
    return groups.any((item) => item is Map && '${item['name'] ?? ''}' == name);
  }

  Future<void> _notifySystemProxyChanged() async {
    const script = r'''
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WinInetProxy {
  [DllImport("wininet.dll", SetLastError = true)]
  public static extern bool InternetSetOption(IntPtr hInternet, int option, IntPtr buffer, int length);
}
'@
[WinInetProxy]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[WinInetProxy]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
''';
    final result = await Process.run(
        'powershell.exe',
        const <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          script,
        ],
        runInShell: false);
    if (result.exitCode != 0) {
      throw StateError('Windows 系统代理已写入，但刷新系统设置失败。');
    }
  }

  NetworkMode _preferredNetworkMode(Map<String, dynamic> state) =>
      state['networkMode'] == 'proxy' ? NetworkMode.proxy : NetworkMode.tun;

  Future<NetworkMode> _runningNetworkMode(Map<String, dynamic> state) async {
    try {
      final config = loadYaml(await File(_configPath).readAsString());
      if (config is Map && config['tun'] is Map) {
        final enabled = config['tun']['enable'];
        if (enabled is bool) {
          return enabled ? NetworkMode.tun : NetworkMode.proxy;
        }
      }
    } on FileSystemException {
      // The running snapshot remains available if the runtime file cannot be read.
    } on YamlException {
      // The running snapshot remains available if the file cannot be parsed.
    }
    return switch (state['runningNetworkMode'] ?? state['networkMode']) {
      'tun' => NetworkMode.tun,
      _ => NetworkMode.proxy,
    };
  }

  @override
  Future<NetworkMode> getNetworkMode() async =>
      _preferredNetworkMode(await _readSettings());

  @override
  Future<void> setNetworkMode(NetworkMode mode) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      if (await _runtimeIsActive()) {
        await _updateSettings(
            {'networkMode': mode == NetworkMode.tun ? 'tun' : 'proxy'});
        return;
      }
      await _ensureDirectories();
      final state = await _readSettings();
      final preferences = _runtimePreferencesFromState(state);
      final active = state['activeProfile']?.toString();
      File? source;
      if (active != null && _profileMatchesCore(active)) {
        final profile = File(_profilePath(active));
        if (await profile.exists()) source = profile;
      }
      source ??= await File(_configPath).exists() ? File(_configPath) : null;
      if (source != null) {
        await _replaceConfig(
          File(_configPath),
          _runtimeConfig(
            await source.readAsString(),
            mode,
            ipv6Enabled: preferences.ipv6Enabled,
            bypassLanEnabled: preferences.bypassLanEnabled,
            connection: preferences.connection,
          ),
        );
      }
      await _updateSettings(<String, dynamic>{
        'networkMode': mode == NetworkMode.tun ? 'tun' : 'proxy',
      });
    } finally {
      _configWrites--;
    }
  }

  @override
  Future<bool> getIpv6Enabled() async =>
      (await _readSettings())['ipv6Enabled'] == true;

  @override
  Future<void> setIpv6Enabled(bool enabled) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      await _updateSettings(<String, dynamic>{'ipv6Enabled': enabled});
      if (!await _runtimeIsActive()) await _refreshRuntimeConfig();
    } finally {
      _configWrites--;
    }
  }

  @override
  Future<bool> getBypassLanEnabled() async =>
      (await _readSettings())['bypassLanEnabled'] != false;

  @override
  Future<void> setBypassLanEnabled(bool enabled) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      await _updateSettings(<String, dynamic>{'bypassLanEnabled': enabled});
      if (!await _runtimeIsActive()) await _refreshRuntimeConfig();
    } finally {
      _configWrites--;
    }
  }

  _RuntimePreferences _runtimePreferencesFromState(
    Map<String, dynamic> state,
  ) =>
      _RuntimePreferences(
        ipv6Enabled: state['ipv6Enabled'] == true,
        bypassLanEnabled: state['bypassLanEnabled'] != false,
        connection: state['coreConnection'] is Map
            ? CoreConnectionSettings.fromMap(state['coreConnection'] as Map)
            : null,
      );

  List<String> _routeExcludes(Object? existing, bool bypassLanEnabled) {
    final result = existing is Iterable
        ? existing.map((value) => value.toString()).toList()
        : <String>[];
    result.removeWhere(_privateNetworkCidrs.contains);
    if (bypassLanEnabled) result.addAll(_privateNetworkCidrs);
    return result;
  }

  Object? _plainYamlValue(Object? value) {
    if (value is YamlMap) {
      return _plainYamlMap(value);
    }
    if (value is YamlList) {
      return <Object?>[for (final item in value) _plainYamlValue(item)];
    }
    return value;
  }

  Map<Object?, Object?> _plainYamlMap(YamlMap value) => <Object?, Object?>{
        for (final key in value.keys)
          _plainYamlValue(key): _plainYamlValue(value[key]),
      };

  Future<void> _refreshRuntimeConfig() async {
    final state = await _readSettings();
    final active = state['activeProfile']?.toString();
    File? source;
    if (_profileMatchesCore(active)) {
      final profile = File(_profilePath(active!));
      if (await profile.exists()) source = profile;
    }
    final resolvedSource = source ?? File(_configPath);
    if (!await resolvedSource.exists()) return;
    final content = await resolvedSource.readAsString();
    final mode = _preferredNetworkMode(state);
    final preferences = _runtimePreferencesFromState(state);
    await _replaceConfig(
      File(_configPath),
      _runtimeConfig(
        content,
        mode,
        ipv6Enabled: preferences.ipv6Enabled,
        bypassLanEnabled: preferences.bypassLanEnabled,
        connection: preferences.connection,
      ),
    );
  }

  @override
  Future<CoreType> getCoreType() async => CoreType.mihomo;

  bool _profileMatchesCore(String? id) =>
      id != null &&
      RegExp(
        r'^[A-Za-z0-9._-]+\.(yaml|yml)$',
        caseSensitive: false,
      ).hasMatch(id);

  @override
  Future<void> setCoreType(CoreType core) async {
    final state = await _readSettings();
    await _updateSettings(<String, dynamic>{
      'coreType': 'mihomo',
      if (_profileMatchesCore(state['activeProfile']?.toString()))
        'activeMihomoProfile': state['activeProfile'],
    });
  }

  @override
  Future<ConfigInfo> getConfigInfo() async {
    final state = await _readSettings();
    final exists = await File(_configPath).exists();
    final active = state['activeProfile']?.toString();
    final names = state['profileNames'];
    final savedName =
        names is Map && active != null ? names[active]?.toString() : null;
    final running = await _runtimeIsActive();
    final displayName = running
        ? state['runningProfileName']?.toString() ?? savedName
        : savedName;
    return ConfigInfo(
      exists: exists,
      fileName: displayName ?? (exists ? 'config.yaml' : null),
      runtimeMode: (running
              ? await _runningNetworkMode(state)
              : _preferredNetworkMode(state))
          .name,
    );
  }

  String _profilePath(String id) {
    if (!RegExp(
      r'^[A-Za-z0-9._-]+\.(yaml|yml)$',
      caseSensitive: false,
    ).hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid profile id');
    }
    return '$_profilesDir\\$id';
  }

  Map<String, dynamic> _stateMap(Map<String, dynamic> state, String key) =>
      Map<String, dynamic>.from(
        state[key] is Map ? state[key] as Map : const {},
      );

  @override
  Future<List<ConfigProfile>> getConfigs() async {
    await _ensureDirectories();
    var state = await _readSettings();
    var active = state['activeProfile']?.toString();
    final defaultProfile = File(_profilePath(_defaultProfileId));
    if (active == null &&
        state['defaultProfileDeleted'] != true &&
        await File(_configPath).exists() &&
        !await defaultProfile.exists()) {
      await File(_configPath).copy(defaultProfile.path);
      final names = _stateMap(state, 'profileNames')
        ..[_defaultProfileId] = 'config.yaml';
      await _updateSettings(<String, dynamic>{
        'activeProfile': _defaultProfileId,
        'activeMihomoProfile': _defaultProfileId,
        'profileNames': names,
      });
      state = await _readSettings();
      active = _defaultProfileId;
    }
    final rawNames = state['profileNames'];
    final names = rawNames is Map ? rawNames : const <String, dynamic>{};
    final types = _stateMap(state, 'profileTypes');
    final urls = _stateMap(state, 'profileUrls');
    final files = await Directory(_profilesDir)
        .list()
        .where(
          (entity) =>
              entity is File &&
              RegExp(
                r'\.(yaml|yml)$',
                caseSensitive: false,
              ).hasMatch(entity.path),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    final profiles = <ConfigProfile>[];
    for (final file in files) {
      final id = file.uri.pathSegments.last;
      if (!names.containsKey(id) && active != id) {
        continue;
      }
      final stat = await file.stat();
      final cachedSources = types[id]?.toString() == 'subscription'
          ? await _listSubscriptionSources(id, file)
          : const <String>[];
      profiles.add(
        ConfigProfile(
          id: id,
          name: names[id]?.toString() ?? id.substring(0, id.lastIndexOf('.')),
          type: types[id]?.toString() == 'subscription'
              ? 'subscription'
              : 'local',
          url: urls[id]?.toString(),
          subscriptionUserInfo:
              _stateMap(state, 'profileSubscriptionInfo')[id]?.toString(),
          subscriptionResolveDomains: Map<String, bool>.from(
              _stateMap(state, 'profileSubscriptionResolveDomains')[id]
                      as Map? ??
                  const {}),
          subscriptionNames: Map<String, String>.from(
              _stateMap(state, 'profileSubscriptionNames')[id] as Map? ??
                  const {}),
          subscriptionInfos: Map<String, String>.from(
              _stateMap(state, 'profileSubscriptionInfos')[id] as Map? ??
                  const {}),
          subscriptionWebsites: Map<String, String>.from(
              _stateMap(state, 'profileSubscriptionWebsites')[id] as Map? ??
                  const {}),
          subscriptionSources: cachedSources,
          active: active == id,
          exists: true,
          updatedAt: stat.modified.millisecondsSinceEpoch,
        ),
      );
    }
    return profiles;
  }

  @override
  Future<List<ConfigProfile>> importConfigs() async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      await _ensureDirectories();
      const script = r'''Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'mihomo YAML (*.yaml;*.yml)|*.yaml;*.yml'
$dialog.Multiselect = $true
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  $dialog.FileNames | ForEach-Object { [Console]::Out.WriteLine($_) }
}''';
      final picked = await Process.run('powershell.exe', <String>[
        '-NoProfile',
        '-STA',
        '-Command',
        script,
      ]);
      if (picked.exitCode != 0) throw StateError(picked.stderr.toString());
      final paths = const LineSplitter()
          .convert(picked.stdout.toString())
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      if (paths.isEmpty) return getConfigs();
      await _requireConfigEditable();
      final state = await _readSettings();
      final names = Map<String, dynamic>.from(
        state['profileNames'] is Map ? state['profileNames'] as Map : const {},
      );
      String? importedProfileId;
      for (final sourcePath in paths) {
        final source = File(sourcePath);
        final lowerPath = source.path.toLowerCase();
        final extension = lowerPath.endsWith('.yml') ? '.yml' : '.yaml';
        if (!RegExp(
          r'\.(yaml|yml)$',
          caseSensitive: false,
        ).hasMatch(source.path)) {
          throw ArgumentError('mihomo 内核只能导入 YAML 配置。');
        }
        final content = await source.readAsString();
        if (loadYaml(content) is! YamlMap) {
          throw const FormatException('mihomo 配置必须是 YAML 对象。');
        }
        var id = source.uri.pathSegments.last.replaceAll(
          RegExp(r'[^A-Za-z0-9._-]'),
          '_',
        );
        if (!id.toLowerCase().endsWith(extension)) id = '$id$extension';
        var candidate = id;
        var suffix = 2;
        while (await File(_profilePath(candidate)).exists()) {
          candidate =
              '${id.substring(0, id.lastIndexOf('.'))}-$suffix$extension';
          suffix++;
        }
        await source.copy(_profilePath(candidate));
        names[candidate] = id.substring(0, id.lastIndexOf('.'));
        importedProfileId = candidate;
      }
      await _updateSettings(<String, dynamic>{'profileNames': names});
      if (importedProfileId != null) {
        await selectConfig(importedProfileId);
      }
      return getConfigs();
    } finally {
      _configWrites--;
    }
  }

  String _runtimeConfig(
    String content,
    NetworkMode mode, {
    bool ipv6Enabled = false,
    bool bypassLanEnabled = true,
    CoreConnectionSettings? connection,
  }) {
    final document = loadYaml(content);
    if (document is! YamlMap) {
      throw const FormatException('mihomo configuration must be a YAML map.');
    }

    try {
      final editor = YamlEditor(content);
      final rules = runtimeRules(document['rules']);
      if (rules != null) editor.update(['rules'], rules);
      final groups = runtimeConfigGroups(document['proxy-groups']);
      if (groups != null) editor.update(['proxy-groups'], groups);
      final effectiveGroups = groups ?? document['proxy-groups'];
      final defaultProviderProxy =
          _hasProxyGroupNamed(effectiveGroups, defaultHttpProviderProxyGroup)
              ? defaultHttpProviderProxyGroup
              : null;
      final ruleProviders = runtimeConfigRuleProviders(
        document['rule-providers'],
        requiredNames: referencedRuleProvidersInConfigMap(
          document,
          includeDisabledRules: false,
        ),
        pruneUnreferenced: true,
        defaultHttpProxy: defaultProviderProxy,
      );
      if (ruleProviders != null) {
        if (ruleProviders.isEmpty) {
          editor.remove(['rule-providers']);
        } else {
          editor.update(['rule-providers'], ruleProviders);
        }
      }
      final proxyProviders = runtimeConfigProxyProviders(
        document['proxy-providers'],
        defaultHttpProxy: defaultProviderProxy,
      );
      if (proxyProviders != null) {
        editor.update(['proxy-providers'], proxyProviders);
      }
      if (document['geox-url'] == null) {
        editor.update(['geox-url'], _defaultGeoxUrl);
      }
      if (document.containsKey(configGroupDefaultsVersionKey)) {
        editor.remove([configGroupDefaultsVersionKey]);
      }
      final effectiveConnection = connection ?? const CoreConnectionSettings();
      editor.update(
          <Object>['external-controller'], effectiveConnection.controller);
      editor.update(<Object>['secret'], effectiveConnection.secret);
      editor.update(<Object>['external-controller-cors'],
          effectiveConnection.corsConfig());
      if (connection != null) {
        editor.update(<Object>['mixed-port'], connection.mixedPort);
        for (final key in ['port', 'socks-port']) {
          if (document[key] == connection.mixedPort) {
            editor.remove(<Object>[key]);
          }
        }
      } else if (!_hasProxyPortSetting(document)) {
        editor.update(
            <Object>['mixed-port'], CoreConnectionSettings.defaultMixedPort);
      }
      editor.update(<Object>['external-ui'], '$_dataDir\\dashboard');
      for (final key in ['external-ui-url', 'external-ui-name']) {
        if (document.containsKey(key)) editor.remove(<Object>[key]);
      }
      editor.update(<Object>['ipv6'], ipv6Enabled);
      final dns = document['dns'];
      if (dns is YamlMap) {
        editor.update(<Object>['dns', 'ipv6'], ipv6Enabled);
      }
      final enabled = mode == NetworkMode.tun;
      final tun = document['tun'];
      if (tun is YamlMap) {
        editor.update(<Object>['tun', 'enable'], enabled);
        editor.update(<Object>[
          'tun',
          'route-exclude-address',
        ], _routeExcludes(tun['route-exclude-address'], bypassLanEnabled));
        if (enabled) {
          if (!tun.containsKey('stack')) {
            editor.update(<Object>['tun', 'stack'], 'mixed');
          }
          if (!tun.containsKey('auto-route')) {
            editor.update(<Object>['tun', 'auto-route'], true);
          }
          if (!tun.containsKey('auto-detect-interface')) {
            editor.update(<Object>['tun', 'auto-detect-interface'], true);
          }
        }
      } else {
        editor.update(
          <Object>['tun'],
          <String, dynamic>{
            'enable': enabled,
            'route-exclude-address':
                bypassLanEnabled ? _privateNetworkCidrs : const <String>[],
            if (enabled) ...<String, dynamic>{
              'stack': 'mixed',
              'auto-route': true,
              'auto-detect-interface': true,
            },
          },
        );
      }
      return _runtimeYaml(editor.toString(), content);
    } on AliasException {
      final expanded = _runtimeConfigWithExpandedAliases(
        document,
        mode,
        ipv6Enabled: ipv6Enabled,
        bypassLanEnabled: bypassLanEnabled,
        connection: connection,
      );
      return _runtimeYaml(expanded, content);
    }
  }

  String _runtimeYaml(String content, String profile) {
    final document = loadYaml(applyGroupProxyChains(content)) as YamlMap;
    final editor = YamlEditor('{}')..update([], _plainYamlMap(document));
    return normalizeYamlPaths(
        '${subscriptionHostComment(readSubscriptionHost(profile))}\n'
        '${editor.toString().trimRight()}\n');
  }

  String _runtimeConfigWithExpandedAliases(
    YamlMap document,
    NetworkMode mode, {
    required bool ipv6Enabled,
    required bool bypassLanEnabled,
    CoreConnectionSettings? connection,
  }) {
    final runtime = _plainYamlMap(document);
    final rules = runtimeRules(runtime['rules']);
    if (rules != null) runtime['rules'] = rules;
    final groups = runtimeConfigGroups(runtime['proxy-groups']);
    if (groups != null) runtime['proxy-groups'] = groups;
    final defaultProviderProxy = _hasProxyGroupNamed(
            runtime['proxy-groups'], defaultHttpProviderProxyGroup)
        ? defaultHttpProviderProxyGroup
        : null;
    final ruleProviders = runtimeConfigRuleProviders(
      runtime['rule-providers'],
      requiredNames: referencedRuleProvidersInConfigMap(
        runtime,
        includeDisabledRules: false,
      ),
      pruneUnreferenced: true,
      defaultHttpProxy: defaultProviderProxy,
    );
    if (ruleProviders != null) {
      if (ruleProviders.isEmpty) {
        runtime.remove('rule-providers');
      } else {
        runtime['rule-providers'] = ruleProviders;
      }
    }
    final proxyProviders = runtimeConfigProxyProviders(
      runtime['proxy-providers'],
      defaultHttpProxy: defaultProviderProxy,
    );
    if (proxyProviders != null) {
      runtime['proxy-providers'] = proxyProviders;
    }
    if (runtime['geox-url'] == null) {
      runtime['geox-url'] = Map<String, String>.from(_defaultGeoxUrl);
    }
    runtime.remove(configGroupDefaultsVersionKey);
    final effectiveConnection = connection ?? const CoreConnectionSettings();
    runtime['external-controller'] = effectiveConnection.controller;
    runtime['secret'] = effectiveConnection.secret;
    runtime['external-controller-cors'] = effectiveConnection.corsConfig();
    if (connection != null) {
      runtime['mixed-port'] = connection.mixedPort;
      for (final key in ['port', 'socks-port']) {
        if (runtime[key] == connection.mixedPort) runtime.remove(key);
      }
    } else if (!_hasProxyPortSetting(runtime)) {
      runtime['mixed-port'] = CoreConnectionSettings.defaultMixedPort;
    }
    runtime['external-ui'] = '$_dataDir\\dashboard';
    runtime.remove('external-ui-url');
    runtime.remove('external-ui-name');
    runtime['ipv6'] = ipv6Enabled;
    final dns = runtime['dns'];
    if (dns is Map) dns['ipv6'] = ipv6Enabled;

    final enabled = mode == NetworkMode.tun;
    final tun = runtime['tun'];
    if (tun is Map) {
      tun['enable'] = enabled;
      tun['route-exclude-address'] = _routeExcludes(
        tun['route-exclude-address'],
        bypassLanEnabled,
      );
      if (enabled) {
        tun.putIfAbsent('stack', () => 'mixed');
        tun.putIfAbsent('auto-route', () => true);
        tun.putIfAbsent('auto-detect-interface', () => true);
      }
    } else {
      runtime['tun'] = <String, dynamic>{
        'enable': enabled,
        'route-exclude-address':
            bypassLanEnabled ? _privateNetworkCidrs : const <String>[],
        if (enabled) ...<String, dynamic>{
          'stack': 'mixed',
          'auto-route': true,
          'auto-detect-interface': true,
        },
      };
    }

    final editor = YamlEditor('{}');
    editor.update(const <Object>[], runtime);
    return editor.toString();
  }

  Future<String> _runtimeConfigForCurrentMode(String content) async {
    final state = await _readSettings();
    final preferences = _runtimePreferencesFromState(state);
    return _runtimeConfig(
      content,
      _preferredNetworkMode(state),
      ipv6Enabled: preferences.ipv6Enabled,
      bypassLanEnabled: preferences.bypassLanEnabled,
      connection: preferences.connection,
    );
  }

  @override
  Future<ConfigInfo> selectConfig(String id) async {
    _configWrites++;
    try {
      await _requireConfigStopped();
      final source = File(_profilePath(id));
      if (!await source.exists()) {
        throw StateError('The selected profile no longer exists.');
      }
      final content = await source.readAsString();
      await _requireConfigStopped();
      await _replaceConfig(
        File(_configPath),
        await _runtimeConfigForCurrentMode(content),
      );
      await _updateSettings(<String, dynamic>{
        'activeProfile': id,
        'activeMihomoProfile': id,
        'coreType': 'mihomo',
      });
      return getConfigInfo();
    } finally {
      _configWrites--;
    }
  }

  Future<bool> _runtimeIsActive() async {
    final state = (await _status())['state'];
    return state != 'stopped' && state != 'not_installed';
  }

  Future<SubscriptionNetwork> _subscriptionNetwork() async {
    var state = (await _status())['state'];
    if (!_startingService &&
        !_stoppingService &&
        (state == 'stopped' || state == 'not_installed')) {
      return SubscriptionNetwork.system(getProxyStatus);
    }
    for (var i = 0;
        i < 5 && (_startingService || state == 'start_pending');
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      state = (await _status())['state'];
    }
    if (_stoppingService || _startingService || state != 'running') {
      throw StateError('代理状态不可用，请稍后重试。');
    }
    final config = loadYaml(await File(_configPath).readAsString());
    if (config is! Map) throw const FormatException('运行配置无效');
    return SubscriptionNetwork.fromRuntime(config);
  }

  Future<void> _requireConfigEditable() async {
    if (_deletingConfig) throw StateError('配置正在删除，请稍后再试');
    if (_startingService) throw StateError('代理正在启动，请稍后保存配置');
    final state = (await _status())['state'];
    if (state != 'running' && state != 'stopped' && state != 'not_installed') {
      throw StateError('代理正在启动或停止，请稍后保存配置');
    }
    // An upgraded app may attach to a service started by an older version.
    if (state == 'running') {
      final settings = await _readSettings();
      if (!settings.containsKey('runningProfileName') ||
          !settings.containsKey('runningNetworkMode') ||
          !settings.containsKey('runningBypassLanEnabled')) {
        final id = settings['activeProfile']?.toString();
        await _updateSettings({
          'runningProfileName': settings['runningProfileName'] ??
              _stateMap(settings, 'profileNames')[id]?.toString() ??
              'config.yaml',
          'runningNetworkMode': (await _runningNetworkMode(settings)).name,
          'runningBypassLanEnabled': settings['runningBypassLanEnabled'] ??
              settings['bypassLanEnabled'] != false,
        });
      }
    }
  }

  Future<void> _requireConfigStopped() async {
    if (_deletingConfig) throw StateError('配置正在删除，请稍后再试');
    await _checkServiceStopped();
  }

  Future<void> _checkServiceStopped() async {
    final state = (await _status())['state'];
    if (state != 'stopped' && state != 'not_installed') {
      throw StateError('请先停止代理再修改配置');
    }
  }

  @override
  Future<String> getRuntimeConfigContent() async {
    final runtime = File(_configPath);
    final status = (await _status())['state'];
    if (status != 'stopped' && status != 'not_installed') {
      if (!await runtime.exists()) throw StateError('运行配置尚未生成。');
      return runtime.readAsString();
    }
    final state = await _readSettings();
    final id = state['activeProfile']?.toString();
    if (id == null) {
      if (await runtime.exists()) return runtime.readAsString();
      throw StateError('尚未选择配置，请先选择配置。');
    }
    final content = await File(_profilePath(id)).readAsString();
    return _runtimeConfigForCurrentMode(content);
  }

  @override
  Future<String> getConfigContent(String id) =>
      File(_profilePath(id)).readAsString();

  @override
  Future<String> getDefaultConfigContent() =>
      rootBundle.loadString('assets/default-config.yaml');

  @override
  Future<List<ConfigProfile>> createConfigContent(String content) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      final state = await _readSettings();
      if (state['activeProfile'] != null) {
        throw StateError('当前配置已变化，请重新扫码');
      }
      final id = 'local-${DateTime.now().microsecondsSinceEpoch}.yaml';
      await _ensureDirectories();
      await _validateSavedConfig(await _runtimeConfigForCurrentMode(content));
      await _saveProfile(id, content, {
        'activeProfile': id,
        'activeMihomoProfile': id,
        'profileNames': _stateMap(state, 'profileNames')..[id] = '本地配置',
        'profileTypes': _stateMap(state, 'profileTypes')..[id] = 'local',
      });
      return getConfigs();
    } finally {
      _configWrites--;
    }
  }

  @override
  Future<List<ConfigProfile>> saveConfigContent({
    required String id,
    required String content,
  }) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      if (content.trim().isEmpty) {
        throw ArgumentError('Configuration cannot be empty.');
      }
      _profilePath(id);
      final runtime = await _runtimeConfigForCurrentMode(content);
      await _validateSavedConfig(runtime);
      await _serializeFileWrite(() async {
        final state = await _readSettings();
        final profile = File(_profilePath(id));
        final oldContent = await profile.readAsString();
        await _requireConfigEditable();
        await _replaceConfigUnlocked(profile, content);
        try {
          if (state['activeProfile'] == id && !await _runtimeIsActive()) {
            await _replaceConfigUnlocked(File(_configPath), runtime);
          }
        } catch (_) {
          await _replaceConfigUnlocked(profile, oldContent);
          rethrow;
        }
      });
      return getConfigs();
    } finally {
      _configWrites--;
    }
  }

  Future<void> _validateSavedConfig(String runtime) async {
    final candidate = _nextTempFile('$_dataDir\\validate.yaml');
    try {
      await candidate.writeAsString(runtime, flush: true);
      final baseDir = File(Platform.resolvedExecutable).parent.path;
      final selectedFile = File('$_dataDir\\selected-core');
      final selectedId = selectedFile.existsSync()
          ? selectedFile.readAsStringSync().trim()
          : '';
      String? resolved;
      final candidates = <String>[
        if (selectedId.isNotEmpty) '$baseDir\\cores\\$selectedId\\core.exe',
        '$baseDir\\cores\\mihomo\\core.exe',
        '$baseDir\\mihomo.exe',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) {
          resolved = path;
          break;
        }
      }
      if (resolved == null && _serviceProcessRunner == null) {
        throw const FormatException('尚未安装任何内核，请先在「内核管理」中下载 mihomo 或 mclash');
      }
      final executable = resolved ?? '$baseDir\\cores\\mihomo\\core.exe';
      final arguments = <String>['-t', '-d', _dataDir, '-f', candidate.path];
      late final ProcessResult result;
      if (_serviceProcessRunner != null) {
        try {
          result = await _serviceProcessRunner(executable, arguments)
              .timeout(_configValidationTimeout);
        } on TimeoutException {
          throw const FormatException('配置校验超时（60 秒），原配置未修改');
        }
      } else {
        final process = await Process.start(
          executable,
          arguments,
          workingDirectory: _dataDir,
          runInShell: false,
        );
        final stdoutFuture = utf8.decodeStream(process.stdout);
        final stderrFuture = utf8.decodeStream(process.stderr);
        try {
          final values = await Future.wait<Object>(
            [process.exitCode, stdoutFuture, stderrFuture],
          ).timeout(_configValidationTimeout);
          result = ProcessResult(
            process.pid,
            values[0] as int,
            values[1],
            values[2],
          );
        } on TimeoutException {
          process.kill(ProcessSignal.sigkill);
          throw const FormatException('配置校验超时（60 秒），原配置未修改');
        }
      }
      if (result.exitCode != 0) {
        final details = redactSensitiveLogText(
          '${result.stdout}\n${result.stderr}'.trim(),
        );
        throw FormatException(
          '运行配置校验失败（行号对应生成的运行配置）：\n$details',
        );
      }
    } finally {
      if (await candidate.exists()) await candidate.delete();
    }
  }

  Future<void> _replaceConfig(File target, String content) =>
      _serializeFileWrite(() => _replaceConfigUnlocked(target, content));

  Future<void> _replaceConfigUnlocked(File target, String content) =>
      _replaceRawBytes(
        target,
        utf8.encode(
          normalizeYamlPaths(normalizeSubscriptionHostComment(content)),
        ),
      );

  @override
  Future<List<ConfigProfile>> renameConfig({
    required String id,
    required String name,
  }) async {
    _configWrites++;
    try {
      await _requireConfigEditable();
      if (name.trim().isEmpty) {
        throw ArgumentError('Profile name cannot be empty.');
      }
      final state = await _readSettings();
      final names = Map<String, dynamic>.from(
        state['profileNames'] is Map ? state['profileNames'] as Map : const {},
      );
      names[id] = name.trim();
      await _updateSettings(<String, dynamic>{'profileNames': names});
      return getConfigs();
    } finally {
      _configWrites--;
    }
  }

  @override
  Future<List<ConfigProfile>> deleteConfig(String id) async {
    if (_startingService || _stoppingService || _configWrites > 0) {
      throw StateError('代理正在启动或配置正在保存，请稍后删除');
    }
    _configWrites++;
    _deletingConfig = true;
    try {
      await _checkServiceStopped();
      final state = await _readSettings();
      final deletingDefault = id.toLowerCase() == _defaultProfileId;
      final active = state['activeProfile']?.toString();
      final deletingActive = active == id;
      final deletingRuntime = active == null ||
          deletingActive ||
          state['activeMihomoProfile'] == id;
      final nextActive = deletingActive
          ? (await getConfigs())
              .where((profile) => profile.id != id)
              .firstOrNull
              ?.id
          : active;
      final profile = File(_profilePath(id));
      final cache = _subscriptionCache(id);
      final runtime = File(_configPath);
      String? replacement;
      if (deletingRuntime && _profileMatchesCore(nextActive)) {
        final activeFile = File(_profilePath(nextActive!));
        if (await activeFile.exists()) {
          replacement = await _runtimeConfigForCurrentMode(
              await activeFile.readAsString());
        }
      }
      for (final file in [profile, cache, runtime]) {
        for (final suffix in ['.bak', '.tmp']) {
          final artifact = File(file.path + suffix);
          if (await artifact.exists()) await artifact.delete();
        }
      }
      if (deletingRuntime) {
        if (await runtime.exists()) await runtime.delete();
        if (replacement != null) await _replaceConfig(runtime, replacement);
      }
      if (await cache.exists()) await cache.delete();
      if (await profile.exists()) await profile.delete();
      final names = Map<String, dynamic>.from(
        state['profileNames'] is Map ? state['profileNames'] as Map : const {},
      )..remove(id);
      final types = _stateMap(state, 'profileTypes')..remove(id);
      final urls = _stateMap(state, 'profileUrls')..remove(id);
      final changes = <String, dynamic>{
        'profileNames': names,
        'profileTypes': types,
        'profileUrls': urls,
        'profileSubscriptionInfo': _stateMap(state, 'profileSubscriptionInfo')
          ..remove(id),
        'profileSubscriptionResolveDomains':
            _stateMap(state, 'profileSubscriptionResolveDomains')..remove(id),
        'profileSubscriptionNames': _stateMap(state, 'profileSubscriptionNames')
          ..remove(id),
        'profileSubscriptionInfos': _stateMap(state, 'profileSubscriptionInfos')
          ..remove(id),
        'profileSubscriptionWebsites':
            _stateMap(state, 'profileSubscriptionWebsites')..remove(id),
        if (deletingDefault) 'defaultProfileDeleted': true,
        if (deletingActive) 'activeProfile': nextActive,
        if (deletingRuntime)
          'activeMihomoProfile': replacement == null ? null : nextActive,
      };
      await _updateSettings(changes);
      return await getConfigs();
    } finally {
      _deletingConfig = false;
      _configWrites--;
    }
  }

  @override
  Future<List<DebugLogFile>> getDebugLogs() async => const <DebugLogFile>[
        DebugLogFile(
          id: 'service.log',
          displayName: 'Mclash.log',
          description: '服务启动、停止和控制日志',
        ),
        DebugLogFile(
          id: 'core.log',
          displayName: 'core.log',
          description: '内核运行日志',
        ),
        DebugLogFile(
          id: 'update.log',
          displayName: 'update.log',
          description: 'mihomo 内核检测与更新日志',
        ),
      ];

  @override
  Future<String> getDebugLogContent(String id) async {
    final logs = await getDebugLogs();
    if (!logs.any((log) => log.id == id)) {
      throw ArgumentError.value(id, 'id', 'Unknown debug log');
    }
    final file = File('$_logsDir\\$id');
    if (!await file.exists()) return '暂无日志内容。';
    final tail = await readLogTail(
      file,
      maxBytes: _maxDebugLogReadBytes,
      maxLines: _maxDebugLogReadLines,
    );
    if (tail.isEmpty) return '暂无日志内容。';
    return redactSensitiveLogText(tail);
  }

  @override
  Future<bool> getUsageNoticeAccepted() async =>
      (await _readSettings())['usageNoticeAccepted'] == true;
  @override
  Future<void> acceptUsageNotice() =>
      _updateSettings(<String, dynamic>{'usageNoticeAccepted': true});
  @override
  Future<bool> getDebugLoggingEnabled() async =>
      (await _readSettings())['debugLoggingEnabled'] == true;
  @override
  Future<void> setDebugLoggingEnabled(bool enabled) =>
      _updateSettings(<String, dynamic>{'debugLoggingEnabled': enabled});
  @override
  Future<void> clearDebugLogs() async {
    for (final name in const <String>[
      'service.log',
      'core.log',
      'update.log',
    ]) {
      final file = File('$_logsDir\\$name');
      if (await file.exists()) await file.writeAsString('');
    }
    await _runService('clear-runtime-message');
  }

  @override
  Future<bool> getServiceAutoStartEnabled() async {
    final result = await _runService('autostart-json');
    final decoded = jsonDecode(result.stdout.toString().trim());
    final enabled =
        decoded is Map<String, dynamic> && decoded['enabled'] == true;
    if (Platform.isWindows && enabled) await _setUserLogonSync(true);
    return enabled;
  }

  @override
  Future<void> setServiceAutoStartEnabled(bool enabled) async {
    final status = await _status();
    if (status['installed'] != true) {
      if (!enabled) return;
      await _runService('install');
    }
    await _runService(enabled ? 'enable-autostart' : 'disable-autostart');
    try {
      await _setUserLogonSync(enabled);
    } catch (_) {
      if (enabled) await _runService('disable-autostart');
      rethrow;
    }
  }

  Future<void> _setUserLogonSync(bool enabled) async {
    const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
    final base = File(Platform.resolvedExecutable).parent.path;
    final command = '"$_serviceExe" sync-user-proxy --base "$base" '
        '--data-dir "$_dataDir" --proxy-backup "$_systemProxyBackupPath"';
    final arguments = enabled
        ? [
            'add',
            key,
            '/v',
            'MclashProxySync',
            '/t',
            'REG_SZ',
            '/d',
            command,
            '/f'
          ]
        : ['delete', key, '/v', 'MclashProxySync', '/f'];
    final result = await (_registryProcessRunner?.call('reg.exe', arguments) ??
        Process.run('reg.exe', arguments));
    if (result.exitCode != 0 && enabled) {
      throw StateError('无法设置登录后的系统代理同步：${result.stderr}');
    }
  }

  @override
  Future<String> getActiveCore() async {
    try {
      final result = await _runService('installed-cores-json');
      final decoded = jsonDecode(result.stdout.toString().trim());
      if (decoded is Map && decoded['active'] is String) {
        return decoded['active'] as String;
      }
    } catch (_) {}
    throw StateError('无法获取当前内核状态');
  }

  @override
  Future<List<String>> getInstalledCores() async {
    try {
      final result = await _runService('installed-cores-json');
      final decoded = jsonDecode(result.stdout.toString().trim());
      if (decoded is Map && decoded['installed'] is List) {
        return (decoded['installed'] as List).map((e) => '$e').toList();
      }
    } catch (_) {}
    throw StateError('无法获取已安装内核列表');
  }

  @override
  Future<void> selectCore(String coreId) async {
    await _runService('select-core', extraArgs: ['--core-id', coreId]);
  }

  @override
  Future<void> deleteCustomCore(String coreId) async {
    await _runService('delete-core', extraArgs: ['--core-id', coreId]);
  }

  @override
  Future<CoreUpdateInfo> checkCoreUpdate(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  }) async {
    final result = await _runService(
      'core-update-json',
      extraArgs: [
        '--core-id',
        coreId,
        if (downloadUrl != null) ...['--download-url', downloadUrl],
        '--use-mirror=$useMirror',
        if (mirrorUrl != null) ...['--mirror-url', mirrorUrl],
      ],
    );
    final decoded = jsonDecode(result.stdout.toString().trim());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid core update response.');
    }
    return CoreUpdateInfo.fromMap(decoded);
  }

  Future<void>? _coreUpdateTask;
  @override
  Future<void> updateCore(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  }) {
    if (_coreUpdateTask != null) return Future.error(StateError('内核更新正在进行'));
    late final Future<void> task;
    task = _runService(
      'update-core',
      extraArgs: [
        '--core-id',
        coreId,
        if (downloadUrl != null) ...['--download-url', downloadUrl],
        '--use-mirror=$useMirror',
        if (mirrorUrl != null) ...['--mirror-url', mirrorUrl],
      ],
    ).then<void>((_) {}).whenComplete(() {
      if (identical(_coreUpdateTask, task)) _coreUpdateTask = null;
    });
    _coreUpdateTask = task;
    return task;
  }

  bool _looksLikeMihomoConfig(String content) => RegExp(
        r'^\s*(proxies|proxy-providers|proxy-groups|rules|mixed-port|port|socks-port|redir-port|tproxy-port)\s*:',
        caseSensitive: false,
        multiLine: true,
      ).hasMatch(content);

  Future<_SubscriptionDownload> _downloadSubscription(String url,
      {String? previousConfig,
      List<String> previousLinks = const [],
      String? selectedUrl,
      Map<String, String> cachedSources = const {},
      Map<String, String> cachedUserInfos = const {},
      Map<String, String> cachedWebsites = const {},
      Map<String, bool> resolveDomains = const {},
      bool retainExistingNodes = false}) async {
    final links = subscriptionLinks(url);
    if (selectedUrl != null && !links.contains(selectedUrl)) {
      throw ArgumentError('订阅链接不存在');
    }
    final sources = <String, String>{};
    final userInfos = <String, String>{};
    final websites = <String, String>{};
    var totalBytes = 0;
    for (var i = 0; i < links.length; i++) {
      final link = links[i];
      final downloading = selectedUrl == null || link == selectedUrl;
      Future<SubscriptionNetwork>? network;
      Future<SubscriptionNetwork> route() => network ??= _subscriptionNetwork();
      if (!downloading) {
        final cached = cachedSources[link];
        if (cached == null) continue;
        sources[link] = cached;
        if (cachedUserInfos[link] != null) {
          userInfos[link] = cachedUserInfos[link]!;
        }
        if (cachedWebsites[link] case final website?) {
          websites[link] = website;
        }
      } else {
        try {
          final download =
              await _downloadSubscriptionSource(link, await route());
          sources[link] = download.content;
          if (download.subscriptionUserInfo != null) {
            userInfos[link] = download.subscriptionUserInfo!;
          }
          if (download.website case final website? when website.isNotEmpty) {
            websites[link] = website;
          }
        } catch (error) {
          if (links.length == 1) rethrow;
          throw StateError(
              '第 ${i + 1} 个订阅下载失败：${redactSensitiveLogText(error.toString())}；原配置已保留');
        }
      }
      totalBytes += utf8.encode(sources[link]!).length;
      if (totalBytes > 16 * 1024 * 1024) throw StateError('订阅总内容超过 16 MB 限制');
      final normalized = mergeSubscriptionSources([sources[link]!]);
      sources[link] = downloading && resolveDomains[link] == true
          ? await resolveNodeDomains(normalized, lookup: (host) async {
              return (await route())
                  .lookup(host, endpoint: subscriptionDohEndpoint);
            })
          : normalized;
    }
    return _SubscriptionDownload(
      content: buildSubscriptionConfig(
        await getDefaultConfigContent(),
        mergeSubscriptionSources(sources.values.toList()),
        previousConfig: previousConfig,
        previousLinks: previousLinks,
        links: sources.keys.toList(),
        retainExistingNodes: retainExistingNodes,
      ),
      subscriptionUserInfo: links.length == 1 ? userInfos[links.single] : null,
      sources: sources,
      subscriptionInfos: userInfos,
      subscriptionWebsites: websites,
    );
  }

  Future<_SubscriptionDownload> _downloadSubscriptionSource(
      String url, SubscriptionNetwork network) async {
    final uri = Uri.parse(url);
    final client = network.client(const Duration(seconds: 15));
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request.followRedirects = true;
        request.maxRedirects = 5;
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/yaml, text/yaml, text/plain, */*',
        );
        request.headers.set(HttpHeaders.userAgentHeader, 'clash.meta');
        final response = await request.close().timeout(subscriptionIdleTimeout);
        final bytes = <int>[];
        await for (final chunk in response.timeout(subscriptionIdleTimeout)) {
          bytes.addAll(chunk);
          if (bytes.length > 16 * 1024 * 1024) {
            throw StateError('订阅内容超过 16 MB 限制。');
          }
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('订阅服务器返回 HTTP ${response.statusCode}。', uri: uri);
        }
        String content;
        try {
          content = utf8.decode(bytes);
        } on FormatException {
          throw const FormatException('订阅内容不是有效的 UTF-8 文本。');
        }
        if (content.startsWith('\uFEFF')) content = content.substring(1);
        if (content.trim().isEmpty) {
          throw StateError('订阅服务器返回了空内容。');
        }
        if (!_looksLikeMihomoConfig(content)) {
          throw StateError('订阅内容不是 mihomo/Clash YAML 配置，请检查订阅链接类型。');
        }
        return _SubscriptionDownload(
          content: content,
          subscriptionUserInfo: response.headers.value('subscription-userinfo'),
          website:
              response.headers['profile-web-page-url']?.firstOrNull?.trim(),
        );
      })();
    } on TimeoutException {
      throw StateError('连接订阅服务器超时。');
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _subscriptionContent(String id) async {
    final file = File(_profilePath(id));
    return await file.exists() ? file.readAsString() : null;
  }

  File _subscriptionCache(String id) =>
      File('${_profilePath(id)}.subscriptions.json');

  Future<SubscriptionCacheRead> _readSubscriptionCacheState(String id) async {
    final file = _subscriptionCache(id);
    try {
      if (!await file.exists()) {
        return const SubscriptionCacheRead(SubscriptionCacheStatus.missing);
      }
      final raw = await file.readAsString();
      if (raw.startsWith('\uFEFF')
          ? raw.substring(1).trim().isEmpty
          : raw.trim().isEmpty) {
        return const SubscriptionCacheRead(SubscriptionCacheStatus.corrupted);
      }
      final parsed = parseSubscriptionSourcesJsonStrict(raw);
      if (parsed.isEmpty) {
        return const SubscriptionCacheRead(SubscriptionCacheStatus.empty);
      }
      return SubscriptionCacheRead(SubscriptionCacheStatus.valid, parsed);
    } on FileSystemException {
      return const SubscriptionCacheRead(SubscriptionCacheStatus.readError);
    } on FormatException {
      return const SubscriptionCacheRead(SubscriptionCacheStatus.corrupted);
    } on TypeError {
      return const SubscriptionCacheRead(SubscriptionCacheStatus.corrupted);
    }
  }

  Future<List<String>> _listSubscriptionSources(String id, File file) async {
    try {
      final content = await file.readAsString();
      final embedded = readSubscriptionSourceLinks(content);
      if (embedded != null && embedded.isNotEmpty) return embedded;
    } on FileSystemException {
      // Ignore profile read failures here so the remaining list still loads.
    } on FormatException {
      // Ignore non-UTF8 or malformed profile metadata when listing profiles.
    }
    final cache = await _readSubscriptionCacheState(id);
    if (cache.status == SubscriptionCacheStatus.valid) {
      return cache.sources.keys.toList();
    }
    return const <String>[];
  }

  Future<void> _replaceRawBytes(File target, List<int> bytes) async {
    final temporary = _nextTempFile(target.path);
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      if (await target.exists()) await target.copy('${target.path}.bak');
      await temporary.rename(target.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> _saveSubscription(String id, _SubscriptionDownload download,
          Map<String, dynamic> changes,
          {bool creating = false,
          ({String url, String? content})? refreshBase}) =>
      _saveProfile(id, download.content, changes,
          sources: download.sources,
          requireRegistered: !creating,
          refreshBase: refreshBase);

  Future<void> _saveProfile(
      String id, String content, Map<String, dynamic> changes,
      {Map<String, String>? sources,
      bool requireRegistered = false,
      ({String url, String? content})? refreshBase}) async {
    _configWrites++;
    try {
      await _serializeFileWrite(() async {
        final state = await _readSettings();
        final profile = File(_profilePath(id));
        if (requireRegistered &&
            state['activeProfile'] != id &&
            !_stateMap(state, 'profileNames').containsKey(id) &&
            !_stateMap(state, 'profileTypes').containsKey(id)) {
          throw StateError('配置已删除，无法保存订阅更新');
        }
        if (refreshBase != null &&
            (_stateMap(state, 'profileUrls')[id] != refreshBase.url ||
                await _subscriptionContent(id) != refreshBase.content)) {
          throw StateError('配置已变化，请重新更新订阅');
        }
        final cacheFile = _subscriptionCache(id);
        final yamlFiles = <File, String>{
          profile: content,
          if ((changes['activeProfile'] ?? state['activeProfile']) == id &&
              !await _runtimeIsActive())
            File(_configPath): await _runtimeConfigForCurrentMode(content),
        };
        final allFiles = <File>[
          ...yamlFiles.keys,
          if (sources != null) cacheFile,
        ];
        final previousBytes = <File, Uint8List?>{};
        for (final file in allFiles) {
          try {
            previousBytes[file] = await file.readAsBytes();
          } on PathNotFoundException {
            // Only a genuinely absent file may be deleted during rollback.
            previousBytes[file] = null;
          }
        }
        await _requireConfigEditable();
        await _ensureDirectories();
        try {
          for (final entry in yamlFiles.entries) {
            await _replaceConfigUnlocked(entry.key, entry.value);
          }
          if (sources != null) {
            await _replaceRawBytes(cacheFile, utf8.encode(jsonEncode(sources)));
          }
          await _writeSettings({...state, ...changes});
        } catch (_) {
          for (final entry in previousBytes.entries) {
            if (entry.value == null) {
              if (await entry.key.exists()) await entry.key.delete();
            } else {
              await _replaceRawBytes(entry.key, entry.value!);
            }
          }
          await _writeSettings(state);
          rethrow;
        }
      });
    } finally {
      _configWrites--;
    }
  }

  String _newSubscriptionId() =>
      'subscription-${DateTime.now().microsecondsSinceEpoch}.yaml';

  @override
  Future<List<ConfigProfile>> addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  }) async {
    if (_addingSubscription) throw StateError('正在添加机场配置，请稍后再试');
    _addingSubscription = true;
    try {
      return await _addSubscription(
          name: name,
          url: url,
          subscriptionNames: subscriptionNames,
          subscriptionResolveDomains: subscriptionResolveDomains);
    } finally {
      _addingSubscription = false;
    }
  }

  void _requireSingleSubscription(Map<String, dynamic> state) {
    if (_stateMap(state, 'profileTypes').containsValue('subscription')) {
      throw StateError('只能添加一个机场配置，请在已有配置中添加机场');
    }
  }

  Future<List<ConfigProfile>> _addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  }) async {
    await _requireConfigEditable();
    _requireSingleSubscription(await _readSettings());
    final cleanName = name.trim();
    if (cleanName.isEmpty) throw ArgumentError('请输入订阅名称。');
    final cleanUrl = normalizeSubscriptionLinks(url);
    final resolutions = subscriptionResolveDomains ?? const <String, bool>{};
    final content = await getDefaultConfigContent();
    final id = _newSubscriptionId();
    await _requireConfigEditable();
    final state = await _readSettings();
    _requireSingleSubscription(state);
    final names = _stateMap(state, 'profileNames')..[id] = cleanName;
    final types = _stateMap(state, 'profileTypes')..[id] = 'subscription';
    final urls = _stateMap(state, 'profileUrls')..[id] = cleanUrl;
    final airportNames = subscriptionNames ??
        Map<String, String>.from(
            _stateMap(state, 'profileSubscriptionNames')[id] as Map? ??
                const {});
    await _saveProfile(id, content, <String, dynamic>{
      if (state['activeProfile'] == null) ...{
        'activeProfile': id,
        'activeMihomoProfile': id,
        'coreType': 'mihomo',
      },
      'profileNames': names,
      'profileTypes': types,
      'profileUrls': urls,
      'profileSubscriptionResolveDomains':
          _stateMap(state, 'profileSubscriptionResolveDomains')
            ..[id] = {
              for (final link in subscriptionLinks(cleanUrl))
                link: resolutions[link] ?? false
            },
      'profileSubscriptionNames': _stateMap(state, 'profileSubscriptionNames')
        ..[id] = {
          for (final link in subscriptionLinks(cleanUrl))
            if (airportNames.containsKey(link))
              link: airportNames[link]!.trim(),
        },
    }, sources: const {});
    return getConfigs();
  }

  @override
  Future<List<ConfigProfile>> editSubscriptionAirport(String id,
      {String? oldUrl,
      String? name,
      String? url,
      List<String>? order,
      bool? resolveDomains}) async {
    await _requireConfigEditable();
    final state = await _readSettings();
    final types = _stateMap(state, 'profileTypes');
    final type = types[id] ?? (state['activeProfile'] == id ? 'local' : null);
    final convertingLocal =
        type == 'local' && oldUrl == null && order == null && url != null;
    if (type != 'subscription' && !convertingLocal) {
      throw StateError('这不是订阅配置');
    }
    final links = convertingLocal
        ? <String>[]
        : subscriptionLinks(
            _stateMap(state, 'profileUrls')[id]?.toString() ?? '');
    final next = [...links];
    final names = Map<String, String>.from(
        _stateMap(state, 'profileSubscriptionNames')[id] as Map? ?? const {});
    final resolutions = Map<String, bool>.from(
        _stateMap(state, 'profileSubscriptionResolveDomains')[id] as Map? ??
            const {});
    final oldResolution = resolutions[oldUrl] ?? false;
    final newUrl = url == null ? null : subscriptionLinks(url).single;
    if (order != null) {
      if (order.length != links.length ||
          order.toSet().length != links.length ||
          !order.toSet().containsAll(links)) {
        throw ArgumentError('机场排序无效');
      }
      next
        ..clear()
        ..addAll(order);
    } else {
      if (oldUrl != null && !links.contains(oldUrl)) throw StateError('找不到机场');
      if (oldUrl == null && newUrl == null) throw ArgumentError('订阅链接不能为空');
      if (newUrl != null) {
        if (name == null || name.trim().isEmpty) {
          throw ArgumentError('机场名称不能为空');
        }
        if (newUrl != oldUrl && links.contains(newUrl)) {
          throw ArgumentError('订阅链接重复');
        }
      }
      if (oldUrl == null) {
        next.add(newUrl!);
      } else {
        final index = next.indexOf(oldUrl);
        if (newUrl == null) {
          next.removeAt(index);
        } else {
          next[index] = newUrl;
        }
        names.remove(oldUrl);
        resolutions.remove(oldUrl);
      }
      if (newUrl != null) {
        names[newUrl] = name!.trim();
        resolutions[newUrl] = resolveDomains ?? oldResolution;
      }
    }
    if (next.isEmpty) throw StateError('删除最后一个机场时请删除配置');
    final changes = <String, dynamic>{
      if (convertingLocal) 'profileTypes': types..[id] = 'subscription',
      'profileSubscriptionResolveDomains':
          _stateMap(state, 'profileSubscriptionResolveDomains')
            ..[id] = resolutions,
      'profileUrls': _stateMap(state, 'profileUrls')..[id] = next.join('\n'),
      'profileSubscriptionNames': _stateMap(state, 'profileSubscriptionNames')
        ..[id] = names,
      ..._subscriptionUsageForLinks(state, id, next),
    };
    final existingInfos = Map<String, String>.from(
        _stateMap(state, 'profileSubscriptionInfos')[id] as Map? ?? const {});
    final existingWebsites = Map<String, String>.from(
        _stateMap(state, 'profileSubscriptionWebsites')[id] as Map? ??
            const {});
    if (convertingLocal) {
      await _saveProfile(
          id, markLocalNodes(await getConfigContent(id)), changes,
          sources: const {}, requireRegistered: true);
    } else if (order != null && next.join('\n') != links.join('\n')) {
      await _requireConfigEditable();
      final existing = await _subscriptionContent(id);
      if (existing != null) {
        final cacheRead = await _readSubscriptionCacheState(id);
        final resolved = resolveSubscriptionSources(
          existing,
          cacheRead,
          links,
          infos: existingInfos,
          websites: existingWebsites,
        );
        if (resolved.isAmbiguous) {
          throw StateError(resolved.message!);
        }
        final actualSources = resolved.links;
        if (actualSources.isEmpty) {
          await _updateSettings(changes);
        } else {
          final nextSources = [
            for (final link in next)
              if (actualSources.contains(link)) link,
            for (final link in actualSources)
              if (!next.contains(link)) link,
          ];
          final reorderedContent =
              reorderAirportConfig(existing, actualSources, nextSources);
          // Validate generated YAML before persisting.
          await _runtimeConfigForCurrentMode(reorderedContent);
          final reorderedSources =
              cacheRead.status != SubscriptionCacheStatus.valid
                  ? null
                  : <String, String>{
                      for (final link in nextSources)
                        if (cacheRead.sources.containsKey(link))
                          link: cacheRead.sources[link]!,
                      for (final entry in cacheRead.sources.entries)
                        if (!nextSources.contains(entry.key))
                          entry.key: entry.value,
                    };
          await _saveProfile(id, reorderedContent, changes,
              sources: reorderedSources, requireRegistered: true);
        }
      } else {
        await _updateSettings(changes);
      }
    } else {
      await _requireConfigEditable();
      final linksChanged = next.join('\n') != links.join('\n');
      String? stampedContent;
      if (linksChanged) {
        final existing = await _subscriptionContent(id);
        if (existing != null && readSubscriptionSourceLinks(existing) == null) {
          final cacheRead = await _readSubscriptionCacheState(id);
          final resolved = resolveSubscriptionSources(
            existing,
            cacheRead,
            links,
            infos: existingInfos,
            websites: existingWebsites,
          );
          if (!resolved.isAmbiguous && resolved.links.isNotEmpty) {
            final stamped =
                writeSubscriptionSourceLinks(existing, resolved.links);
            await _runtimeConfigForCurrentMode(stamped);
            stampedContent = stamped;
          }
        }
      }
      if (stampedContent != null) {
        await _saveProfile(id, stampedContent, changes,
            sources: null, requireRegistered: true);
      } else {
        await _updateSettings(changes);
      }
    }
    return getConfigs();
  }

  Map<String, dynamic> _subscriptionUsageForLinks(
      Map<String, dynamic> state, String id, List<String> links) {
    final infos = _stateMap(state, 'profileSubscriptionInfos');
    final websites = _stateMap(state, 'profileSubscriptionWebsites');
    Map<String, dynamic> retained(Map<String, dynamic> index) =>
        Map<String, dynamic>.from(index[id] as Map? ?? const {})
          ..removeWhere((link, _) => !links.contains(link));
    final activeInfos = retained(infos);
    return {
      'profileSubscriptionInfos': infos..[id] = activeInfos,
      'profileSubscriptionWebsites': websites..[id] = retained(websites),
      'profileSubscriptionInfo': _stateMap(state, 'profileSubscriptionInfo')
        ..[id] = links.length == 1 ? activeInfos[links.single] : null,
    };
  }

  @override
  Future<List<ConfigProfile>> refreshSubscription(String id,
      {String? url}) async {
    await _requireConfigEditable();
    final state = await _readSettings();
    if (_stateMap(state, 'profileTypes')[id] != 'subscription') {
      throw StateError('所选配置不是机场订阅。');
    }
    final storedUrl = _stateMap(state, 'profileUrls')[id]?.toString();
    if (storedUrl == null || storedUrl.isEmpty) throw StateError('订阅链接不存在。');
    final profileLinks = subscriptionLinks(storedUrl);
    final cacheRead = await _readSubscriptionCacheState(id);
    final existingContent = await _subscriptionContent(id);
    final savedInfos = Map<String, String>.from(
        _stateMap(state, 'profileSubscriptionInfos')[id] as Map? ?? const {});
    final savedWebsites = Map<String, String>.from(
        _stateMap(state, 'profileSubscriptionWebsites')[id] as Map? ??
            const {});
    final resolvedSources = resolveSubscriptionSources(
      existingContent,
      cacheRead,
      profileLinks,
      infos: savedInfos,
      websites: savedWebsites,
    );
    final partialRefresh = url != null && profileLinks.length > 1;
    if (partialRefresh) {
      if (cacheRead.status == SubscriptionCacheStatus.corrupted ||
          cacheRead.status == SubscriptionCacheStatus.readError) {
        throw StateError('订阅缓存已损坏或无法读取，无法单独更新单个机场；请先更新全部订阅以重建缓存，原配置已保留');
      }
      if (resolvedSources.isAmbiguous) {
        throw StateError(resolvedSources.message!);
      }
      final activeSources = resolvedSources.links;
      final missingOtherCache = profileLinks.any((other) =>
          other != url &&
          activeSources.contains(other) &&
          !cacheRead.sources.containsKey(other));
      if (missingOtherCache) {
        throw StateError('其他机场缺少订阅缓存，无法单独更新此机场；请先更新全部订阅，原配置已保留');
      }
    }
    final cached = cacheRead.status == SubscriptionCacheStatus.valid
        ? cacheRead.sources
        : const <String, String>{};
    final previousLinks = resolvedSources.isAmbiguous
        ? (readSubscriptionSourceLinks(existingContent) ?? const <String>[])
        : resolvedSources.links;
    final download = await _downloadSubscription(storedUrl,
        previousLinks: previousLinks,
        retainExistingNodes: cacheRead.status == SubscriptionCacheStatus.empty,
        resolveDomains: Map<String, bool>.from(
            _stateMap(state, 'profileSubscriptionResolveDomains')[id] as Map? ??
                const {}),
        previousConfig: existingContent,
        selectedUrl: url,
        cachedSources: cached,
        cachedUserInfos: savedInfos,
        cachedWebsites: savedWebsites);
    await _requireConfigEditable();
    final latest = await _readSettings();
    if (_stateMap(latest, 'profileUrls')[id] != storedUrl) {
      throw StateError('配置已变化，请重新更新订阅');
    }
    await _saveSubscription(id, download, {
      'profileSubscriptionInfos': _stateMap(latest, 'profileSubscriptionInfos')
        ..[id] = download.subscriptionInfos,
      'profileSubscriptionWebsites':
          _stateMap(latest, 'profileSubscriptionWebsites')
            ..[id] = download.subscriptionWebsites,
      'profileSubscriptionInfo': _stateMap(latest, 'profileSubscriptionInfo')
        ..[id] = download.subscriptionUserInfo
    }, refreshBase: (
      url: storedUrl,
      content: existingContent
    ));
    return getConfigs();
  }
}

class _SubscriptionDownload {
  const _SubscriptionDownload({
    required this.content,
    this.subscriptionUserInfo,
    this.sources = const {},
    this.subscriptionInfos = const {},
    this.website,
    this.subscriptionWebsites = const {},
  });

  final String content;
  final String? subscriptionUserInfo;
  final Map<String, String> sources;
  final Map<String, String> subscriptionInfos;
  final String? website;
  final Map<String, String> subscriptionWebsites;
}

class _RuntimePreferences {
  const _RuntimePreferences({
    required this.ipv6Enabled,
    required this.bypassLanEnabled,
    this.connection,
  });

  final bool ipv6Enabled;
  final bool bypassLanEnabled;
  final CoreConnectionSettings? connection;
}

final _redactAuthHeader = RegExp(
  r'''(authorization\s*[:=]\s*(?:bearer|basic)\s+)[^\s"',;]+''',
  caseSensitive: false,
);
final _redactUrlCreds =
    RegExp(r'(https?://|socks5h?://)([^/\s:@]+):([^/\s@]+)@');
final _redactQuerySecrets = RegExp(
  r'''([?&](?:token|password|passwd|pwd|secret|key|auth|access_token|api_key)=)[^&\s"'#]+''',
  caseSensitive: false,
);
final _redactJsonSecrets = RegExp(
  r'("(?:secret|password|passwd|uuid|token|authorization)"\s*:\s*")([^"]*)(")',
  caseSensitive: false,
);
final _redactYamlSecrets = RegExp(
  r'^(\s*(?:secret|password|passwd|uuid|token|private-key)\s*:\s*)(.+?)\s*$',
  caseSensitive: false,
  multiLine: true,
);
final _redactInlineSecrets = RegExp(
  r'''(\b(?:secret|password|passwd|uuid|token|private-key)\s*[:=]\s*)(?:'([^']+)'|"([^"]+)"|([^\s"',;]+))''',
  caseSensitive: false,
);

String redactSensitiveLogText(String text) {
  if (text.isEmpty) return text;
  var redacted = text.replaceAllMapped(
    _redactAuthHeader,
    (m) => '${m.group(1)}<redacted>',
  );
  redacted = redacted.replaceAllMapped(
    _redactUrlCreds,
    (m) => '${m.group(1)}${m.group(2)}:<redacted>@',
  );
  redacted = redacted.replaceAllMapped(
    _redactQuerySecrets,
    (m) => '${m.group(1)}<redacted>',
  );
  redacted = redacted.replaceAllMapped(
    _redactJsonSecrets,
    (m) => '${m.group(1)}<redacted>${m.group(3)}',
  );
  redacted = redacted.replaceAllMapped(_redactYamlSecrets, (m) {
    final value = m.group(2)!.trim().replaceAll(RegExp(r'''^['"]|['"]$'''), '');
    if (value.isEmpty) return m.group(0)!;
    return '${m.group(1)}<redacted>';
  });
  redacted = redacted.replaceAllMapped(
    _redactInlineSecrets,
    (m) => '${m.group(1)}<redacted>',
  );
  return redacted;
}

Future<String> readLogTail(
  File file, {
  int maxBytes = 128 * 1024,
  int maxLines = 600,
}) async {
  final raf = await file.open(mode: FileMode.read);
  try {
    final length = await raf.length();
    if (length <= 0) return '';
    final truncated = length > maxBytes;
    final toRead = truncated ? maxBytes : length;
    await raf.setPosition(length - toRead);
    final bytes = await raf.read(toRead);
    var start = 0;
    if (truncated) {
      while (start < bytes.length && (bytes[start] & 0xc0) == 0x80) {
        start++;
      }
    }
    var text = utf8.decode(
      start == 0 ? bytes : bytes.sublist(start),
      allowMalformed: true,
    );
    if (truncated) {
      final firstNewline = text.indexOf('\n');
      if (firstNewline >= 0 && firstNewline + 1 < text.length) {
        text = text.substring(firstNewline + 1);
      }
    }
    final lines = const LineSplitter().convert(text);
    if (lines.length <= maxLines) return text;
    return lines.sublist(lines.length - maxLines).join('\n');
  } finally {
    await raf.close();
  }
}
