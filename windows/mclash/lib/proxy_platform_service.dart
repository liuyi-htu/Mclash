import 'core_connection_settings.dart';
import 'models.dart';

abstract interface class ProxyPlatformService {
  Future<CoreConnectionSettings> getCoreConnectionSettings();
  Future<CoreConnectionSettings> getRunningCoreConnectionSettings();
  Future<void> saveCoreConnectionSettings(CoreConnectionSettings settings);
  Future<bool> isRunning();
  Future<ProxyStatus> getProxyStatus();
  Future<({int? memoryBytes, double? cpuPercent})> getCoreResourceStats();
  Future<String> getDelayResults();
  Future<void> setDelayResults(String json);
  Future<List<String>> getProxyGroupOrder();
  Future<void> start();
  Future<void> stop();
  Future<void> restart();
  Future<void> syncSystemProxy();
  Future<NetworkMode> getNetworkMode();
  Future<void> setNetworkMode(NetworkMode mode);
  Future<CoreType> getCoreType();
  Future<void> setCoreType(CoreType core);
  Future<ConfigInfo> getConfigInfo();
  Future<List<ConfigProfile>> getConfigs();
  Future<List<ConfigProfile>> importConfigs();
  Future<ConfigInfo> selectConfig(String id);
  Future<String> getRuntimeConfigContent();
  Future<String> getConfigContent(String id);
  Future<String> getDefaultConfigContent();
  Future<List<ConfigProfile>> createConfigContent(String content);
  Future<List<ConfigProfile>> saveConfigContent({
    required String id,
    required String content,
  });
  Future<List<ConfigProfile>> renameConfig({
    required String id,
    required String name,
  });
  Future<List<ConfigProfile>> deleteConfig(String id);
  Future<List<DebugLogFile>> getDebugLogs();
  Future<String> getDebugLogContent(String id);
  Future<bool> getUsageNoticeAccepted();
  Future<void> acceptUsageNotice();
  Future<List<ConfigProfile>> addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  });
  Future<List<ConfigProfile>> editSubscriptionAirport(String id,
      {String? oldUrl,
      String? name,
      String? url,
      List<String>? order,
      bool? resolveDomains});
  Future<List<ConfigProfile>> refreshSubscription(String id, {String? url});
  Future<bool> getDebugLoggingEnabled();
  Future<void> setDebugLoggingEnabled(bool enabled);
  Future<void> clearDebugLogs();
  Future<bool> getServiceAutoStartEnabled();
  Future<void> setServiceAutoStartEnabled(bool enabled);
  Future<bool> getIpv6Enabled();
  Future<void> setIpv6Enabled(bool enabled);
  Future<bool> getBypassLanEnabled();
  Future<void> setBypassLanEnabled(bool enabled);
  Future<String> getActiveCore();
  Future<List<String>> getInstalledCores();
  Future<void> selectCore(String coreId);
  Future<void> deleteCustomCore(String coreId);
  Future<CoreUpdateInfo> checkCoreUpdate(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  });
  Future<void> updateCore(
    CoreType core, {
    String coreId = 'mihomo',
    String? downloadUrl,
    bool useMirror = true,
    String? mirrorUrl,
  });
}
