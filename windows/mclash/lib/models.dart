enum ProxyStatus {
  stopped,
  starting,
  running,
  stopping,
  checking,
  recovering,
  failed
}

enum NetworkMode { proxy, tun }

enum CoreType { mihomo }

class DebugLogFile {
  const DebugLogFile({
    required this.id,
    required this.displayName,
    required this.description,
  });

  final String id;
  final String displayName;
  final String description;
}

class CoreUpdateInfo {
  const CoreUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.updateAvailable,
  });

  factory CoreUpdateInfo.fromMap(Map<String, dynamic> map) => CoreUpdateInfo(
        currentVersion: map['currentVersion']?.toString() ?? 'unknown',
        latestVersion: map['latestVersion']?.toString() ?? 'unknown',
        updateAvailable: map['updateAvailable'] == true,
      );

  final String currentVersion;
  final String latestVersion;
  final bool updateAvailable;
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
