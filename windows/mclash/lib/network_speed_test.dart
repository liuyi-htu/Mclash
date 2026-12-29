part of 'network_test_page.dart';

enum _SpeedProvider { caiyun, cloudflare, apple, custom }

extension _SpeedProviderLabel on _SpeedProvider {
  String get label => switch (this) {
        _SpeedProvider.cloudflare => 'Cloudflare',
        _SpeedProvider.apple => 'Apple',
        _SpeedProvider.caiyun => '和彩云',
        _SpeedProvider.custom => '自定义链接',
      };

  String get defaultNode => switch (this) {
        _SpeedProvider.cloudflare => 'speed.cloudflare.com',
        _SpeedProvider.apple => 'mensura.cdn-apple.com',
        _SpeedProvider.caiyun => 'img.mcloud.139.com',
        _SpeedProvider.custom => '',
      };
}

@visibleForTesting
class AppleSpeedConfig {
  const AppleSpeedConfig({
    this.testEndpoint,
    required this.downloadUrl,
    this.uploadUrl,
  });

  static const configUrl = 'https://mensura.cdn-apple.com/api/v1/gm/config';
  static const fallbackDownloadUrl =
      'https://mensura.cdn-apple.com/api/v1/gm/large';

  final String? testEndpoint;
  final String downloadUrl;
  final String? uploadUrl;

  static String? _validHttpUrl(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return null;
    }
    return trimmed;
  }

  static AppleSpeedConfig parse(String jsonText) {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('Apple 测速配置格式无效');
    }
    final rawEndpoint = decoded['test_endpoint'];
    final testEndpoint = rawEndpoint is String && rawEndpoint.trim().isNotEmpty
        ? rawEndpoint.trim()
        : null;
    final urls = decoded['urls'];
    final urlMap = urls is Map ? urls : const <Object?, Object?>{};

    final downloadUrl = _validHttpUrl(urlMap['large_https_download_url']) ??
        _validHttpUrl(urlMap['large_download_url']) ??
        fallbackDownloadUrl;
    final uploadUrl = _validHttpUrl(urlMap['https_upload_url']) ??
        _validHttpUrl(urlMap['upload_url']);

    return AppleSpeedConfig(
      testEndpoint: testEndpoint,
      downloadUrl: downloadUrl,
      uploadUrl: uploadUrl,
    );
  }
}

@visibleForTesting
class AdaptiveConcurrencyController {
  AdaptiveConcurrencyController({
    required this.minConcurrency,
    required this.maxConcurrency,
    int? initialConcurrency,
    this.stepUp = 2,
    this.stepDown = 1,
    this.minGainRatio = 0.05,
    this.dropRatio = 0.15,
  }) : current = (initialConcurrency ?? minConcurrency)
            .clamp(minConcurrency, maxConcurrency);

  final int minConcurrency;
  final int maxConcurrency;
  final int stepUp;
  final int stepDown;
  final double minGainRatio;
  final double dropRatio;

  int current;
  double _bestMbps = 0;
  bool _probedOnce = false;
  bool _saturated = false;

  bool get isSaturated => _saturated;

  int update(double intervalMbps) {
    if (intervalMbps <= 0 || intervalMbps.isNaN || intervalMbps.isInfinite) {
      return current;
    }
    if (!_probedOnce) {
      _probedOnce = true;
      _bestMbps = intervalMbps;
      if (current < maxConcurrency) {
        current = math.min(maxConcurrency, current + stepUp);
      } else {
        _saturated = true;
      }
      return current;
    }

    if (intervalMbps > _bestMbps * (1 + minGainRatio)) {
      _bestMbps = intervalMbps;
      _saturated = false;
      if (current < maxConcurrency) {
        current = math.min(maxConcurrency, current + stepUp);
      } else {
        _saturated = true;
      }
      return current;
    }

    if (intervalMbps < _bestMbps * (1 - dropRatio) &&
        current > minConcurrency) {
      current = math.max(minConcurrency, current - stepDown);
      _saturated = true;
      return current;
    }

    _saturated = true;
    return current;
  }
}

@visibleForTesting
int selectCloudflareDownloadBytes(double observedMbps) {
  if (observedMbps >= 300) return 100 * 1024 * 1024;
  if (observedMbps >= 100) return 64 * 1024 * 1024;
  if (observedMbps >= 20) return 32 * 1024 * 1024;
  return 16 * 1024 * 1024;
}

@visibleForTesting
int selectUploadBlockBytes(double observedMbps) {
  if (observedMbps >= 50) return 8 * 1024 * 1024;
  return 4 * 1024 * 1024;
}

@visibleForTesting
int parseConfirmedUploadBytes({
  required int fallbackBytes,
  String? cfUploadBytesHeader,
  String? responseBody,
}) {
  if (cfUploadBytesHeader != null && cfUploadBytesHeader.isNotEmpty) {
    final parsed = int.tryParse(cfUploadBytesHeader.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  if (responseBody != null && responseBody.isNotEmpty) {
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is Map) {
        final raw = decoded['Bytes'] ?? decoded['bytes'];
        if (raw is num && raw > 0) return raw.toInt();
      }
    } catch (_) {}
  }
  return fallbackBytes;
}

@visibleForTesting
Uint8List generateRandomUploadBuffer(int byteLength, {int? seed}) {
  final buffer = Uint8List(byteLength);
  final view = ByteData.sublistView(buffer);
  final rng = math.Random(
    seed ?? (DateTime.now().microsecondsSinceEpoch ^ byteLength),
  );
  final fullWords = byteLength ~/ 4;
  var offset = 0;
  for (var i = 0; i < fullWords; i++) {
    view.setUint32(offset, rng.nextInt(0x100000000), Endian.little);
    offset += 4;
  }
  while (offset < byteLength) {
    buffer[offset++] = rng.nextInt(256);
  }
  return buffer;
}

@visibleForTesting
class SpeedTestPhase {
  SpeedTestPhase(
      HttpClient client, Duration duration, VoidCallback stopMeasurement)
      : this.onClose(
            () => client.close(force: true), duration, stopMeasurement);

  SpeedTestPhase.onClose(
      this._closeClient, Duration duration, VoidCallback stopMeasurement) {
    _deadline = Timer(duration, () {
      stopMeasurement();
      close();
    });
  }

  final VoidCallback _closeClient;
  late final Timer _deadline;

  void close() {
    _deadline.cancel();
    _closeClient();
  }
}

class _SpeedRecord {
  const _SpeedRecord({
    required this.timestampMs,
    required this.provider,
    required this.node,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.rxBytes,
    required this.txBytes,
    this.ip,
    this.location,
    this.exit,
  });

  final int timestampMs;
  final String provider;
  final String node;
  final double downloadMbps;
  final double uploadMbps;
  final int rxBytes;
  final int txBytes;
  final String? ip;
  final String? location;
  final _IpInfo? exit;

  Map<String, Object?> toJson() => {
        't': timestampMs,
        'p': provider,
        'n': node,
        'd': downloadMbps,
        'u': uploadMbps,
        'rx': rxBytes,
        'tx': txBytes,
        'ip': exit?.ip ?? ip,
        'loc': exit?.locationLabel ?? location,
        if (exit case final info?)
          'exit': {
            'ip': info.ip,
            'country': info.country,
            'code': info.countryCode,
            'region': info.region,
            'city': info.city,
          },
      };

  static _SpeedRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    final p = raw['p'];
    final n = raw['n'];
    final d = raw['d'];
    final u = raw['u'];
    if (t is! num || p is! String || n is! String || d is! num || u is! num) {
      return null;
    }
    return _SpeedRecord(
      timestampMs: t.toInt(),
      provider: p,
      node: n,
      downloadMbps: d.toDouble(),
      uploadMbps: u.toDouble(),
      rxBytes: raw['rx'] is num ? (raw['rx'] as num).toInt() : 0,
      txBytes: raw['tx'] is num ? (raw['tx'] as num).toInt() : 0,
      ip: raw['ip'] is String ? raw['ip'] as String : null,
      location: raw['loc'] is String ? raw['loc'] as String : null,
      exit: _readExit(raw['exit']),
    );
  }

  static _IpInfo? _readExit(Object? raw) {
    if (raw is! Map) return null;
    String? field(String key) {
      final value = raw[key];
      return value is String ? value : null;
    }

    final ip = field('ip');
    if (ip == null || InternetAddress.tryParse(ip) == null) return null;
    return _IpInfo(
      ip: ip,
      country: field('country'),
      countryCode: field('code'),
      region: field('region'),
      city: field('city'),
      source: 'speed test',
    );
  }
}

OutboundClient _createTestClient(OutboundRoute proxy, {int? speedThreads}) {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  if (speedThreads != null) {
    client.maxConnectionsPerHost = speedThreads;
    client.idleTimeout = const Duration(seconds: 30);
    client.autoUncompress = false;
  }
  return proxy.bind(client);
}

Uri? _parseSpeedDownloadUri(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

Future<_IpInfo> _lookupExitInfo(
  Future<String> Function(String, {required int timeout}) getText,
) async {
  _IpInfo? base;
  try {
    final text = await getText('https://ipwho.is/', timeout: 6);
    final map = jsonDecode(text);
    if (map is Map && map['success'] != false && map['ip'] is String) {
      final conn = map['connection'] is Map ? map['connection'] as Map : null;
      final tz = map['timezone'] is Map ? map['timezone'] as Map : null;
      base = _IpInfo(
        ip: map['ip'] as String,
        country: map['country'] as String?,
        countryCode: map['country_code'] as String?,
        region: map['region'] as String?,
        city: map['city'] as String?,
        isp: conn?['isp'] as String?,
        org: conn?['org'] as String?,
        asn: conn?['asn'] != null ? 'AS${conn!['asn']}' : null,
        timezone: tz?['id'] as String?,
        type: map['type'] as String?,
        source: 'ipwho.is',
      );
    }
  } catch (_) {}

  if (base == null) {
    try {
      final text = await getText('https://ipinfo.io/json', timeout: 6);
      final map = jsonDecode(text);
      if (map is Map && map['ip'] is String) {
        final org = map['org'] as String?;
        String? asn;
        if (org != null && org.startsWith('AS')) {
          asn = org.split(' ').first;
        }
        base = _IpInfo(
          ip: map['ip'] as String,
          country: map['country'] as String?,
          countryCode: map['country'] as String?,
          region: map['region'] as String?,
          city: map['city'] as String?,
          org: org,
          asn: asn,
          timezone: map['timezone'] as String?,
          source: 'ipinfo.io',
        );
      }
    } catch (_) {}
  }

  if (base == null) {
    final trace =
        await getText('https://www.cloudflare.com/cdn-cgi/trace', timeout: 6);
    final entries = <String, String>{};
    for (final line in trace.split('\n')) {
      final index = line.indexOf('=');
      if (index > 0) {
        entries[line.substring(0, index)] = line.substring(index + 1).trim();
      }
    }
    final ip = entries['ip'];
    if (ip == null || ip.isEmpty) throw const FormatException('无有效 IP 响应');
    base = _IpInfo(
      ip: ip,
      country: entries['loc'],
      countryCode: entries['loc'],
      source: 'cloudflare trace',
    );
  }

  return base;
}

Future<List<String>?> _lookupConnectionPath(
  HttpClient client,
  CoreConnectionSettings connection, {
  String? host,
  int? sourcePort,
}) async {
  HttpClientRequest? request;
  try {
    final uri = connection.endpoint.replace(path: '/connections');
    request =
        await client.getUrl(uri).timeout(const Duration(milliseconds: 1500));
    if (connection.secret.isNotEmpty) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${connection.secret}',
      );
    }
    request.headers.set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
    final response =
        await request.close().timeout(const Duration(milliseconds: 1500));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      return null;
    }
    final body = await utf8
        .decodeStream(response)
        .timeout(const Duration(milliseconds: 1500));
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['connections'] is! List) return null;
    final target = host?.toLowerCase();
    List<String>? fuzzyMatch;
    for (final raw in (decoded['connections'] as List).reversed) {
      if (raw is! Map) continue;
      final meta = raw['metadata'];
      final chains = raw['chains'];
      if (meta is! Map || chains is! List || chains.isEmpty) continue;
      final path = chains.whereType<String>().toList(growable: false);
      if (path.isEmpty) continue;
      if (sourcePort != null) {
        if (meta['sourcePort']?.toString() == sourcePort.toString()) {
          return path;
        }
        continue;
      }
      final metaHost = (meta['host'] ?? '').toString().toLowerCase();
      if (metaHost.isEmpty || target == null) continue;
      if (metaHost == target) return path;
      if (fuzzyMatch == null &&
          (target.endsWith('.$metaHost') || metaHost.endsWith('.$target'))) {
        fuzzyMatch = path;
      }
    }
    return fuzzyMatch;
  } catch (_) {
    request?.abort();
    return null;
  }
}

Future<String> _readNetworkText(
  OutboundClient client,
  String url, {
  required int timeout,
  List<OutboundRequest>? activeRequests,
  Future<bool> Function(HttpClientResponse)? verifyResponse,
}) async {
  final request =
      await client.getUrl(Uri.parse(url)).timeout(Duration(seconds: timeout));
  activeRequests?.add(request);
  try {
    request.headers
        .set(HttpHeaders.acceptHeader, 'application/json,text/plain');
    final response = await request.close().timeout(Duration(seconds: timeout));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>().timeout(Duration(seconds: timeout));
      throw HttpException('HTTP ${response.statusCode}');
    }
    if (verifyResponse != null && !await verifyResponse(response)) {
      throw const FormatException();
    }
    return await utf8
        .decodeStream(response)
        .timeout(Duration(seconds: timeout));
  } catch (_) {
    request.abort();
    rethrow;
  } finally {
    activeRequests?.remove(request);
  }
}

String? _cleanLocationValue(dynamic value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : text;
}

String? _domesticCountryCode({
  String? rawCode,
  String? country,
  String? region,
}) {
  final normalized = rawCode?.trim().toUpperCase();
  if (normalized != null &&
      normalized.length == 2 &&
      RegExp(r'^[A-Z]{2}$').hasMatch(normalized) &&
      normalized != 'CN') {
    return normalized;
  }
  String? fromName(String? text) {
    if (text == null || text.isEmpty) return null;
    for (final entry in _countryNamesZh.entries) {
      if (entry.value == text) return entry.key;
    }
    if (text.contains('香港')) return 'HK';
    if (text.contains('澳门')) return 'MO';
    if (text.contains('台湾')) return 'TW';
    for (final entry in _countryNamesZh.entries) {
      if (text.contains(entry.value)) return entry.key;
    }
    return null;
  }

  final byRegion = region != null &&
          (region.contains('香港') ||
              region.contains('澳门') ||
              region.contains('台湾'))
      ? fromName(region)
      : null;
  if (byRegion != null) return byRegion;
  if (normalized == 'CN') return 'CN';
  return fromName(country);
}

_IpInfo? _parseBaiduDomesticExit(String body) {
  final map = jsonDecode(body);
  if (map is! Map) return null;
  final code = map['code'];
  if (code is String && code.toLowerCase() != 'success') return null;
  final data = map['data'];
  if (data is! Map) return null;
  final ip = _cleanLocationValue(map['ip']) ?? _cleanLocationValue(data['ip']);
  if (ip == null || InternetAddress.tryParse(ip) == null) return null;
  final country = _cleanLocationValue(data['country']);
  final region = _cleanLocationValue(data['prov']);
  final city = _cleanLocationValue(data['city']) ?? region;
  return _IpInfo(
    ip: ip,
    country: country,
    countryCode: _domesticCountryCode(
      rawCode: _cleanLocationValue(data['area_code']),
      country: country,
      region: region,
    ),
    region: region,
    city: city,
    isp: _cleanLocationValue(data['isp']),
    timezone: _cleanLocationValue(data['timezone']),
    source: 'baidubce',
  );
}

_IpInfo? _parseBilibiliDomesticExit(String body) {
  final map = jsonDecode(body);
  if (map is! Map) return null;
  if (map['code'] != null && map['code'] != 0) return null;
  final data = map['data'];
  if (data is! Map) return null;
  final ip =
      _cleanLocationValue(data['addr']) ?? _cleanLocationValue(data['ip']);
  if (ip == null || InternetAddress.tryParse(ip) == null) return null;
  final country = _cleanLocationValue(data['country']);
  final region = _cleanLocationValue(data['province']) ??
      _cleanLocationValue(data['region']);
  final city = _cleanLocationValue(data['city']) ?? region;
  return _IpInfo(
    ip: ip,
    country: country,
    countryCode: _domesticCountryCode(country: country, region: region),
    region: region,
    city: city,
    isp: _cleanLocationValue(data['isp']),
    source: 'bilibili',
  );
}

_IpInfo? _parseDomesticSpeedExit(String body) {
  final map = jsonDecode(body);
  if (map is! Map) return null;
  final data = map['data'];
  if (data is! Map) return null;
  final rawLocation = data['location'];
  if (rawLocation is! List) return null;
  final location = rawLocation
      .whereType<String>()
      .where((value) => value.isNotEmpty)
      .toList(growable: false);
  final ip = _cleanLocationValue(data['ip']);
  if (ip == null || InternetAddress.tryParse(ip) == null) return null;
  final country = location.firstOrNull;
  final region = location.elementAtOrNull(1);
  return _IpInfo(
    ip: ip,
    country: country,
    countryCode: _domesticCountryCode(country: country, region: region),
    region: region,
    city: location.elementAtOrNull(2) ?? region,
    source: 'ipip.net',
  );
}

Future<_IpInfo?> _lookupDomesticExitInfo(
  Future<String> Function(String, {required int timeout}) getText, {
  int timeout = 4,
}) async {
  const providers = <(String, _IpInfo? Function(String))>[
    (
      'https://qifu-api.baidubce.com/ip/local/geo/v1/district',
      _parseBaiduDomesticExit,
    ),
    (
      'https://api.live.bilibili.com/xlive/web-room/v1/index/getIpInfo',
      _parseBilibiliDomesticExit,
    ),
    (
      'https://myip.ipip.net/json',
      _parseDomesticSpeedExit,
    ),
  ];
  for (final (url, parse) in providers) {
    try {
      final info = parse(await getText(url, timeout: timeout));
      if (info != null) return info;
    } catch (_) {}
  }
  return null;
}

Future<_IpInfo?> _probeSpeedExit(
  OutboundClient client,
  HttpClient controller,
  OutboundRoute proxy,
  HttpConnectionInfo? socket,
) async {
  final connection = proxy.connection;
  if (socket == null ||
      (!proxy.active &&
          (socket.remoteAddress.isLoopback ||
              socket.remoteAddress.isLinkLocal))) {
    return null;
  }
  final List<String>? path;
  if (proxy.active) {
    if (connection == null) return null;
    path = await _lookupConnectionPath(
      controller,
      connection,
      sourcePort: socket.localPort,
    );
    if (path == null) return null;
  } else {
    path = null;
  }

  String pathKey(List<String> items) => jsonEncode(items);
  final expectedPath = path == null ? null : pathKey(path);
  Future<bool> verify(HttpClientResponse response) async {
    if (connection == null || expectedPath == null) return true;
    final port = response.connectionInfo?.localPort;
    if (port == null) return false;
    final observed = await _lookupConnectionPath(
      controller,
      connection,
      sourcePort: port,
    );
    return observed != null && pathKey(observed) == expectedPath;
  }

  Future<String> getText(String url, {required int timeout}) =>
      _readNetworkText(
        client,
        url,
        timeout: math.min(timeout, 3),
        verifyResponse: verify,
      );

  Future<_IpInfo?> domestic() => _lookupDomesticExitInfo(getText, timeout: 3);

  if (path?.firstOrNull == 'DIRECT') {
    final info = await domestic();
    if (info != null) return info;
  }
  try {
    final info = await _lookupExitInfo(getText);
    if (InternetAddress.tryParse(info.ip) != null) return info;
  } catch (_) {}
  return path?.firstOrNull == 'DIRECT' ? null : domestic();
}

SinglePageExitInfo? _toSinglePageExit(_IpInfo info, int latencyMs) {
  if (InternetAddress.tryParse(info.ip) == null) return null;
  return SinglePageExitInfo(
    latencyMs: latencyMs,
    flag: info.flag,
    locationZh: info.localizedLocation(english: false, showFlag: false),
    locationEn: info.localizedLocation(english: true, showFlag: false),
    ip: info.ip,
  );
}

Future<({SinglePageExitInfo? domestic, SinglePageExitInfo? general})>
    probeSinglePageExits(
        {required OutboundRoute route, HttpClient? client}) async {
  if (route.connection == null) return (domestic: null, general: null);
  final owned = client == null;
  final http = route.bind(
      client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 5)));

  SinglePageExitInfo? domestic;
  SinglePageExitInfo? general;
  try {
    await Future.wait([
      () async {
        try {
          var latencyMs = 0;
          final info = await _lookupDomesticExitInfo(
            (url, {required timeout}) async {
              final watch = Stopwatch()..start();
              final body = await _readNetworkText(http, url, timeout: timeout);
              latencyMs = watch.elapsedMilliseconds;
              return body;
            },
          );
          if (info != null) domestic = _toSinglePageExit(info, latencyMs);
        } catch (_) {}
      }(),
      () async {
        try {
          var latencyMs = 0;
          final info = await _lookupExitInfo((url, {required timeout}) async {
            final watch = Stopwatch()..start();
            final body = await _readNetworkText(http, url, timeout: timeout);
            latencyMs = watch.elapsedMilliseconds;
            return body;
          });
          general = _toSinglePageExit(info, latencyMs);
        } catch (_) {}
      }(),
    ]);
    return (domestic: domestic, general: general);
  } finally {
    if (owned) http.close(force: true);
  }
}

class NetworkSpeedTestController extends ChangeNotifier
    with WidgetsBindingObserver {
  NetworkSpeedTestController(
    this._service, {
    Future<File?> Function(String)? preferenceFile,
  }) : _preferenceFile = preferenceFile ?? appPreferenceFile {
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  static const _maxThreads = 16;
  static const _settingsFile = 'network_speed_settings.json';
  static final _caiyunUrl = Uri.parse(
    'https://img.mcloud.139.com/material_prod/material_media/20221128/1669626861087.png',
  );
  final ProxyPlatformService _service;
  final Future<File?> Function(String) _preferenceFile;
  bool _disposed = false;
  bool _ready = false;
  int _threads = 8;
  Uri? _customDownload;
  Future<void> _preferenceWrites = Future.value();
  Future<void> _historyWrites = Future.value();

  Uri? get _directDownloadUri => switch (_provider) {
        _SpeedProvider.caiyun => _caiyunUrl,
        _SpeedProvider.custom => _customDownload,
        _ => null,
      };

  Future<void> _load() async {
    await Future.wait([_loadPreferences(), _loadHistory()]);
    if (!_disposed) _update(() => _ready = true);
  }

  Future<void> _loadPreferences() async {
    try {
      final file = await _preferenceFile(_settingsFile);
      if (file == null || !await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (_disposed || data is! Map) return;
      final threads = data['threads'];
      if (threads is int) _threads = threads.clamp(1, _maxThreads);
      final custom = data['customDownload'];
      if (custom is String) _customDownload = _parseSpeedDownloadUri(custom);
      final provider = _SpeedProvider.values
          .where((item) => item.name == data['provider'])
          .firstOrNull;
      if (provider != null &&
          (provider != _SpeedProvider.custom || _customDownload != null)) {
        _provider = provider;
      }
      _resetSpeedResults();
    } catch (_) {
      // Invalid or unavailable settings leave the defaults usable.
    }
  }

  void _savePreferences() {
    final snapshot = jsonEncode({
      'threads': _threads,
      'provider': _provider.name,
      'customDownload': _customDownload?.toString(),
    });
    _preferenceWrites = _preferenceWrites.then((_) async {
      try {
        final file = await _preferenceFile(_settingsFile);
        if (file == null) return;
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        try {
          await temporary.writeAsString(snapshot, flush: true);
          await temporary.rename(file.path);
        } finally {
          if (await temporary.exists()) await temporary.delete();
        }
      } catch (_) {
        // The selected options remain active for this application session.
      }
    });
  }

  void _setProvider(_SpeedProvider provider, {Uri? customDownload}) {
    if (_disposed ||
        _testingSpeed ||
        (provider == _provider &&
            (customDownload == null || customDownload == _customDownload))) {
      return;
    }
    _update(() {
      if (customDownload != null) _customDownload = customDownload;
      _provider = provider;
      _resetSpeedResults();
      _speedPhase = '待测';
    });
    _savePreferences();
  }

  void _setThreads(double value) {
    final count = value.round();
    if (_testingSpeed || count == _threads) return;
    _update(() => _threads = count);
    _savePreferences();
  }

  Future<void> _queueHistorySave(List<_SpeedRecord> records) {
    return _historyWrites = _historyWrites.then((_) => _saveHistory(records));
  }

  Future<void> _clearHistory() {
    _update(() => _history = const []);
    return _queueHistorySave(const []);
  }

  void _update(VoidCallback update) {
    update();
    notifyListeners();
  }

  void _leaveForeground() {
    _stop('已取消');
  }

  void _closeRequests() {
    _speedGeneration++;
    _speedClient?.close(force: true);
    _speedClient = null;
    _speedExitClient?.close(force: true);
    _speedExitClient = null;
    _speedExitController?.close(force: true);
    _speedExitController = null;
  }

  void _stop(String phase) {
    if (_disposed || !_testingSpeed) return;
    _closeRequests();
    _update(() {
      _testingSpeed = false;
      _speedPhase = phase;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _leaveForeground();
    } else if (state == AppLifecycleState.detached) {
      _stop('已取消');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _closeRequests();
    super.dispose();
  }

  // Speed test state
  _SpeedProvider _provider = _SpeedProvider.cloudflare;
  bool _testingSpeed = false;
  String _speedPhase = '待测';
  String _speedNode = _SpeedProvider.cloudflare.defaultNode;
  double _downloadMbps = 0;
  double _uploadMbps = 0;
  double? _peakDownloadMbps;
  double? _peakUploadMbps;
  int _rxBytes = 0;
  int _txBytes = 0;
  String? _speedError;
  int _speedGeneration = 0;
  OutboundClient? _speedClient;
  OutboundClient? _speedExitClient;
  HttpClient? _speedExitController;
  List<_SpeedRecord> _history = const [];

  Future<void> _loadHistory() async {
    try {
      final file = await _preferenceFile('network_test_history.json');
      if (file == null || !await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      final loaded = <_SpeedRecord>[];
      for (final item in decoded) {
        final record = _SpeedRecord.fromJson(item);
        if (record != null) loaded.add(record);
      }
      if (!_disposed) _update(() => _history = loaded);
    } catch (_) {
      // Ignore corrupt local history.
    }
  }

  Future<void> _saveHistory(List<_SpeedRecord> records) async {
    try {
      final file = await _preferenceFile('network_test_history.json');
      if (file == null) return;
      await file.parent.create(recursive: true);
      final encoded = jsonEncode([for (final item in records) item.toJson()]);
      await file.writeAsString(encoded, flush: true);
    } catch (_) {}
  }

  void _resetSpeedResults() {
    _speedNode = _directDownloadUri?.host ?? _provider.defaultNode;
    _downloadMbps = 0;
    _uploadMbps = 0;
    _peakDownloadMbps = null;
    _peakUploadMbps = null;
    _rxBytes = 0;
    _txBytes = 0;
    _speedError = null;
  }

  Future<void> _toggleSpeedTest() async {
    if (_testingSpeed) {
      _stop('已取消');
      return;
    }
    if (!_ready) return;

    final generation = ++_speedGeneration;
    final provider = _provider;
    final threads = _threads;
    final initialThreads = math.min(threads, 4);
    final directDownload = _directDownloadUri;
    _update(() {
      _testingSpeed = true;
      _speedPhase = '准备测速中';
      _resetSpeedResults();
    });

    final proxy = await OutboundRoute.resolve(_service);
    if (_disposed || generation != _speedGeneration) return;

    OutboundClient openSpeedClient() => _speedClient = _createTestClient(
          proxy,
          speedThreads: threads,
        );

    var speedClient = openSpeedClient();
    SpeedTestPhase? transferPhase;
    Timer? uiTimer;

    OutboundClient? exitClient;
    HttpClient? exitController;
    Future<_IpInfo?>? downloadExit;
    Future<_IpInfo?>? uploadExit;

    Future<_IpInfo?> probeExit(HttpConnectionInfo? socket) async {
      final lookup = exitClient ??= _speedExitClient = _createTestClient(proxy);
      final controller = exitController ??= _speedExitController = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2)
        ..findProxy = (_) => 'DIRECT';
      try {
        return await _probeSpeedExit(lookup, controller, proxy, socket);
      } catch (_) {
        return null;
      }
    }

    try {
      void applySpeedHeaders(
        OutboundRequest request, {
        bool isUpload = false,
      }) {
        request.headers.set(HttpHeaders.userAgentHeader, _browserUserAgent);
        if (provider == _SpeedProvider.cloudflare) {
          request.headers.set(
            HttpHeaders.refererHeader,
            'https://speed.cloudflare.com/',
          );
          if (isUpload) {
            request.headers.set('Origin', 'https://speed.cloudflare.com');
          }
        }
      }

      // Fetch Apple dynamic speed test config through the active proxy policy.
      AppleSpeedConfig? appleConfig;
      String? appleConfigError;
      if (provider == _SpeedProvider.apple) {
        OutboundRequest? request;
        try {
          request = await speedClient
              .getUrl(Uri.parse(AppleSpeedConfig.configUrl))
              .timeout(const Duration(seconds: 6));
          applySpeedHeaders(request);
          request.headers.set(HttpHeaders.acceptHeader, 'application/json');
          final response =
              await request.close().timeout(const Duration(seconds: 6));
          if (response.statusCode < 200 || response.statusCode >= 300) {
            await response.drain<void>().timeout(const Duration(seconds: 2));
            throw HttpException('Apple 配置接口 HTTP ${response.statusCode}');
          }
          final body = await utf8
              .decodeStream(response)
              .timeout(const Duration(seconds: 6));
          appleConfig = AppleSpeedConfig.parse(body);
          final endpoint = appleConfig.testEndpoint;
          if (endpoint != null &&
              !_disposed &&
              generation == _speedGeneration) {
            _update(() => _speedNode = endpoint);
          }
        } catch (error) {
          request?.abort();
          appleConfigError = '获取 Apple 测速配置失败：$error';
        }
        if (_disposed || generation != _speedGeneration) return;
      }

      String? lastSpeedError = appleConfigError;
      _update(() => _speedPhase = '下载测速中');

      // 2. Download test (2s warmup + 10s measurement, up to the selected thread limit)
      const warmupMs = 2000;
      const measureMs = 10000;
      const totalDlMs = warmupMs + measureMs;
      final dlController = AdaptiveConcurrencyController(
        minConcurrency: initialThreads,
        maxConcurrency: threads,
        initialConcurrency: initialThreads,
        stepUp: 2,
        stepDown: 2,
      );
      speedClient.close(force: true);
      final downloadClient = speedClient = openSpeedClient();
      final dlTotalWatch = Stopwatch()..start();
      final dlMeasureWatch = Stopwatch();
      transferPhase = SpeedTestPhase.onClose(
        () => downloadClient.close(force: true),
        const Duration(milliseconds: totalDlMs),
        dlMeasureWatch.stop,
      );
      var warmupRx = 0;
      var measuredRx = 0;
      var totalRx = 0;
      var currentDlMbps = 0.0;
      var lastSampleRx = 0;
      var lastSampleMs = 0;
      var dlWarmupDone = false;

      void finishDlWarmupIfReady() {
        if (!dlWarmupDone && dlTotalWatch.elapsedMilliseconds >= warmupMs) {
          dlWarmupDone = true;
          dlMeasureWatch.start();
          lastSampleRx = 0;
          lastSampleMs = 0;
        }
      }

      uiTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_disposed || generation != _speedGeneration) return;
        finishDlWarmupIfReady();
        final displayRx = dlWarmupDone ? measuredRx : warmupRx;
        final secs = dlWarmupDone
            ? math.max(0.2, dlMeasureWatch.elapsedMilliseconds / 1000)
            : math.max(0.2, dlTotalWatch.elapsedMilliseconds / 1000);
        currentDlMbps = (displayRx * 8) / secs / 1e6;
        _update(() {
          _rxBytes = totalRx;
          _downloadMbps = currentDlMbps;
        });
      });

      final dlWorkers = <Future<void>>[];
      final startedDlWorkers = <int>{};

      Future<void> dlWorker(int workerIndex) async {
        while (!_disposed &&
            generation == _speedGeneration &&
            dlTotalWatch.elapsedMilliseconds < totalDlMs) {
          if (workerIndex >= dlController.current) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            continue;
          }
          final ts = DateTime.now().microsecondsSinceEpoch;
          final downloadUrl = directDownload ??
              Uri.parse(
                provider == _SpeedProvider.cloudflare
                    ? 'https://speed.cloudflare.com/__down?bytes=${selectCloudflareDownloadBytes(currentDlMbps)}&ts=$ts'
                    : (appleConfig?.downloadUrl ??
                        AppleSpeedConfig.fallbackDownloadUrl),
              );
          OutboundRequest? request;
          try {
            request = await downloadClient
                .getUrl(downloadUrl)
                .timeout(const Duration(seconds: 6));
            applySpeedHeaders(request);
            final response =
                await request.close().timeout(const Duration(seconds: 6));
            if (response.statusCode < 200 || response.statusCode >= 300) {
              lastSpeedError = '下载 HTTP ${response.statusCode}';
              await response.drain<void>().timeout(const Duration(seconds: 2));
              break;
            }
            final socket = response.connectionInfo;
            if (provider != _SpeedProvider.apple ||
                appleConfig?.testEndpoint == null) {
              final host = response.headers.host;
              if (host != null && host.isNotEmpty) _speedNode = host;
            }
            await for (final chunk in response) {
              if (_disposed ||
                  generation != _speedGeneration ||
                  dlTotalWatch.elapsedMilliseconds >= totalDlMs) {
                return;
              }
              finishDlWarmupIfReady();
              final len = chunk.length;
              if (len > 0) downloadExit ??= probeExit(socket);
              totalRx += len;
              if (dlWarmupDone) {
                measuredRx += len;
              } else {
                warmupRx += len;
              }
            }
          } catch (error) {
            if (_disposed || generation != _speedGeneration) return;
            if (dlTotalWatch.elapsedMilliseconds >= totalDlMs) return;
            lastSpeedError = '$error';
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
        }
      }

      void ensureDlWorkers(int target) {
        for (var i = 0; i < target; i++) {
          if (startedDlWorkers.add(i)) {
            dlWorkers.add(dlWorker(i));
          }
        }
      }

      ensureDlWorkers(dlController.current);

      // Adaptive concurrency coordinator during download.
      while (!_disposed &&
          generation == _speedGeneration &&
          dlTotalWatch.elapsedMilliseconds < totalDlMs) {
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        if (_disposed || generation != _speedGeneration) break;
        finishDlWarmupIfReady();
        if (dlWarmupDone) {
          final nowMs = dlMeasureWatch.elapsedMilliseconds;
          final deltaMs = nowMs - lastSampleMs;
          final deltaRx = measuredRx - lastSampleRx;
          if (deltaMs >= 500 && deltaRx > 0) {
            final intervalMbps = (deltaRx * 8) / (deltaMs / 1000) / 1e6;
            lastSampleMs = nowMs;
            lastSampleRx = measuredRx;
            _peakDownloadMbps = math.max(_peakDownloadMbps ?? 0, intervalMbps);
            final nextTarget = dlController.update(intervalMbps);
            ensureDlWorkers(nextTarget);
          }
        } else {
          final secs = math.max(0.2, dlTotalWatch.elapsedMilliseconds / 1000);
          final warmupMbps = (warmupRx * 8) / secs / 1e6;
          if (warmupMbps > 0) {
            final nextTarget = dlController.update(warmupMbps);
            ensureDlWorkers(nextTarget);
          }
        }
      }

      dlMeasureWatch.stop();
      transferPhase.close();
      await Future.wait(dlWorkers);
      uiTimer.cancel();
      uiTimer = null;
      if (_disposed || generation != _speedGeneration) return;

      final dlMeasuredSecs = dlMeasureWatch.elapsedMilliseconds / 1000;
      final finalDownloadMbps = dlWarmupDone && dlMeasuredSecs >= 0.2
          ? (measuredRx * 8) / dlMeasuredSecs / 1e6
          : (dlTotalWatch.elapsedMilliseconds >= 200
              ? (totalRx * 8) / (dlTotalWatch.elapsedMilliseconds / 1000) / 1e6
              : 0.0);
      _update(() {
        _rxBytes = totalRx;
        _downloadMbps = finalDownloadMbps;
        if (directDownload == null) _speedPhase = '上传测速中';
      });

      // 3. Upload test (shared engine for Cloudflare & Apple:
      //    2s warmup + 10s measurement, adaptive streams, 4-8 MiB random blocks)
      String? uploadError;
      final String? uploadUrl;
      if (directDownload != null) {
        uploadUrl = null;
      } else if (provider == _SpeedProvider.cloudflare) {
        uploadUrl = 'https://speed.cloudflare.com/__up';
      } else {
        if (appleConfig == null) {
          uploadUrl = null;
          uploadError = appleConfigError ?? 'Apple 测速配置不可用，无法执行上传测速';
        } else if (appleConfig.uploadUrl == null) {
          uploadUrl = null;
          uploadError = 'Apple 测速配置未提供上传接口地址';
        } else {
          uploadUrl = appleConfig.uploadUrl;
        }
      }

      var measuredTx = 0;
      var totalTx = 0;
      final ulMeasureWatch = Stopwatch();
      var ulWarmupDone = false;

      if (uploadUrl != null) {
        final resolvedUploadUrl = uploadUrl;
        const maxBlockBytes = 8 * 1024 * 1024;
        const writeSliceBytes = 256 * 1024;
        final uploadBuffer = generateRandomUploadBuffer(maxBlockBytes);
        final uploadClient = speedClient = openSpeedClient();

        final ulController = AdaptiveConcurrencyController(
          minConcurrency: initialThreads,
          maxConcurrency: threads,
          initialConcurrency: initialThreads,
          stepUp: 1,
          stepDown: 1,
        );
        final ulTotalWatch = Stopwatch()..start();
        transferPhase = SpeedTestPhase.onClose(
          () => uploadClient.close(force: true),
          const Duration(milliseconds: totalDlMs),
          ulMeasureWatch.stop,
        );
        var warmupTx = 0;
        var currentUlMbps = 0.0;
        var lastSampleTx = 0;
        var lastSampleMs = 0;

        void finishUlWarmupIfReady() {
          if (!ulWarmupDone && ulTotalWatch.elapsedMilliseconds >= warmupMs) {
            ulWarmupDone = true;
            ulMeasureWatch.start();
            lastSampleTx = 0;
            lastSampleMs = 0;
          }
        }

        uiTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
          if (_disposed || generation != _speedGeneration) return;
          finishUlWarmupIfReady();
          final displayTx = ulWarmupDone ? measuredTx : warmupTx;
          final secs = ulWarmupDone
              ? math.max(0.2, ulMeasureWatch.elapsedMilliseconds / 1000)
              : math.max(0.2, ulTotalWatch.elapsedMilliseconds / 1000);
          currentUlMbps = (displayTx * 8) / secs / 1e6;
          _update(() {
            _txBytes = totalTx;
            _uploadMbps = currentUlMbps;
          });
        });

        final ulWorkers = <Future<void>>[];
        final startedUlWorkers = <int>{};

        Future<void> ulWorker(int workerIndex) async {
          while (!_disposed &&
              generation == _speedGeneration &&
              ulTotalWatch.elapsedMilliseconds < totalDlMs) {
            if (workerIndex >= ulController.current) {
              await Future<void>.delayed(const Duration(milliseconds: 100));
              continue;
            }
            final blockSize = ulWarmupDone
                ? selectUploadBlockBytes(currentUlMbps)
                : 4 * 1024 * 1024;
            final targetUri = provider == _SpeedProvider.cloudflare
                ? Uri.parse(
                    '$resolvedUploadUrl?ts=${DateTime.now().microsecondsSinceEpoch}',
                  )
                : Uri.parse(resolvedUploadUrl);
            OutboundRequest? request;
            try {
              request = await uploadClient
                  .postUrl(targetUri)
                  .timeout(const Duration(seconds: 6));
              applySpeedHeaders(request, isUpload: true);
              request.bufferOutput = false;
              request.headers.contentType = ContentType.binary;
              request.contentLength = blockSize;

              final response = await request.close(writeBody: (add) {
                // Stream the incompressible payload in slices to avoid double-buffering.
                var offset = 0;
                while (offset < blockSize) {
                  if (_disposed ||
                      generation != _speedGeneration ||
                      ulTotalWatch.elapsedMilliseconds >= totalDlMs) {
                    throw StateError('测速已停止');
                  }
                  final end = math.min(offset + writeSliceBytes, blockSize);
                  add(Uint8List.sublistView(uploadBuffer, offset, end));
                  offset = end;
                }
              }).timeout(const Duration(seconds: 15));
              final status = response.statusCode;
              final socket = response.connectionInfo;
              String? bodyText;
              if (provider == _SpeedProvider.apple) {
                bodyText = await utf8
                    .decodeStream(response)
                    .timeout(const Duration(seconds: 3));
              } else {
                await response
                    .drain<void>()
                    .timeout(const Duration(seconds: 3));
              }
              if (_disposed ||
                  generation != _speedGeneration ||
                  ulTotalWatch.elapsedMilliseconds >= totalDlMs) {
                return;
              }
              if (status < 200 || status >= 300) {
                uploadError ??= '${provider.label} 上传 HTTP $status';
                lastSpeedError = uploadError;
                break;
              }

              // Count only server-confirmed bytes after HTTP 2xx response.
              final confirmedBytes = parseConfirmedUploadBytes(
                fallbackBytes: blockSize,
                cfUploadBytesHeader:
                    response.headers.value('cf-meta-upload-bytes'),
                responseBody: bodyText,
              );
              if (totalRx == 0 && confirmedBytes > 0) {
                uploadExit ??= probeExit(socket);
              }
              finishUlWarmupIfReady();
              totalTx += confirmedBytes;
              if (ulWarmupDone) {
                measuredTx += confirmedBytes;
              } else {
                warmupTx += confirmedBytes;
              }
            } catch (error) {
              request?.abort();
              if (_disposed || generation != _speedGeneration) return;
              if (ulTotalWatch.elapsedMilliseconds >= totalDlMs) return;
              uploadError ??= '${provider.label} 上传失败：$error';
              lastSpeedError = uploadError;
              await Future<void>.delayed(const Duration(milliseconds: 120));
            }
          }
        }

        void ensureUlWorkers(int target) {
          for (var i = 0; i < target; i++) {
            if (startedUlWorkers.add(i)) {
              ulWorkers.add(ulWorker(i));
            }
          }
        }

        ensureUlWorkers(ulController.current);

        while (!_disposed &&
            generation == _speedGeneration &&
            ulTotalWatch.elapsedMilliseconds < totalDlMs) {
          await Future<void>.delayed(const Duration(milliseconds: 1000));
          if (_disposed || generation != _speedGeneration) break;
          finishUlWarmupIfReady();
          if (ulWarmupDone) {
            final nowMs = ulMeasureWatch.elapsedMilliseconds;
            final deltaMs = nowMs - lastSampleMs;
            final deltaTx = measuredTx - lastSampleTx;
            if (deltaMs >= 500 && deltaTx > 0) {
              final intervalMbps = (deltaTx * 8) / (deltaMs / 1000) / 1e6;
              lastSampleMs = nowMs;
              lastSampleTx = measuredTx;
              _peakUploadMbps = math.max(_peakUploadMbps ?? 0, intervalMbps);
              final nextTarget = ulController.update(intervalMbps);
              ensureUlWorkers(nextTarget);
            }
          } else {
            final secs = math.max(0.2, ulTotalWatch.elapsedMilliseconds / 1000);
            final warmupMbps = (warmupTx * 8) / secs / 1e6;
            if (warmupMbps > 0) {
              final nextTarget = ulController.update(warmupMbps);
              ensureUlWorkers(nextTarget);
            }
          }
        }

        ulMeasureWatch.stop();
        transferPhase.close();
        await Future.wait(ulWorkers);
        uiTimer.cancel();
        uiTimer = null;
        if (_disposed || generation != _speedGeneration) return;

        final ulMeasuredSecs = ulMeasureWatch.elapsedMilliseconds / 1000;
        final finalUploadMbps = ulWarmupDone && ulMeasuredSecs >= 0.2
            ? (measuredTx * 8) / ulMeasuredSecs / 1e6
            : (ulTotalWatch.elapsedMilliseconds >= 200
                ? (totalTx * 8) /
                    (ulTotalWatch.elapsedMilliseconds / 1000) /
                    1e6
                : 0.0);
        _update(() {
          _txBytes = totalTx;
          _uploadMbps = finalUploadMbps;
        });
      }

      if (_disposed || generation != _speedGeneration) return;

      if (directDownload != null && totalRx == 0) {
        throw HttpException(lastSpeedError ?? '下载链接没有返回可测量的数据');
      }
      if (totalRx == 0 && totalTx == 0) {
        throw HttpException(lastSpeedError ?? '测速请求全部失败');
      }

      final probe = totalRx > 0 ? downloadExit : uploadExit;
      final exit = await probe?.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      if (_disposed || generation != _speedGeneration) return;
      final record = _SpeedRecord(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        provider: provider.label,
        node: _speedNode,
        downloadMbps: _downloadMbps,
        uploadMbps: _uploadMbps,
        rxBytes: _rxBytes,
        txBytes: _txBytes,
        exit: exit,
      );
      final nextHistory = [record, ..._history].take(30).toList();
      _update(() {
        _testingSpeed = false;
        _speedPhase = '已完成';
        _speedError = totalTx == 0 ? uploadError : null;
        _history = nextHistory;
      });
      await _queueHistorySave(nextHistory);
    } catch (error) {
      if (_disposed || generation != _speedGeneration) return;
      _update(() {
        _testingSpeed = false;
        _speedPhase = '失败';
        _speedError = '$error';
      });
    } finally {
      exitClient?.close(force: true);
      if (identical(_speedExitClient, exitClient)) _speedExitClient = null;
      exitController?.close(force: true);
      if (identical(_speedExitController, exitController)) {
        _speedExitController = null;
      }
      uiTimer?.cancel();
      transferPhase?.close();
      speedClient.close(force: true);
      if (identical(_speedClient, speedClient)) _speedClient = null;
    }
  }
}
