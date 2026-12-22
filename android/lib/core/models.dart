enum ProxyStatus { stopped, starting, running, stopping }

enum AppProxyMode { onlySelected, excludeSelected }

class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.label,
    required this.isSystemApp,
  });

  factory InstalledApp.fromMap(Map<Object?, Object?> map) {
    return InstalledApp(
      packageName: map['packageName']! as String,
      label: map['label']! as String,
      isSystemApp: map['isSystemApp'] as bool? ?? false,
    );
  }

  final String packageName;
  final String label;
  final bool isSystemApp;
}

class ConfigInfo {
  const ConfigInfo({required this.exists, this.fileName, this.runtimeMode});

  factory ConfigInfo.fromMap(Map<Object?, Object?> map) {
    return ConfigInfo(
      exists: map['exists'] as bool? ?? false,
      fileName: map['fileName'] as String?,
      runtimeMode: map['runtimeMode'] as String?,
    );
  }

  final bool exists;
  final String? fileName;
  final String? runtimeMode;
}

class ConfigProfile {
  const ConfigProfile({
    required this.id,
    required this.name,
    required this.type,
    required this.active,
    required this.exists,
    required this.updatedAt,
    this.url,
    this.subscriptionUserInfo,
    this.subscriptionNames = const {},
    this.subscriptionResolveDomains = const {},
    this.subscriptionInfos = const {},
    this.subscriptionWebsites = const {},
  });

  factory ConfigProfile.fromMap(Map<Object?, Object?> map) {
    return ConfigProfile(
      id: map['id']! as String,
      name: map['name']! as String,
      type: map['type']! as String,
      url: map['url'] as String?,
      subscriptionUserInfo: map['subscriptionUserInfo'] as String?,
      subscriptionResolveDomains: Map<String, bool>.from(
          map['subscriptionResolveDomains'] as Map? ?? const {}),
      subscriptionNames: Map<String, String>.from(
          map['subscriptionNames'] as Map? ?? const {}),
      subscriptionInfos: Map<String, String>.from(
          map['subscriptionInfos'] as Map? ?? const {}),
      subscriptionWebsites: Map<String, String>.from(
          map['subscriptionWebsites'] as Map? ?? const {}),
      active: map['active'] as bool? ?? false,
      exists: map['exists'] as bool? ?? false,
      updatedAt: map['updatedAt'] as int? ?? 0,
    );
  }

  final String id;
  final String name;
  final String type;
  final String? url;
  final String? subscriptionUserInfo;
  final Map<String, String> subscriptionNames;
  final Map<String, bool> subscriptionResolveDomains;
  final Map<String, String> subscriptionInfos;
  final Map<String, String> subscriptionWebsites;
  final bool active;
  final bool exists;
  final int updatedAt;

  bool get isSubscription => type == 'subscription';

  String? subscriptionInfoFor(String link) =>
      subscriptionInfos[link] ??
      (!(url ?? '').contains('\n') ? subscriptionUserInfo : null);

  Uri? subscriptionWebsiteFor(String link) {
    final address = subscriptionWebsites[link]?.trim();
    final uri = address == null ? null : Uri.tryParse(address);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri == Uri.tryParse(link)) {
      return null;
    }
    return uri;
  }

  String subscriptionNameFor(String link, int index) {
    final stored = subscriptionNames[link]?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    return !(url ?? '').contains('\n') ? name : '机场 ${index + 1}';
  }
}

class SubscriptionUrlTestResult {
  const SubscriptionUrlTestResult({
    required this.success,
    required this.message,
    this.responseTimeMs,
    this.statusCode,
    this.contentLength,
    this.contentType,
  });

  factory SubscriptionUrlTestResult.fromMap(Map<Object?, Object?> map) {
    return SubscriptionUrlTestResult(
      success: map['success'] as bool? ?? false,
      responseTimeMs: map['responseTimeMs'] as int?,
      statusCode: map['statusCode'] as int?,
      contentLength: map['contentLength'] as int?,
      contentType: map['contentType'] as String?,
      message: map['message'] as String? ?? '检测失败',
    );
  }

  final bool success;
  final int? responseTimeMs;
  final int? statusCode;
  final int? contentLength;
  final String? contentType;
  final String message;
}

enum AndroidProxyTransport {
  vpn('VPN'),
  mixed('TUN mixed'),
  system('TUN system'),
  gvisor('TUN gvisor'),
  mips('TUN mips'),
  tproxy('TProxy');

  const AndroidProxyTransport(this.label);
  final String label;
  bool get requiresRoot => this != vpn;
  String get serviceLabel => switch (this) {
        vpn => 'VPN',
        tproxy => 'TProxy',
        _ => 'TUN',
      };

  static AndroidProxyTransport fromName(Object? name) => values.firstWhere(
        (transport) => transport.name == name,
        orElse: () => vpn,
      );
}

class AndroidProxySettings {
  const AndroidProxySettings(
      {this.transport = AndroidProxyTransport.vpn,
      this.bypassLan = true,
      this.ipv6 = false});

  factory AndroidProxySettings.fromMap(Map<Object?, Object?> map) =>
      AndroidProxySettings(
        transport: AndroidProxyTransport.fromName(map['transport']),
        bypassLan: map['bypassLan'] as bool? ?? true,
        ipv6: map['ipv6'] as bool? ?? false,
      );

  final AndroidProxyTransport transport;
  final bool bypassLan;
  final bool ipv6;
}

class NetworkSharingSettings {
  const NetworkSharingSettings({
    this.enabled = false,
    this.interfaces = const [],
    this.availableInterfaces = const [],
  });

  factory NetworkSharingSettings.fromMap(Map<Object?, Object?> map) =>
      NetworkSharingSettings(
        enabled: map['enabled'] as bool? ?? false,
        interfaces: (map['interfaces'] as List?)?.cast<String>() ?? const [],
        availableInterfaces:
            (map['availableInterfaces'] as List?)?.cast<String>() ?? const [],
      );

  final bool enabled;
  final List<String> interfaces;
  final List<String> availableInterfaces;
}

class VpnTunnelSettings {
  const VpnTunnelSettings({
    required this.mtu,
    required this.tcpBufferSize,
    required this.ipv4DnsServers,
    required this.ipv6Enabled,
    required this.bypassLan,
  });

  factory VpnTunnelSettings.fromMap(Map<Object?, Object?> map) {
    return VpnTunnelSettings(
      mtu: map['mtu'] as int? ?? 1500,
      tcpBufferSize: map['tcpBufferSize'] as int? ?? 262144,
      ipv4DnsServers: (map['ipv4DnsServers'] as List<Object?>?)
              ?.whereType<String>()
              .toList() ??
          const ['114.114.114.114'],
      ipv6Enabled: map['ipv6Enabled'] as bool? ?? false,
      bypassLan: map['bypassLan'] as bool? ?? true,
    );
  }

  final int mtu;
  final int tcpBufferSize;
  final List<String> ipv4DnsServers;
  final bool ipv6Enabled;
  final bool bypassLan;
}
