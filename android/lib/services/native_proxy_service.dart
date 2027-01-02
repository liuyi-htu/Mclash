import '../shared/yaml_paths.dart';
import '../shared/subscription_host.dart' show normalizeSubscriptionHostComment;
import 'package:flutter/services.dart';
import '../core/core_connection_settings.dart';
import '../core/core_descriptor.dart';

import '../core/models.dart';

class NativeProxyService {
  NativeProxyService._();

  static final NativeProxyService instance = NativeProxyService._();
  static const MethodChannel _channel = MethodChannel('mclash/native');

  Future<CoreConnectionSettings> getCoreConnectionSettings() async =>
      CoreConnectionSettings.fromMap(await _channel
              .invokeMapMethod<Object?, Object?>('getCoreConnectionSettings') ??
          {});
  Future<CoreConnectionSettings> getRunningCoreConnectionSettings() async =>
      CoreConnectionSettings.fromMap(
          await _channel.invokeMapMethod<Object?, Object?>(
                  'getRunningCoreConnectionSettings') ??
              {},
          defaultPort: 0);
  Future<void> saveCoreConnectionSettings(CoreConnectionSettings settings) {
    settings.validate();
    return _channel.invokeMethod<void>(
        'saveCoreConnectionSettings', settings.toMap());
  }

  Future<void> rememberProxyMode(String mode) =>
      _channel.invokeMethod<void>('rememberProxyMode', {'mode': mode});

  Future<void> rememberProxySelection(String group, String node) =>
      _channel.invokeMethod<void>(
        'rememberProxySelection',
        {'group': group, 'node': node},
      );

  Future<NetworkSharingSettings> getNetworkSharing() async {
    final result =
        await _channel.invokeMapMethod<Object?, Object?>('getNetworkSharing');
    return NetworkSharingSettings.fromMap(result ?? const {});
  }

  Future<NetworkSharingSettings> setNetworkSharing({
    required bool enabled,
    required List<String> interfaces,
  }) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'setNetworkSharing',
      {'enabled': enabled, 'interfaces': interfaces},
    );
    return NetworkSharingSettings.fromMap(result ?? const {});
  }

  Future<String> getActiveCore() async =>
      await _channel.invokeMethod<String>('getActiveCore') ?? 'mclash';

  Future<List<String>> getInstalledCores() async {
    final list = await _channel.invokeListMethod<String>('getInstalledCores');
    return list ?? const ['mclash'];
  }

  Future<List<CoreDescriptor>> getCoreDescriptors() async {
    final list = await _channel.invokeListMethod<Object?>('getCoreDescriptors');
    if (list == null || list.isEmpty) {
      return [CoreDescriptor.bundledDefault()];
    }
    return list
        .whereType<Map<Object?, Object?>>()
        .map(CoreDescriptor.fromMap)
        .where((d) => d.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<CoreDescriptor>> saveCoreDescriptor(
    CoreDescriptor descriptor,
  ) async {
    final list = await _channel.invokeListMethod<Object?>(
      'saveCoreDescriptor',
      {'descriptor': descriptor.toMap()},
    );
    if (list == null || list.isEmpty) {
      return getCoreDescriptors();
    }
    return list
        .whereType<Map<Object?, Object?>>()
        .map(CoreDescriptor.fromMap)
        .where((d) => d.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<CoreCompatibilityReport> checkCoreCompatibility(String coreId) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'checkCoreCompatibility',
      {'coreId': coreId},
    );
    return CoreCompatibilityReport.fromMap(map);
  }

  Future<Map<String, dynamic>> probeCoreCapabilities(String coreId) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'probeCoreCapabilities',
      {'coreId': coreId},
    );
    return Map<String, dynamic>.from(map ?? const <String, dynamic>{});
  }

  Future<Map<String, dynamic>> selectCore(String coreId) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'selectCore',
      {'coreId': coreId},
    );
    return Map<String, dynamic>.from(result ?? const <String, dynamic>{});
  }

  Future<void> deleteCustomCore(String coreId) =>
      _channel.invokeMethod<void>('deleteCoreDescriptor', {'coreId': coreId});

  Future<Map<String, dynamic>> checkCoreUpdate({
    String coreId = 'mclash',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  }) async =>
      Map<String, dynamic>.from(
        await _channel.invokeMapMethod<String, dynamic>('checkCoreUpdate', {
              'coreId': coreId,
              if (downloadUrl != null) 'downloadUrl': downloadUrl,
              'useMirror': useMirror,
              if (mirrorUrl != null) 'mirrorUrl': mirrorUrl,
            }) ??
            {},
      );

  Future<Map<String, dynamic>> updateCore({
    String coreId = 'mclash',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
    String? expectedSha256,
    Map<String, Map<String, String>>? dependencyUpdates,
  }) async =>
      Map<String, dynamic>.from(
        await _channel.invokeMapMethod<String, dynamic>('updateCore', {
              'coreId': coreId,
              if (downloadUrl != null) 'downloadUrl': downloadUrl,
              'useMirror': useMirror,
              if (mirrorUrl != null) 'mirrorUrl': mirrorUrl,
              if (expectedSha256 != null && expectedSha256.isNotEmpty)
                'expectedSha256': expectedSha256,
              if (dependencyUpdates != null && dependencyUpdates.isNotEmpty)
                'dependencyUpdates': dependencyUpdates,
            }) ??
            {},
      );

  Future<Map<String, dynamic>> updateCoreDependency({
    required String coreId,
    required String fileName,
    required String downloadUrl,
    String? expectedSha256,
    bool useMirror = true,
    String? mirrorUrl,
  }) async =>
      Map<String, dynamic>.from(
        await _channel
                .invokeMapMethod<String, dynamic>('updateCoreDependency', {
              'coreId': coreId,
              'fileName': fileName,
              'downloadUrl': downloadUrl,
              if (expectedSha256 != null && expectedSha256.isNotEmpty)
                'expectedSha256': expectedSha256,
              'useMirror': useMirror,
              if (mirrorUrl != null) 'mirrorUrl': mirrorUrl,
            }) ??
            {},
      );

  Future<bool> getBootAutoStartEnabled() async {
    return await _channel.invokeMethod<bool>('getBootAutoStartEnabled') ??
        false;
  }

  Future<void> setBootAutoStartEnabled(bool enabled) {
    return _channel.invokeMethod<void>(
      'setBootAutoStartEnabled',
      <String, Object>{'enabled': enabled},
    );
  }

  Future<bool> getUsageNoticeAccepted() async {
    return await _channel.invokeMethod<bool>('getUsageNoticeAccepted') ?? false;
  }

  Future<void> acceptUsageNotice() {
    return _channel.invokeMethod<void>('acceptUsageNotice');
  }

  Future<bool> getDeveloperModeEnabled() async {
    return await _channel.invokeMethod<bool>('getDeveloperModeEnabled') ??
        false;
  }

  Future<void> enableDeveloperMode() {
    return _channel.invokeMethod<void>('enableDeveloperMode');
  }

  Future<void> disableDeveloperMode() {
    return _channel.invokeMethod<void>('disableDeveloperMode');
  }

  Future<Map<String, dynamic>> getDeviceRegistration() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getDeviceRegistration',
    );
    return Map<String, dynamic>.from(result ?? const <String, dynamic>{});
  }

  Future<String?> exportDeviceRegistration() {
    return _channel.invokeMethod<String>('exportDeviceRegistration');
  }

  Future<ConfigInfo> getConfigInfo() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getConfigInfo',
    );
    return ConfigInfo.fromMap(result ?? const <Object?, Object?>{});
  }

  Future<List<ConfigProfile>> getConfigs() async {
    final result =
        await _channel.invokeListMethod<Object?>('getConfigs') ?? const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<List<String>> getProxyGroupOrder() async {
    final result =
        await _channel.invokeListMethod<String>('getProxyGroupOrder') ??
            const [];
    return result;
  }

  Future<List<ConfigProfile>> importConfigs() async {
    final result =
        await _channel.invokeListMethod<Object?>('importConfigs') ?? const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<List<ConfigProfile>> addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  }) async {
    final result = await _channel.invokeListMethod<Object?>(
          'addSubscription',
          <String, Object>{
            'name': name,
            'url': url,
            if (subscriptionNames != null)
              'subscriptionNames': subscriptionNames,
            if (subscriptionResolveDomains != null)
              'subscriptionResolveDomains': subscriptionResolveDomains
          },
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<List<ConfigProfile>> editSubscriptionAirport(String id,
      {String? oldUrl,
      String? name,
      String? url,
      List<String>? order,
      bool? resolveDomains}) async {
    final result = await _channel.invokeListMethod<Object?>(
          'editSubscriptionAirport',
          <String, Object>{
            'id': id,
            if (oldUrl != null) 'oldUrl': oldUrl,
            if (name != null) 'name': name,
            if (url != null) 'url': url,
            if (order != null) 'order': order,
            if (resolveDomains != null) 'resolveDomains': resolveDomains,
          },
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<List<ConfigProfile>> refreshSubscription(String id,
      {String? url}) async {
    final result = await _channel.invokeListMethod<Object?>(
          'refreshSubscription',
          <String, Object>{'id': id, if (url != null) 'url': url},
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<String> getRuntimeConfigContent() async =>
      await _channel.invokeMethod<String>('getRuntimeConfigContent') ?? '';

  Future<String> getDefaultConfigContent() async =>
      await _channel.invokeMethod<String>('getDefaultConfigContent') ?? '';

  Future<String> getConfigContent(String id) async {
    return await _channel.invokeMethod<String>(
          'getConfigContent',
          <String, Object>{'id': id},
        ) ??
        '';
  }

  Future<List<ConfigProfile>> createConfigContent(String content) =>
      _saveConfigContent(content);

  Future<List<ConfigProfile>> saveConfigContent({
    required String id,
    required String content,
  }) =>
      _saveConfigContent(content, id: id);

  Future<List<ConfigProfile>> _saveConfigContent(String content,
      {String? id}) async {
    final result = await _channel.invokeListMethod<Object?>(
          'saveConfigContent',
          <String, Object>{
            if (id != null) 'id': id,
            'content':
                normalizeYamlPaths(normalizeSubscriptionHostComment(content)),
          },
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<ConfigInfo> selectConfig(String id) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'selectConfig',
      <String, Object>{'id': id},
    );
    return ConfigInfo.fromMap(result ?? const <Object?, Object?>{});
  }

  Future<List<ConfigProfile>> renameConfig({
    required String id,
    required String name,
  }) async {
    final result = await _channel.invokeListMethod<Object?>(
          'renameConfig',
          <String, Object>{'id': id, 'name': name},
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<List<ConfigProfile>> deleteConfig(String id) async {
    final result = await _channel.invokeListMethod<Object?>(
          'deleteConfig',
          <String, Object>{'id': id},
        ) ??
        const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(ConfigProfile.fromMap)
        .toList(growable: false);
  }

  Future<AndroidProxySettings> getAndroidProxySettings() async {
    final result = await _channel
        .invokeMapMethod<Object?, Object?>('getAndroidProxySettings');
    return AndroidProxySettings.fromMap(result ?? const {});
  }

  Future<AndroidProxySettings> saveAndroidProxySettings({
    AndroidProxyTransport? transport,
    bool? bypassLan,
    bool? ipv6,
  }) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'saveAndroidProxySettings',
      <String, Object>{
        if (transport != null) 'transport': transport.name,
        if (bypassLan != null) 'bypassLan': bypassLan,
        if (ipv6 != null) 'ipv6': ipv6,
      },
    );
    return AndroidProxySettings.fromMap(result ?? const {});
  }

  Future<VpnTunnelSettings> getVpnTunnelSettings() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getVpnTunnelSettings',
    );
    return VpnTunnelSettings.fromMap(result ?? const <Object?, Object?>{});
  }

  Future<VpnTunnelSettings> saveVpnTunnelSettings({
    int? mtu,
    int? tcpBufferSize,
    bool? ipv6Enabled,
    bool? bypassLan,
  }) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'saveVpnTunnelSettings',
      <String, Object>{
        if (mtu != null) 'mtu': mtu,
        if (tcpBufferSize != null) 'tcpBufferSize': tcpBufferSize,
        if (ipv6Enabled != null) 'ipv6Enabled': ipv6Enabled,
        if (bypassLan != null) 'bypassLan': bypassLan,
      },
    );
    return VpnTunnelSettings.fromMap(result ?? const <Object?, Object?>{});
  }

  Future<Uint8List?> getAppIcon(String packageName) async {
    try {
      return await _channel
          .invokeMethod<Uint8List>('getAppIcon', {'packageName': packageName});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<List<InstalledApp>> getInstalledApps() async {
    final result =
        await _channel.invokeListMethod<Object?>('getInstalledApps') ??
            const [];
    return result
        .whereType<Map<Object?, Object?>>()
        .map(InstalledApp.fromMap)
        .toList(growable: false);
  }

  Future<AppProxyMode> getMode() async {
    final value = await _channel.invokeMethod<String>('getMode');
    return value == 'excludeSelected'
        ? AppProxyMode.excludeSelected
        : AppProxyMode.onlySelected;
  }

  Future<Set<String>> getSelectedPackages() async {
    final result = await _channel.invokeListMethod<String>(
      'getSelectedPackages',
    );
    return (result ?? const <String>[]).toSet();
  }

  Future<void> saveAppFilter({
    required AppProxyMode mode,
    required Set<String> packageNames,
  }) {
    return _channel.invokeMethod<void>('saveAppFilter', <String, Object>{
      'mode': mode.name,
      'packageNames': packageNames.toList(growable: false),
    });
  }

  Future<bool> prepareVpn() async {
    return await _channel.invokeMethod<bool>('prepareVpn') ?? false;
  }

  Future<void> start() => _channel.invokeMethod<void>('start');

  Future<void> stop() => _channel.invokeMethod<void>('stop');

  Future<void> restart() => _channel.invokeMethod<void>('restart');

  Future<ProxyStatus> getOutboundStatus() async {
    final status = await _channel
        .invokeMethod<String>('getProxyStatus', {'outbound': true});
    return ProxyStatus.values.byName(status ?? '');
  }

  Future<ProxyStatus> getProxyStatus() async {
    final status = await _channel.invokeMethod<String>('getProxyStatus');
    return switch (status) {
      'starting' => ProxyStatus.starting,
      'running' => ProxyStatus.running,
      'stopping' => ProxyStatus.stopping,
      'stopped' => ProxyStatus.stopped,
      _ => await isRunning() ? ProxyStatus.running : ProxyStatus.stopped,
    };
  }

  Future<bool> isRunning() async {
    return await _channel.invokeMethod<bool>('isRunning') ?? false;
  }

  Future<Map<String, int>> getTrafficStats() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getTrafficStats',
    );
    return <String, int>{
      'rxBytes': (result?['rxBytes'] as num?)?.toInt() ?? 0,
      'txBytes': (result?['txBytes'] as num?)?.toInt() ?? 0,
      if (result?['rxBytesPerSecond'] is num)
        'rxBytesPerSecond': (result!['rxBytesPerSecond'] as num).toInt(),
      if (result?['txBytesPerSecond'] is num)
        'txBytesPerSecond': (result!['txBytesPerSecond'] as num).toInt(),
    };
  }

  Future<({int? memoryBytes, double? cpuPercent})>
      getCoreResourceStats() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getCoreResourceStats',
    );
    return (
      memoryBytes: (result?['memoryBytes'] as num?)?.toInt(),
      cpuPercent: (result?['cpuPercent'] as num?)?.toDouble(),
    );
  }

  Future<String> getStartupLog() async {
    return await _channel.invokeMethod<String>('getStartupLog') ?? '没有调试日志';
  }

  Future<String> getDebugLog(String name) async {
    return await _channel.invokeMethod<String>('getDebugLog', <String, Object>{
          'name': name,
        }) ??
        '没有调试日志';
  }

  Future<bool> getDebugLoggingEnabled() async {
    return await _channel.invokeMethod<bool>('getDebugLoggingEnabled') ?? false;
  }

  Future<String> getCoreLogLevel() async {
    return await _channel.invokeMethod<String>('getCoreLogLevel') ?? 'error';
  }

  Future<String> setCoreLogLevel(String level) async {
    return await _channel.invokeMethod<String>(
          'setCoreLogLevel',
          <String, Object>{'level': level},
        ) ??
        level;
  }

  Future<bool> getHideFromRecents() async =>
      await _channel.invokeMethod<bool>('getHideFromRecents') ?? false;

  Future<void> setHideFromRecents(bool enabled) => _channel.invokeMethod<void>(
      'setHideFromRecents', <String, Object>{'enabled': enabled});

  Future<String> getDelayResults() async {
    return await _channel.invokeMethod<String>('getDelayResults') ?? '{}';
  }

  Future<void> setDelayResults(String json) {
    return _channel.invokeMethod<void>('setDelayResults', <String, Object>{
      'json': json,
    });
  }

  Future<void> setDebugLoggingEnabled(bool enabled) {
    return _channel.invokeMethod<void>(
      'setDebugLoggingEnabled',
      <String, Object>{'enabled': enabled},
    );
  }

  Future<void> clearDebugLogs() =>
      _channel.invokeMethod<void>('clearDebugLogs');
}
