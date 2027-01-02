import 'core_connection_settings.dart';
import 'models.dart';
import 'proxy_platform_service.dart';
import 'windows_proxy_platform_service.dart';

class NativeProxyService implements ProxyPlatformService {
  NativeProxyService._() : _delegate = WindowsProxyPlatformService();

  static final NativeProxyService instance = NativeProxyService._();
  final WindowsProxyPlatformService _delegate;

  @override
  Future<String> getDelayResults() => _delegate.getDelayResults();
  @override
  Future<void> setDelayResults(String json) => _delegate.setDelayResults(json);
  @override
  Future<List<String>> getProxyGroupOrder() => _delegate.getProxyGroupOrder();

  @override
  Future<CoreConnectionSettings> getCoreConnectionSettings() =>
      _delegate.getCoreConnectionSettings();
  @override
  Future<CoreConnectionSettings> getRunningCoreConnectionSettings() =>
      _delegate.getRunningCoreConnectionSettings();

  @override
  Future<({int? memoryBytes, double? cpuPercent})> getCoreResourceStats() =>
      _delegate.getCoreResourceStats();
  @override
  Future<void> saveCoreConnectionSettings(CoreConnectionSettings settings) =>
      _delegate.saveCoreConnectionSettings(settings);
  @override
  Future<bool> isRunning() => _delegate.isRunning();
  @override
  Future<ProxyStatus> getProxyStatus() => _delegate.getProxyStatus();
  @override
  Future<void> start() => _delegate.start();
  @override
  Future<void> stop() => _delegate.stop();
  @override
  Future<void> restart() => _delegate.restart();
  @override
  Future<void> syncSystemProxy() => _delegate.syncSystemProxy();
  @override
  Future<NetworkMode> getNetworkMode() => _delegate.getNetworkMode();
  @override
  Future<void> setNetworkMode(NetworkMode mode) =>
      _delegate.setNetworkMode(mode);
  @override
  Future<CoreType> getCoreType() => _delegate.getCoreType();
  @override
  Future<void> setCoreType(CoreType core) => _delegate.setCoreType(core);
  @override
  Future<ConfigInfo> getConfigInfo() => _delegate.getConfigInfo();
  @override
  Future<List<ConfigProfile>> getConfigs() => _delegate.getConfigs();
  @override
  Future<List<ConfigProfile>> importConfigs() => _delegate.importConfigs();
  @override
  Future<ConfigInfo> selectConfig(String id) => _delegate.selectConfig(id);
  @override
  Future<String> getRuntimeConfigContent() =>
      _delegate.getRuntimeConfigContent();
  @override
  Future<String> getConfigContent(String id) => _delegate.getConfigContent(id);
  @override
  Future<String> getDefaultConfigContent() =>
      _delegate.getDefaultConfigContent();
  @override
  Future<List<ConfigProfile>> createConfigContent(String content) =>
      _delegate.createConfigContent(content);
  @override
  Future<List<ConfigProfile>> saveConfigContent({
    required String id,
    required String content,
  }) =>
      _delegate.saveConfigContent(id: id, content: content);
  @override
  Future<List<ConfigProfile>> renameConfig({
    required String id,
    required String name,
  }) =>
      _delegate.renameConfig(id: id, name: name);
  @override
  Future<List<ConfigProfile>> deleteConfig(String id) =>
      _delegate.deleteConfig(id);
  @override
  Future<List<DebugLogFile>> getDebugLogs() => _delegate.getDebugLogs();
  @override
  Future<String> getDebugLogContent(String id) =>
      _delegate.getDebugLogContent(id);
  @override
  Future<bool> getUsageNoticeAccepted() => _delegate.getUsageNoticeAccepted();
  @override
  Future<void> acceptUsageNotice() => _delegate.acceptUsageNotice();
  @override
  Future<List<ConfigProfile>> addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  }) =>
      _delegate.addSubscription(
          name: name,
          url: url,
          subscriptionNames: subscriptionNames,
          subscriptionResolveDomains: subscriptionResolveDomains);
  @override
  Future<List<ConfigProfile>> editSubscriptionAirport(String id,
          {String? oldUrl,
          String? name,
          String? url,
          List<String>? order,
          bool? resolveDomains}) =>
      _delegate.editSubscriptionAirport(id,
          oldUrl: oldUrl,
          name: name,
          url: url,
          order: order,
          resolveDomains: resolveDomains);
  @override
  Future<List<ConfigProfile>> refreshSubscription(String id, {String? url}) =>
      _delegate.refreshSubscription(id, url: url);
  @override
  Future<bool> getDebugLoggingEnabled() => _delegate.getDebugLoggingEnabled();
  @override
  Future<void> setDebugLoggingEnabled(bool enabled) =>
      _delegate.setDebugLoggingEnabled(enabled);
  @override
  Future<void> clearDebugLogs() => _delegate.clearDebugLogs();
  @override
  Future<bool> getServiceAutoStartEnabled() =>
      _delegate.getServiceAutoStartEnabled();
  @override
  Future<void> setServiceAutoStartEnabled(bool enabled) =>
      _delegate.setServiceAutoStartEnabled(enabled);
  @override
  Future<bool> getIpv6Enabled() => _delegate.getIpv6Enabled();
  @override
  Future<void> setIpv6Enabled(bool enabled) =>
      _delegate.setIpv6Enabled(enabled);
  @override
  Future<bool> getBypassLanEnabled() => _delegate.getBypassLanEnabled();
  @override
  Future<void> setBypassLanEnabled(bool enabled) =>
      _delegate.setBypassLanEnabled(enabled);
  @override
  Future<String> getActiveCore() => _delegate.getActiveCore();
  @override
  Future<List<String>> getInstalledCores() => _delegate.getInstalledCores();
  @override
  Future<void> selectCore(String coreId) => _delegate.selectCore(coreId);
  @override
  Future<void> deleteCustomCore(String coreId) =>
      _delegate.deleteCustomCore(coreId);
  @override
  Future<CoreUpdateInfo> checkCoreUpdate(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  }) =>
      _delegate.checkCoreUpdate(
        core,
        coreId: coreId,
        downloadUrl: downloadUrl,
        useMirror: useMirror,
        mirrorUrl: mirrorUrl,
      );
  @override
  Future<void> updateCore(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  }) =>
      _delegate.updateCore(
        core,
        coreId: coreId,
        downloadUrl: downloadUrl,
        useMirror: useMirror,
        mirrorUrl: mirrorUrl,
      );
}
