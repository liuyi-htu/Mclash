import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_connection_settings.dart';
import '../core/models.dart';
import '../services/native_proxy_service.dart';
import '../shared/app_appearance.dart';
import '../shared/glass_style.dart';
import '../shared/settings_sheet.dart';
import '../shared/top_notice.dart';
import 'network_test_icons.dart';

class NetworkTestPage extends StatefulWidget {
  const NetworkTestPage({super.key, this.proxyRunning = false});

  final bool proxyRunning;

  @override
  State<NetworkTestPage> createState() => _NetworkTestPageState();
}

enum _NetworkTab { connectivity, speed, ip }

enum _SpeedProvider { cloudflare, apple }

extension _SpeedProviderLabel on _SpeedProvider {
  String get label => switch (this) {
        _SpeedProvider.cloudflare => 'Cloudflare',
        _SpeedProvider.apple => 'Apple',
      };

  String get defaultNode => switch (this) {
        _SpeedProvider.cloudflare => 'speed.cloudflare.com',
        _SpeedProvider.apple => 'mensura.cdn-apple.com',
      };
}

class _ConnectivityGroup {
  const _ConnectivityGroup(this.title, this.items);
  final String title;
  final List<_ConnectivityItem> items;
}

class _ConnectivityItem {
  const _ConnectivityItem({
    required this.id,
    required this.name,
    required this.url,
    this.traceUrl,
    this.domestic = false,
  });

  final String id;
  final String name;
  final String url;
  final String? traceUrl;
  final bool domestic;
}

enum _CheckStatus { idle, testing, ok, limited, failed }

class _CheckResult {
  const _CheckResult(
    this.status, {
    this.ms,
    this.detail,
    this.countryCode,
    this.regionLabel,
  });

  final _CheckStatus status;
  final int? ms;
  final String? detail;
  final String? countryCode;
  final String? regionLabel;
}

const _countryNamesZh = <String, String>{
  'CN': '中国',
  'HK': '香港',
  'MO': '澳门',
  'TW': '台湾',
  'JP': '日本',
  'KR': '韩国',
  'SG': '新加坡',
  'US': '美国',
  'GB': '英国',
  'DE': '德国',
  'FR': '法国',
  'NL': '荷兰',
  'CA': '加拿大',
  'AU': '澳大利亚',
  'RU': '俄罗斯',
  'IN': '印度',
  'MY': '马来西亚',
  'TH': '泰国',
  'VN': '越南',
  'PH': '菲律宾',
  'ID': '印尼',
  'TR': '土耳其',
  'BR': '巴西',
  'AR': '阿根廷',
  'IT': '意大利',
  'ES': '西班牙',
  'CH': '瑞士',
  'SE': '瑞典',
  'NO': '挪威',
  'FI': '芬兰',
  'PL': '波兰',
  'UA': '乌克兰',
  'IE': '爱尔兰',
  'NZ': '新西兰',
  'AE': '阿联酋',
  'IL': '以色列',
  'ZA': '南非',
  'MX': '墨西哥',
};

String _flagEmoji(String? countryCode) {
  final code = (countryCode ?? '').trim().toUpperCase();
  if (code.length != 2) return '';
  final first = code.codeUnitAt(0);
  final second = code.codeUnitAt(1);
  if (first < 65 || first > 90 || second < 65 || second > 90) return '';
  return String.fromCharCodes([0x1F1E6 + first - 65, 0x1F1E6 + second - 65]);
}

String _countryLabel(String? countryCode, {String? regionLabel}) {
  final code = (countryCode ?? '').trim().toUpperCase();
  if (code.length != 2) return '';
  final flag = _flagEmoji(code);
  final city = regionLabel?.trim();
  if (city != null && city.isNotEmpty) return '$flag $city';
  final name = _countryNamesZh[code] ?? code;
  return '$flag $name';
}

class _IpInfo {
  const _IpInfo({
    required this.ip,
    this.country,
    this.countryCode,
    this.city,
    this.region,
    this.isp,
    this.org,
    this.asn,
    this.timezone,
    this.type,
    this.source,
    this.riskScore,
    this.isProxy,
    this.isHosting,
    this.isMobile,
    this.riskType,
    this.riskSource,
  });

  final String ip;
  final String? country;
  final String? countryCode;
  final String? city;
  final String? region;
  final String? isp;
  final String? org;
  final String? asn;
  final String? timezone;
  final String? type;
  final String? source;
  final int? riskScore;
  final bool? isProxy;
  final bool? isHosting;
  final bool? isMobile;
  final String? riskType;
  final String? riskSource;

  bool get hasRisk =>
      riskScore != null ||
      isProxy != null ||
      isHosting != null ||
      isMobile != null ||
      (riskType?.isNotEmpty ?? false);

  String get networkTypeLabel {
    if (isMobile == true) return '移动网络';
    if (isHosting == true) return '机房 / 托管 (IDC)';
    final rt = riskType?.toLowerCase();
    if (rt == 'hosting') return '机房 / 托管 (IDC)';
    if (rt == 'residential') return '住宅 / 家宽';
    if (rt == 'business') return '商业宽带';
    if (isHosting == false && isMobile == false) return '住宅 / 家宽 (ISP)';
    if (riskType != null && riskType!.isNotEmpty) return riskType!;
    return '未知';
  }

  String get proxyFlagLabel {
    if (isProxy == true) {
      if (riskType != null &&
          riskType!.isNotEmpty &&
          riskType!.toLowerCase() != 'unknown') {
        return '是（$riskType）';
      }
      return '是';
    }
    if (isProxy == false) return '否';
    return '未知';
  }

  String get sourceLabel {
    final parts = [
      if (source != null && source!.isNotEmpty) source!,
      if (riskSource != null && riskSource!.isNotEmpty) riskSource!,
    ];
    return parts.isEmpty ? '公开接口' : parts.join(' + ');
  }

  _IpInfo withRisk({
    int? riskScore,
    bool? isProxy,
    bool? isHosting,
    bool? isMobile,
    String? riskType,
    String? riskSource,
  }) =>
      _IpInfo(
        ip: ip,
        country: country,
        countryCode: countryCode,
        city: city,
        region: region,
        isp: isp,
        org: org,
        asn: asn,
        timezone: timezone,
        type: type,
        source: source,
        riskScore: riskScore,
        isProxy: isProxy,
        isHosting: isHosting,
        isMobile: isMobile,
        riskType: riskType,
        riskSource: riskSource,
      );

  String get flag => _flagEmoji(countryCode);

  String get locationLabel {
    final c = (country ?? '').trim();
    final ct = (city ?? '').trim();
    final parts = <String>[
      if (c.isNotEmpty) _countryNamesZh[countryCode?.toUpperCase()] ?? c,
      if (ct.isNotEmpty && ct.toLowerCase() != c.toLowerCase()) ct,
    ];
    if (parts.isEmpty) return region?.isNotEmpty == true ? region! : '未知';
    return '${flag.isEmpty ? '' : '$flag '}${parts.join(' ')}';
  }
}

class _SpeedRecord {
  const _SpeedRecord({
    required this.timestampMs,
    required this.provider,
    required this.node,
    this.latencyMs,
    this.jitterMs,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.rxBytes,
    required this.txBytes,
    this.ip,
    this.location,
  });

  final int timestampMs;
  final String provider;
  final String node;
  final int? latencyMs;
  final int? jitterMs;
  final double downloadMbps;
  final double uploadMbps;
  final int rxBytes;
  final int txBytes;
  final String? ip;
  final String? location;

  Map<String, Object?> toJson() => {
        't': timestampMs,
        'p': provider,
        'n': node,
        'l': latencyMs,
        'j': jitterMs,
        'd': downloadMbps,
        'u': uploadMbps,
        'rx': rxBytes,
        'tx': txBytes,
        'ip': ip,
        'loc': location,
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
      latencyMs: raw['l'] is num ? (raw['l'] as num).toInt() : null,
      jitterMs: raw['j'] is num ? (raw['j'] as num).toInt() : null,
      downloadMbps: d.toDouble(),
      uploadMbps: u.toDouble(),
      rxBytes: raw['rx'] is num ? (raw['rx'] as num).toInt() : 0,
      txBytes: raw['tx'] is num ? (raw['tx'] as num).toInt() : 0,
      ip: raw['ip'] is String ? raw['ip'] as String : null,
      location: raw['loc'] is String ? raw['loc'] as String : null,
    );
  }
}

const _connectivityGroups = <_ConnectivityGroup>[
  _ConnectivityGroup('AI 服务', [
    _ConnectivityItem(
      id: 'chatgpt',
      name: 'ChatGPT',
      url: 'https://chatgpt.com/',
      traceUrl: 'https://chatgpt.com/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'claude',
      name: 'Claude',
      url: 'https://claude.ai/cdn-cgi/trace',
      traceUrl: 'https://claude.ai/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'gemini',
      name: 'Gemini',
      url: 'https://gemini.google.com/',
    ),
    _ConnectivityItem(
      id: 'grok',
      name: 'Grok',
      url: 'https://grok.com/',
      traceUrl: 'https://grok.com/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'perplexity',
      name: 'Perplexity',
      url: 'https://www.perplexity.ai/cdn-cgi/trace',
      traceUrl: 'https://www.perplexity.ai/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'copilot',
      name: 'Copilot',
      url: 'https://copilot.microsoft.com/',
    ),
    _ConnectivityItem(
      id: 'deepseek',
      name: 'DeepSeek',
      url: 'https://chat.deepseek.com/',
      domestic: true,
    ),
    _ConnectivityItem(
      id: 'doubao',
      name: 'Doubao',
      url: 'https://www.doubao.com/',
      domestic: true,
    ),
  ]),
  _ConnectivityGroup('社交媒体', [
    _ConnectivityItem(
      id: 'x',
      name: 'X (Twitter)',
      url: 'https://x.com/',
      traceUrl: 'https://x.com/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'telegram',
      name: 'Telegram',
      url: 'https://telegram.org/',
    ),
    _ConnectivityItem(
      id: 'discord',
      name: 'Discord',
      url: 'https://discord.com/',
      traceUrl: 'https://discord.com/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'instagram',
      name: 'Instagram',
      url: 'https://www.instagram.com/',
    ),
    _ConnectivityItem(
      id: 'reddit',
      name: 'Reddit',
      url: 'https://www.reddit.com/favicon.ico',
    ),
    _ConnectivityItem(
      id: 'facebook',
      name: 'Facebook',
      url: 'https://www.facebook.com/',
    ),
    _ConnectivityItem(
      id: 'tiktok',
      name: 'TikTok',
      url: 'https://www.tiktok.com/',
    ),
    _ConnectivityItem(
      id: 'douyin',
      name: 'Douyin',
      url: 'https://www.douyin.com/',
      domestic: true,
    ),
  ]),
  _ConnectivityGroup('流媒体与视频', [
    _ConnectivityItem(
      id: 'youtube',
      name: 'YouTube',
      url: 'https://www.youtube.com/generate_204',
    ),
    _ConnectivityItem(
      id: 'netflix',
      name: 'Netflix',
      url: 'https://www.netflix.com/',
    ),
    _ConnectivityItem(
      id: 'spotify',
      name: 'Spotify',
      url: 'https://open.spotify.com/',
    ),
    _ConnectivityItem(
      id: 'twitch',
      name: 'Twitch',
      url: 'https://www.twitch.tv/',
    ),
    _ConnectivityItem(
      id: 'bilibili',
      name: 'Bilibili',
      url: 'https://www.bilibili.com/',
      domestic: true,
    ),
  ]),
  _ConnectivityGroup('常用服务', [
    _ConnectivityItem(
      id: 'google',
      name: 'Google',
      url: 'https://www.google.com/generate_204',
    ),
    _ConnectivityItem(
      id: 'github',
      name: 'GitHub',
      url: 'https://github.com/',
    ),
    _ConnectivityItem(
      id: 'cloudflare',
      name: 'Cloudflare',
      url: 'https://www.cloudflare.com/cdn-cgi/trace',
      traceUrl: 'https://www.cloudflare.com/cdn-cgi/trace',
    ),
    _ConnectivityItem(
      id: 'apple',
      name: 'Apple',
      url: 'https://captive.apple.com/hotspot-detect.html',
    ),
    _ConnectivityItem(
      id: 'wikipedia',
      name: 'Wikipedia',
      url: 'https://www.wikipedia.org/',
    ),
  ]),
];

class _NetworkTestPageState extends State<NetworkTestPage> {
  static const _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  late HttpClient _client =
      _createClient(null, requireProxy: widget.proxyRunning);
  final HttpClient _controllerClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = (_) => 'DIRECT';
  CoreConnectionSettings? _runningConnection;
  int? _proxyPort;
  late bool _proxyActive = widget.proxyRunning;
  bool _disposed = false;
  _NetworkTab _tab = _NetworkTab.connectivity;
  double _scrollOffset = 0;

  // Connectivity state
  final Map<String, _CheckResult> _results = {};
  bool _checkingAll = false;
  int _checkGeneration = 0;

  // Speed test state
  _SpeedProvider _provider = _SpeedProvider.cloudflare;
  bool _testingSpeed = false;
  String _speedPhase = '待测';
  String _speedNode = _SpeedProvider.cloudflare.defaultNode;
  int? _latencyMs;
  int? _jitterMs;
  double _downloadMbps = 0;
  double _uploadMbps = 0;
  int _rxBytes = 0;
  int _txBytes = 0;
  String? _speedError;
  int _speedGeneration = 0;
  final List<HttpClientRequest> _activeRequests = [];
  List<_SpeedRecord> _history = const [];

  // IP state
  _IpInfo? _ipInfo;
  bool _loadingIp = false;
  String? _ipError;
  int _ipGeneration = 0;

  HttpClient _createClient(int? proxyPort, {bool requireProxy = false}) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    if (proxyPort != null) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    } else if (requireProxy) {
      client.findProxy = (_) => throw StateError('代理正在运行，但无法获取本机代理端口，已禁止直连');
    } else {
      client.findProxy = (_) => 'DIRECT';
    }
    return client;
  }

  void _applyProxyPort(int? port, {bool requireProxy = false}) {
    if (_proxyPort == port && _proxyActive == requireProxy) return;
    final previous = _client;
    _proxyPort = port;
    _ipInfo = null;
    _client = _createClient(port, requireProxy: requireProxy);
    previous.close(force: true);
  }

  Future<void> _resolveProxyPort() async {
    int? port;
    CoreConnectionSettings? connection;
    var active = _proxyActive;
    try {
      final status = await NativeProxyService.instance.getProxyStatus();
      active = status == ProxyStatus.running;
      if (active) {
        final settings = await NativeProxyService.instance
            .getRunningCoreConnectionSettings();
        if (settings.mixedPort >= 1 && settings.mixedPort <= 65535) {
          port = settings.mixedPort;
          connection = settings;
        }
      }
    } catch (_) {
      // Never silently downgrade to DIRECT if proxy is known to be running.
      port = null;
      connection = null;
    }
    if (_disposed || !mounted) return;
    _runningConnection = connection;
    _applyProxyPort(port, requireProxy: active);
    if (_proxyActive != active) {
      setState(() => _proxyActive = active);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
    unawaited(_resolveProxyPort());
  }

  @override
  void dispose() {
    _disposed = true;
    _checkGeneration++;
    _speedGeneration++;
    _ipGeneration++;
    _abortActiveRequests();
    _client.close(force: true);
    _controllerClient.close(force: true);
    super.dispose();
  }

  void _abortActiveRequests() {
    for (final request in _activeRequests) {
      try {
        request.abort();
      } catch (_) {}
    }
    _activeRequests.clear();
  }

  Future<void> _loadHistory() async {
    try {
      final file = await appPreferenceFile('network_test_history.json');
      if (file == null || !await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      final loaded = <_SpeedRecord>[];
      for (final item in decoded) {
        final record = _SpeedRecord.fromJson(item);
        if (record != null) loaded.add(record);
      }
      if (mounted) setState(() => _history = loaded);
    } catch (_) {
      // Ignore corrupt local history.
    }
  }

  Future<void> _saveHistory(List<_SpeedRecord> records) async {
    try {
      final file = await appPreferenceFile('network_test_history.json');
      if (file == null) return;
      await file.parent.create(recursive: true);
      final encoded = jsonEncode([for (final item in records) item.toJson()]);
      await file.writeAsString(encoded, flush: true);
    } catch (_) {}
  }

  Future<void> _runAllConnectivity() async {
    if (_checkingAll) {
      setState(() {
        _checkGeneration++;
        _checkingAll = false;
      });
      _abortActiveRequests();
      return;
    }
    final generation = ++_checkGeneration;
    final items = [for (final group in _connectivityGroups) ...group.items];
    setState(() {
      _checkingAll = true;
      for (final item in items) {
        _results[item.id] = const _CheckResult(_CheckStatus.testing);
      }
    });

    await _resolveProxyPort();
    if (!mounted || generation != _checkGeneration) return;

    var nextIndex = 0;
    final defaultExitFuture = _fetchDefaultCountryCode();
    final domesticExitFuture = _fetchDomesticCountryCode();
    Future<void> worker() async {
      while (true) {
        if (!mounted || generation != _checkGeneration) return;
        final current = nextIndex++;
        if (current >= items.length) return;
        final item = items[current];
        final result = await _probeItem(
          item,
          defaultExitFuture: defaultExitFuture,
          domesticExitFuture: domesticExitFuture,
        );
        if (!mounted || generation != _checkGeneration) return;
        setState(() => _results[item.id] = result);
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    if (mounted && generation == _checkGeneration) {
      setState(() => _checkingAll = false);
    }
  }

  Future<void> _runSingleConnectivity(_ConnectivityItem item) async {
    final generation = _checkGeneration;
    setState(
        () => _results[item.id] = const _CheckResult(_CheckStatus.testing));
    await _resolveProxyPort();
    if (!mounted || generation != _checkGeneration) return;
    final result = await _probeItem(
      item,
      defaultExitFuture: _fetchDefaultCountryCode(),
      domesticExitFuture: _fetchDomesticCountryCode(),
    );
    if (!mounted || generation != _checkGeneration) return;
    setState(() => _results[item.id] = result);
  }

  Future<String?> _fetchDefaultCountryCode() async {
    if (_ipInfo?.countryCode?.length == 2) {
      return _ipInfo!.countryCode!.toUpperCase();
    }
    try {
      final info = await _fetchIpInfo(includeRisk: false);
      if (mounted && _ipInfo == null) _ipInfo = info;
      return info.countryCode?.toUpperCase();
    } catch (_) {
      return null;
    }
  }

  Future<({String code, String? city})?> _fetchDomesticCountryCode() async {
    try {
      final text = await _getText(
        'https://myip.ipip.net/json',
        timeout: 4,
      );
      final map = jsonDecode(text);
      if (map is Map && map['data'] is Map) {
        final loc = (map['data'] as Map)['location'];
        if (loc is List && loc.isNotEmpty) {
          final country = loc.first.toString();
          String? code;
          if (country.contains('中国')) {
            code = 'CN';
          } else if (country.contains('香港')) {
            code = 'HK';
          } else if (country.contains('台湾')) {
            code = 'TW';
          } else if (country.contains('韩国')) {
            code = 'KR';
          } else if (country.contains('日本')) {
            code = 'JP';
          } else if (country.contains('新加坡')) {
            code = 'SG';
          } else if (country.contains('美国')) {
            code = 'US';
          }
          if (code != null) {
            String? city;
            if (code == 'CN') {
              final rawCity = loc.length > 2 ? loc[2]?.toString().trim() : null;
              final rawProv = loc.length > 1 ? loc[1]?.toString().trim() : null;
              if (rawCity != null && rawCity.isNotEmpty) {
                city = rawCity;
              } else if (rawProv != null && rawProv.isNotEmpty) {
                city = rawProv;
              }
            }
            return (code: code, city: city);
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _lookupConnectionChain(String host) async {
    final connection = _runningConnection;
    if (connection == null) return null;
    HttpClientRequest? request;
    try {
      final uri = connection.endpoint.replace(path: '/connections');
      request = await _controllerClient
          .getUrl(uri)
          .timeout(const Duration(milliseconds: 1500));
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
      final target = host.toLowerCase();
      String? fuzzyMatch;
      for (final raw in (decoded['connections'] as List).reversed) {
        if (raw is! Map) continue;
        final meta = raw['metadata'];
        final chains = raw['chains'];
        if (meta is! Map || chains is! List || chains.isEmpty) continue;
        final metaHost = (meta['host'] ?? '').toString().toLowerCase();
        if (metaHost.isEmpty) continue;
        final node = chains.first.toString();
        if (metaHost == target) return node;
        if (fuzzyMatch == null &&
            (target.endsWith('.$metaHost') || metaHost.endsWith('.$target'))) {
          fuzzyMatch = node;
        }
      }
      return fuzzyMatch;
    } catch (_) {
      request?.abort();
      return null;
    }
  }

  static String? _countryCodeFromNodeName(String node) {
    final runes = node.runes.toList();
    for (var i = 0; i + 1 < runes.length; i++) {
      final a = runes[i];
      final b = runes[i + 1];
      if (a >= 0x1F1E6 && a <= 0x1F1FF && b >= 0x1F1E6 && b <= 0x1F1FF) {
        final code = String.fromCharCodes([a - 0x1F1E6 + 65, b - 0x1F1E6 + 65]);
        if (code != 'XX' && code != 'T1') return code;
      }
    }
    final upper = node.toUpperCase();
    const patterns = <(String, String)>[
      ('香港|HONG ?KONG|(?<![A-Z])HK(?![A-Z])', 'HK'),
      ('台湾|台灣|TAIWAN|(?<![A-Z])TW(?![A-Z])', 'TW'),
      ('新加坡|SINGAPORE|(?<![A-Z])SG(?![A-Z])', 'SG'),
      ('日本|JAPAN|TOKYO|OSAKA|(?<![A-Z])JP(?![A-Z])', 'JP'),
      ('韩国|韓國|KOREA|SEOUL|(?<![A-Z])KR(?![A-Z])', 'KR'),
      ('美国|美國|UNITED ?STATES|(?<![A-Z])USA?(?![A-Z])', 'US'),
      (
        '英国|英國|UNITED ?KINGDOM|LONDON|(?<![A-Z])UK(?![A-Z])|(?<![A-Z])GB(?![A-Z])',
        'GB'
      ),
      ('德国|德國|GERMANY|FRANKFURT|(?<![A-Z])DE(?![A-Z])', 'DE'),
      ('荷兰|荷蘭|NETHERLANDS|AMSTERDAM|(?<![A-Z])NL(?![A-Z])', 'NL'),
      ('法国|法國|FRANCE|PARIS|(?<![A-Z])FR(?![A-Z])', 'FR'),
      ('加拿大|CANADA|(?<![A-Z])CA(?![A-Z])', 'CA'),
      ('澳大利亚|澳大利亞|澳洲|AUSTRALIA|SYDNEY|(?<![A-Z])AU(?![A-Z])', 'AU'),
      ('印度|INDIA|(?<![A-Z])IN(?![A-Z])', 'IN'),
      ('土耳其|TURKEY|ISTANBUL|(?<![A-Z])TR(?![A-Z])', 'TR'),
      ('俄罗斯|俄羅斯|RUSSIA|MOSCOW|(?<![A-Z])RU(?![A-Z])', 'RU'),
      ('马来西亚|馬來西亞|MALAYSIA|(?<![A-Z])MY(?![A-Z])', 'MY'),
      ('泰国|泰國|THAILAND|BANGKOK|(?<![A-Z])TH(?![A-Z])', 'TH'),
      ('菲律宾|菲律賓|PHILIPPINES|(?<![A-Z])PH(?![A-Z])', 'PH'),
      ('越南|VIETNAM|(?<![A-Z])VN(?![A-Z])', 'VN'),
      ('印尼|印度尼西亚|INDONESIA|JAKARTA|(?<![A-Z])ID(?![A-Z])', 'ID'),
      ('中国|中國|CHINA|(?<![A-Z])CN(?![A-Z])', 'CN'),
    ];
    for (final (pattern, code) in patterns) {
      if (RegExp(pattern).hasMatch(upper)) return code;
    }
    return null;
  }

  Future<String?> _probeTraceLoc(String traceUrl) async {
    try {
      final text = await _getText(traceUrl, timeout: 4);
      for (final line in text.split('\n')) {
        if (line.startsWith('loc=')) {
          final code = line.substring(4).trim().toUpperCase();
          if (code.length == 2 && code != 'XX' && code != 'T1') return code;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<_CheckResult> _probeItem(
    _ConnectivityItem item, {
    required Future<String?> defaultExitFuture,
    required Future<({String code, String? city})?> domesticExitFuture,
  }) async {
    final watch = Stopwatch()..start();
    HttpClientRequest? request;
    String? headerCountry;
    try {
      final uri = Uri.parse(item.url);
      request = await _client.getUrl(uri).timeout(const Duration(seconds: 6));
      _activeRequests.add(request);
      request.followRedirects = true;
      request.maxRedirects = 3;
      request.headers.set(HttpHeaders.userAgentHeader, _browserUserAgent);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      );
      request.headers.set(
        HttpHeaders.acceptLanguageHeader,
        'zh-CN,zh;q=0.9,en;q=0.8',
      );
      final response =
          await request.close().timeout(const Duration(seconds: 6));
      watch.stop();
      final code = response.statusCode;
      final ms = watch.elapsedMilliseconds;
      final cfMitigated =
          response.headers.value('cf-mitigated')?.toLowerCase() == 'challenge';
      headerCountry = response.headers.value('cf-ipcountry')?.toUpperCase();
      if (headerCountry != null &&
          (headerCountry.length != 2 ||
              headerCountry == 'XX' ||
              headerCountry == 'T1')) {
        headerCountry = null;
      }
      // Query Mihomo's live /connections while the socket is still open so
      // non-Cloudflare sites (e.g. Telegram, YouTube, Gemini) reflect their
      // actual matched outbound node instead of the default ipwho.is exit.
      String? nodeChain;
      if (_proxyPort != null &&
          headerCountry == null &&
          item.traceUrl == null) {
        nodeChain = await _lookupConnectionChain(uri.host);
      }
      String? inlineTraceCountry;
      final isSelfTrace = item.traceUrl != null && item.url == item.traceUrl;
      if (isSelfTrace && code >= 200 && code < 300) {
        try {
          final body = await utf8
              .decodeStream(response)
              .timeout(const Duration(seconds: 2));
          for (final line in body.split('\n')) {
            if (line.startsWith('loc=')) {
              final loc = line.substring(4).trim().toUpperCase();
              if (loc.length == 2 && loc != 'XX' && loc != 'T1') {
                inlineTraceCountry = loc;
              }
              break;
            }
          }
        } catch (_) {}
      } else {
        // Drain promptly without buffering full HTML bodies.
        try {
          await response.drain<void>().timeout(const Duration(seconds: 2));
        } catch (_) {}
      }

      String? countryCode = headerCountry ?? inlineTraceCountry;
      String? regionLabel;
      if (countryCode == null && item.traceUrl != null && !isSelfTrace) {
        countryCode = await _probeTraceLoc(item.traceUrl!);
      }
      if (countryCode == null && nodeChain != null) {
        if (nodeChain.toUpperCase() == 'DIRECT') {
          final domestic = await domesticExitFuture;
          countryCode = domestic?.code;
          regionLabel = domestic?.city;
        } else {
          countryCode = _countryCodeFromNodeName(nodeChain);
        }
      }
      if (countryCode == null) {
        if (item.domestic) {
          final domestic = await domesticExitFuture;
          countryCode = domestic?.code;
          regionLabel = domestic?.city;
        } else {
          countryCode = await defaultExitFuture;
        }
      }

      if (code >= 200 && code < 400) {
        return _CheckResult(
          _CheckStatus.ok,
          ms: ms,
          detail: 'HTTP $code',
          countryCode: countryCode,
          regionLabel: regionLabel,
        );
      }
      if (code == 403 && cfMitigated) {
        return _CheckResult(
          _CheckStatus.limited,
          ms: ms,
          detail: 'CF 验证',
          countryCode: countryCode,
          regionLabel: regionLabel,
        );
      }
      if (code == 403 || code == 401 || code == 429 || code == 451) {
        return _CheckResult(
          _CheckStatus.limited,
          ms: ms,
          detail: 'HTTP $code',
          countryCode: countryCode,
          regionLabel: regionLabel,
        );
      }
      return _CheckResult(
        _CheckStatus.failed,
        ms: ms,
        detail: 'HTTP $code',
        countryCode: countryCode,
        regionLabel: regionLabel,
      );
    } on TimeoutException {
      request?.abort();
      return const _CheckResult(_CheckStatus.failed, detail: '超时');
    } on SocketException {
      request?.abort();
      return const _CheckResult(_CheckStatus.failed, detail: '连接失败');
    } on HandshakeException {
      request?.abort();
      return const _CheckResult(_CheckStatus.failed, detail: 'TLS 失败');
    } catch (_) {
      request?.abort();
      return const _CheckResult(_CheckStatus.failed, detail: '请求异常');
    } finally {
      if (request != null) _activeRequests.remove(request);
    }
  }

  Future<void> _refreshIpInfo({int? generation}) async {
    final ipGen = generation ?? ++_ipGeneration;
    if (mounted && generation == null) {
      setState(() {
        _loadingIp = true;
        _ipError = null;
      });
    }
    try {
      if (generation == null) {
        await _resolveProxyPort();
        if (!mounted || ipGen != _ipGeneration) return;
      }
      final info = await _fetchIpInfo(includeRisk: true);
      if (!mounted || (generation == null && ipGen != _ipGeneration)) return;
      setState(() {
        _ipInfo = info;
        _loadingIp = false;
        _ipError = null;
      });
    } catch (error) {
      if (!mounted || (generation == null && ipGen != _ipGeneration)) return;
      setState(() {
        _loadingIp = false;
        _ipError = '获取失败：$error';
      });
    }
  }

  Future<_IpInfo> _fetchIpInfo({bool includeRisk = true}) async {
    _IpInfo? base;
    try {
      final text = await _getText('https://ipwho.is/', timeout: 6);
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
        final text = await _getText('https://ipinfo.io/json', timeout: 6);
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
      final trace = await _getText('https://www.cloudflare.com/cdn-cgi/trace',
          timeout: 6);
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

    if (!includeRisk) return base;
    return _enrichIpRisk(base);
  }

  Future<_IpInfo> _enrichIpRisk(_IpInfo base) async {
    final encodedIp = Uri.encodeComponent(base.ip);
    int? riskScore;
    bool? pcProxy;
    String? riskType;
    bool? apiProxy;
    bool? apiHosting;
    bool? apiMobile;
    final sources = <String>[];

    final pcFuture = () async {
      try {
        final text = await _getText(
          'https://proxycheck.io/v2/$encodedIp?vpn=1&asn=1&risk=1',
          timeout: 5,
        );
        final map = jsonDecode(text);
        if (map is Map && map['status'] == 'ok') {
          final entry = map[base.ip];
          if (entry is Map) {
            final p = entry['proxy']?.toString().toLowerCase();
            if (p == 'yes') pcProxy = true;
            if (p == 'no') pcProxy = false;
            final t = entry['type']?.toString().trim();
            if (t != null && t.isNotEmpty) riskType = t;
            final r = entry['risk'];
            if (r is num) riskScore = r.toInt().clamp(0, 100);
            sources.add('proxycheck.io');
          }
        }
      } catch (_) {}
    }();

    final ipApiFuture = () async {
      try {
        final text = await _getText(
          'http://ip-api.com/json/$encodedIp?fields=status,mobile,proxy,hosting',
          timeout: 5,
        );
        final map = jsonDecode(text);
        if (map is Map && map['status'] == 'success') {
          if (map['mobile'] is bool) apiMobile = map['mobile'] as bool;
          if (map['proxy'] is bool) apiProxy = map['proxy'] as bool;
          if (map['hosting'] is bool) apiHosting = map['hosting'] as bool;
          sources.add('ip-api.com');
        }
      } catch (_) {}
    }();

    await Future.wait([pcFuture, ipApiFuture]);
    if (sources.isEmpty) return base;

    final mergedProxy = (pcProxy == true || apiProxy == true)
        ? true
        : (pcProxy == false || apiProxy == false ? false : null);
    final mergedHosting =
        apiHosting ?? (riskType?.toLowerCase() == 'hosting' ? true : null);
    return base.withRisk(
      riskScore: riskScore,
      isProxy: mergedProxy,
      isHosting: mergedHosting,
      isMobile: apiMobile,
      riskType: riskType,
      riskSource: sources.join(' + '),
    );
  }

  Future<String> _getText(String url, {int timeout = 6}) async {
    final request = await _client
        .getUrl(Uri.parse(url))
        .timeout(Duration(seconds: timeout));
    _activeRequests.add(request);
    try {
      request.headers
          .set(HttpHeaders.acceptHeader, 'application/json,text/plain');
      final response =
          await request.close().timeout(Duration(seconds: timeout));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}');
      }
      return await utf8
          .decodeStream(response)
          .timeout(Duration(seconds: timeout));
    } catch (_) {
      request.abort();
      rethrow;
    } finally {
      _activeRequests.remove(request);
    }
  }

  Future<void> _toggleSpeedTest() async {
    if (_testingSpeed) {
      _speedGeneration++;
      _abortActiveRequests();
      setState(() {
        _testingSpeed = false;
        _speedPhase = '已取消';
      });
      return;
    }

    final generation = ++_speedGeneration;
    final provider = _provider;
    setState(() {
      _testingSpeed = true;
      _speedPhase = '测延迟中';
      _speedNode = provider.defaultNode;
      _latencyMs = null;
      _jitterMs = null;
      _downloadMbps = 0;
      _uploadMbps = 0;
      _rxBytes = 0;
      _txBytes = 0;
      _speedError = null;
    });

    await _resolveProxyPort();
    if (!mounted || generation != _speedGeneration) return;

    final ipFuture = _refreshIpInfo(generation: generation);

    try {
      void applySpeedHeaders(
        HttpClientRequest request, {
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

      // 1. Latency & jitter (per-sample error tolerance so one blip won't
      // abort the entire speed test).
      final samples = <int>[];
      String? lastSpeedError;
      for (var i = 0; i < 5; i++) {
        if (!mounted || generation != _speedGeneration) return;
        final ts = DateTime.now().microsecondsSinceEpoch;
        final latencyUrl = provider == _SpeedProvider.cloudflare
            ? 'https://speed.cloudflare.com/__down?bytes=1&ts=$ts'
            : 'https://mensura.cdn-apple.com/api/v1/gm/small';
        HttpClientRequest? request;
        final watch = Stopwatch()..start();
        try {
          request = await _client
              .getUrl(Uri.parse(latencyUrl))
              .timeout(const Duration(seconds: 6));
          applySpeedHeaders(request);
          _activeRequests.add(request);
          final response =
              await request.close().timeout(const Duration(seconds: 6));
          watch.stop();
          final status = response.statusCode;
          await response.drain<void>().timeout(const Duration(seconds: 3));
          if (status >= 200 && status < 400) {
            samples.add(watch.elapsedMilliseconds);
          } else {
            lastSpeedError = 'HTTP $status';
          }
        } catch (error) {
          request?.abort();
          lastSpeedError = '$error';
        } finally {
          if (request != null) _activeRequests.remove(request);
        }
      }
      if (!mounted || generation != _speedGeneration) return;
      if (samples.isNotEmpty) {
        samples.sort();
        final median = samples[samples.length ~/ 2];
        var jitter = 0;
        if (samples.length > 1) {
          var diffSum = 0;
          for (var i = 1; i < samples.length; i++) {
            diffSum += (samples[i] - samples[i - 1]).abs();
          }
          jitter = (diffSum / (samples.length - 1)).round();
        }
        setState(() {
          _latencyMs = median;
          _jitterMs = jitter;
          _speedPhase = '下载测速中';
        });
      } else {
        setState(() => _speedPhase = '下载测速中');
      }

      // 2. Download test (up to 6s, 2 concurrent streams)
      final dlWatch = Stopwatch()..start();
      var totalRx = 0;
      Future<void> dlWorker() async {
        while (mounted &&
            generation == _speedGeneration &&
            dlWatch.elapsedMilliseconds < 6500) {
          final ts = DateTime.now().microsecondsSinceEpoch;
          final downloadUrl = provider == _SpeedProvider.cloudflare
              ? 'https://speed.cloudflare.com/__down?bytes=16777216&ts=$ts'
              : 'https://mensura.cdn-apple.com/api/v1/gm/large';
          HttpClientRequest? request;
          try {
            request = await _client
                .getUrl(Uri.parse(downloadUrl))
                .timeout(const Duration(seconds: 6));
            applySpeedHeaders(request);
            _activeRequests.add(request);
            final response =
                await request.close().timeout(const Duration(seconds: 6));
            if (response.statusCode < 200 || response.statusCode >= 300) {
              lastSpeedError = '下载 HTTP ${response.statusCode}';
              await response.drain<void>().timeout(const Duration(seconds: 2));
              break;
            }
            final host = response.headers.host;
            if (host != null && host.isNotEmpty) _speedNode = host;
            await for (final chunk in response) {
              if (!mounted || generation != _speedGeneration) return;
              totalRx += chunk.length;
              final secs = math.max(0.15, dlWatch.elapsedMilliseconds / 1000);
              setState(() {
                _rxBytes = totalRx;
                _downloadMbps = (totalRx * 8) / secs / 1e6;
              });
              if (dlWatch.elapsedMilliseconds >= 6500) {
                request.abort();
                return;
              }
            }
          } catch (error) {
            if (!mounted || generation != _speedGeneration) return;
            lastSpeedError = '$error';
            break;
          } finally {
            if (request != null) _activeRequests.remove(request);
          }
        }
      }

      await Future.wait([dlWorker(), dlWorker()]);
      if (!mounted || generation != _speedGeneration) return;

      // 3. Upload test (Cloudflare POST endpoint; Apple skips if unsupported)
      String? uploadError;
      if (provider == _SpeedProvider.cloudflare) {
        setState(() => _speedPhase = '上传测速中');
        final rng = math.Random(42);
        final warmupPayload = Uint8List.fromList(
            List<int>.generate(256 * 1024, (_) => rng.nextInt(256)));
        final mainPayload = Uint8List.fromList(
            List<int>.generate(1024 * 1024, (_) => rng.nextInt(256)));
        final ulWatch = Stopwatch()..start();
        var totalTx = 0;
        Future<void> ulWorker(int workerIndex) async {
          var sentOnce = false;
          while (mounted &&
              generation == _speedGeneration &&
              ulWatch.elapsedMilliseconds < 6000) {
            final payload =
                !sentOnce && workerIndex == 0 ? warmupPayload : mainPayload;
            final ts = DateTime.now().microsecondsSinceEpoch;
            HttpClientRequest? request;
            try {
              request = await _client
                  .postUrl(
                    Uri.parse('https://speed.cloudflare.com/__up?ts=$ts'),
                  )
                  .timeout(const Duration(seconds: 6));
              applySpeedHeaders(request, isUpload: true);
              _activeRequests.add(request);
              request.headers.contentType = ContentType.binary;
              request.contentLength = payload.length;
              request.add(payload);
              final response =
                  await request.close().timeout(const Duration(seconds: 10));
              final status = response.statusCode;
              await response.drain<void>().timeout(const Duration(seconds: 3));
              if (!mounted || generation != _speedGeneration) return;
              if (status < 200 || status >= 300) {
                uploadError = '上传 HTTP $status';
                lastSpeedError = uploadError;
                break;
              }
              sentOnce = true;
              totalTx += payload.length;
              final secs = math.max(0.15, ulWatch.elapsedMilliseconds / 1000);
              setState(() {
                _txBytes = totalTx;
                _uploadMbps = (totalTx * 8) / secs / 1e6;
              });
            } catch (error) {
              request?.abort();
              if (!mounted || generation != _speedGeneration) return;
              uploadError ??= '上传失败：$error';
              lastSpeedError = uploadError;
              break;
            } finally {
              if (request != null) _activeRequests.remove(request);
            }
          }
        }

        await Future.wait([ulWorker(0), ulWorker(1)]);
      }

      await ipFuture;
      if (!mounted || generation != _speedGeneration) return;

      if (samples.isEmpty && totalRx == 0 && _txBytes == 0) {
        throw HttpException(lastSpeedError ?? '测速请求全部失败');
      }

      final record = _SpeedRecord(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        provider: provider.label,
        node: _speedNode,
        latencyMs: _latencyMs,
        jitterMs: _jitterMs,
        downloadMbps: _downloadMbps,
        uploadMbps: _uploadMbps,
        rxBytes: _rxBytes,
        txBytes: _txBytes,
        ip: _ipInfo?.ip,
        location: _ipInfo?.locationLabel,
      );
      final nextHistory = [record, ..._history].take(30).toList();
      setState(() {
        _testingSpeed = false;
        _speedPhase = '已完成';
        _speedError = provider == _SpeedProvider.cloudflare && _txBytes == 0
            ? uploadError
            : null;
        _history = nextHistory;
      });
      await _saveHistory(nextHistory);
    } catch (error) {
      if (!mounted || generation != _speedGeneration) return;
      setState(() {
        _testingSpeed = false;
        _speedPhase = '失败';
        _speedError = '$error';
      });
    }
  }

  Future<void> _showHistory() async {
    await showSettingsSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setModalState) => SettingsSheetContent(
          title: const Text('测速历史'),
          content: _history.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '暂无测速记录',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _history.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _HistoryRow(record: _history[i]),
                    ],
                  ],
                ),
          actions: [
            if (_history.isNotEmpty)
              TextButton(
                onPressed: () async {
                  setState(() => _history = const []);
                  setModalState(() {});
                  await _saveHistory(const []);
                  if (sheetContext.mounted) {
                    showTopSnackBar(
                      sheetContext,
                      const SnackBar(content: Text('已清空测速历史')),
                    );
                  }
                },
                child: const Text('清空'),
              ),
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  void _selectTab(_NetworkTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _scrollOffset = 0;
    });
    if (tab == _NetworkTab.ip &&
        (_ipInfo == null || !_ipInfo!.hasRisk) &&
        !_loadingIp) {
      unawaited(_refreshIpInfo());
    }
  }

  @override
  Widget build(BuildContext context) {
    final standard = InterfaceTheme.isStandard(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final glass = !standard &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
    final horizontal = MediaQuery.sizeOf(context).width < 380 ? 12.0 : 16.0;
    final systemTop = MediaQuery.paddingOf(context).top;
    const headerBarHeight = 52.0;
    const tabBarOuterHeight = 66.0;
    final noticeHeight = _proxyActive ? 0.0 : 42.0;
    final contentTopInset =
        systemTop + headerBarHeight + tabBarOuterHeight + noticeHeight;
    final collapse = (_scrollOffset / 24.0).clamp(0.0, 1.0);
    final surface = theme.scaffoldBackgroundColor;

    final actionButton = switch (_tab) {
      _NetworkTab.speed => IconButton(
          tooltip: '测速历史',
          onPressed: _showHistory,
          icon: const Icon(Icons.history_rounded),
        ),
      _NetworkTab.connectivity => IconButton(
          tooltip: _checkingAll ? '停止测试' : '开始测试',
          onPressed: _runAllConnectivity,
          icon: Icon(
            _checkingAll
                ? Icons.stop_circle_outlined
                : Icons.play_circle_outline_rounded,
          ),
        ),
      _NetworkTab.ip => IconButton(
          tooltip: '重新检测',
          onPressed: _loadingIp ? null : () => _refreshIpInfo(),
          icon: const Icon(Icons.refresh_rounded),
        ),
    };

    final headerContent = SafeArea(
      bottom: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: headerBarHeight,
            child: Row(
              children: [
                const SizedBox(width: 4),
                const BackButton(),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '网络测试',
                    style: TextStyle(
                      fontFamily: theme.textTheme.titleMedium?.fontFamily,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                actionButton,
                const SizedBox(width: 4),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 6, horizontal, 10),
            child: _NetworkTabBar(
              current: _tab,
              onChanged: _selectTab,
            ),
          ),
          if (!_proxyActive)
            Padding(
              padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 8),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: .45),
                  borderRadius: BorderRadius.circular(standard ? 8 : 12),
                ),
                child: Text(
                  '当前未启动代理，测试将直接走本地网络。',
                  style: TextStyle(fontSize: 12, color: colors.primary),
                ),
              ),
            ),
        ],
      ),
    );

    final headerBg = glass
        ? surface.withValues(alpha: (dark ? .44 : .28) * collapse)
        : Color.lerp(surface, colors.surfaceContainer, collapse)!;
    final headerBox = DecoratedBox(
      decoration: BoxDecoration(
        color: headerBg,
        border: Border(
          bottom: BorderSide(
            color: colors.outlineVariant.withValues(alpha: .45 * collapse),
          ),
        ),
      ),
      child: headerContent,
    );

    return Scaffold(
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical &&
                  notification.depth == 0) {
                final next = notification.metrics.pixels.clamp(0.0, 24.0);
                if ((next - _scrollOffset).abs() > .5) {
                  setState(() => _scrollOffset = next);
                }
              }
              return false;
            },
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: switch (_tab) {
                _NetworkTab.connectivity =>
                  _buildConnectivity(horizontal, contentTopInset),
                _NetworkTab.speed => _buildSpeed(horizontal, contentTopInset),
                _NetworkTab.ip => _buildIp(horizontal, contentTopInset),
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: glass && collapse > 0
                ? ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                        sigmaX: 5 * collapse,
                        sigmaY: 5 * collapse,
                      ),
                      child: headerBox,
                    ),
                  )
                : headerBox,
          ),
        ],
      ),
    );
  }

  Widget _buildConnectivity(double horizontal, double topInset) {
    final bottom = MediaQuery.paddingOf(context).bottom + 18;
    return ListView(
      key: const ValueKey('nettest-list-connectivity'),
      padding:
          EdgeInsets.fromLTRB(horizontal, topInset + 4, horizontal, bottom),
      children: [
        for (var g = 0; g < _connectivityGroups.length; g++) ...[
          if (g > 0) const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    _connectivityGroups[g].title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                for (var i = 0; i < _connectivityGroups[g].items.length; i++)
                  _ConnectivityRow(
                    item: _connectivityGroups[g].items[i],
                    result: _results[_connectivityGroups[g].items[i].id],
                    onTap: () =>
                        _runSingleConnectivity(_connectivityGroups[g].items[i]),
                  ),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSpeed(double horizontal, double topInset) {
    final colors = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom + 18;
    final bigValue = _testingSpeed
        ? (_speedPhase == '上传测速中'
            ? _uploadMbps.toStringAsFixed(1)
            : _speedPhase == '下载测速中'
                ? _downloadMbps.toStringAsFixed(1)
                : _latencyMs != null
                    ? '$_latencyMs ms'
                    : '…')
        : _speedPhase == '已完成'
            ? _downloadMbps.toStringAsFixed(1)
            : _speedPhase;
    final bigUnit =
        (_testingSpeed && (_speedPhase == '下载测速中' || _speedPhase == '上传测速中')) ||
                (!_testingSpeed && _speedPhase == '已完成')
            ? 'Mbps'
            : '';

    return ListView(
      key: const ValueKey('nettest-list-speed'),
      padding:
          EdgeInsets.fromLTRB(horizontal, topInset + 4, horizontal, bottom),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            _provider == _SpeedProvider.apple
                ? '测速经过当前流量：Apple 端点测延迟与下载（上传暂不提供）。'
                : '测速经过当前流量：先测延迟，再测试下载与上传。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '延迟 ${_latencyMs == null ? '—' : '${_latencyMs}ms'} · '
                        '下载 ${_downloadMbps.toStringAsFixed(1)} · '
                        '上传 ${_uploadMbps.toStringAsFixed(1)}',
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    PopupMenuButton<_SpeedProvider>(
                      enabled: !_testingSpeed,
                      initialValue: _provider,
                      onSelected: (value) {
                        setState(() {
                          _provider = value;
                          _speedNode = value.defaultNode;
                        });
                      },
                      itemBuilder: (_) => [
                        for (final p in _SpeedProvider.values)
                          PopupMenuItem(
                            value: p,
                            child: Row(
                              children: [
                                Expanded(child: Text(p.label)),
                                if (p == _provider)
                                  Icon(Icons.check_rounded,
                                      size: 18, color: colors.primary),
                              ],
                            ),
                          ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: pulseGlassFill(context),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _provider.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colors.primary,
                              ),
                            ),
                            Icon(Icons.arrow_drop_down_rounded,
                                size: 18, color: colors.primary),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      bigValue,
                      style: TextStyle(
                        fontSize: 38,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        color: _speedPhase == '待测'
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                      ),
                    ),
                    if (bigUnit.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        bigUnit,
                        style: TextStyle(
                          fontSize: 15,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                if (_speedError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _speedError!,
                    style: TextStyle(fontSize: 12, color: colors.error),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_latencyMs ?? '—'}ms  '
                        '${_downloadMbps.toStringAsFixed(1)} Mbps ↓  '
                        '${_uploadMbps.toStringAsFixed(1)} Mbps ↑',
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: _toggleSpeedTest,
                      icon: Icon(
                        _testingSpeed
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
                      label: Text(_testingSpeed ? '停止' : '开始'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _InfoBlock(label: '测速节点', value: _speedNode),
                const SizedBox(height: 14),
                _InfoBlock(
                  label: '出口地区',
                  value: _ipInfo?.locationLabel ?? '待获取',
                ),
                const SizedBox(height: 14),
                _InfoBlock(label: '出口 IP', value: _ipInfo?.ip ?? '待获取'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Text('抖动', style: Theme.of(context).textTheme.bodyMedium),
                    const Spacer(),
                    Text(
                      _jitterMs == null ? '— ms' : '$_jitterMs ms',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('流量', style: Theme.of(context).textTheme.bodyMedium),
                    const Spacer(),
                    Text(
                      '${_formatBytes(_rxBytes)} ↓ / ${_formatBytes(_txBytes)} ↑',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIp(double horizontal, double topInset) {
    final colors = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom + 18;
    final info = _ipInfo;
    return ListView(
      key: const ValueKey('nettest-list-ip'),
      padding:
          EdgeInsets.fromLTRB(horizontal, topInset + 4, horizontal, bottom),
      children: [
        if (_loadingIp && info == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_ipError != null && info == null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    _ipError!,
                    style: TextStyle(color: colors.error),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => _refreshIpInfo(),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          )
        else if (info != null) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: info.ip));
                showTopSnackBar(
                  context,
                  const SnackBar(content: Text('已复制出口 IP')),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '出口信息',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _InfoBlock(label: '出口 IP（点击复制）', value: info.ip),
                    const SizedBox(height: 14),
                    _InfoBlock(label: '地区', value: info.locationLabel),
                    if (info.timezone != null && info.timezone!.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _InfoBlock(label: '时区', value: info.timezone!),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '质量与风险',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _InfoBlock(
                    label: '风险评分（0–100，越低越纯净）',
                    value: info.riskScore == null
                        ? '未知'
                        : '${info.riskScore} · ${info.riskScore! <= 25 ? '极低风险' : info.riskScore! <= 50 ? '低风险' : info.riskScore! <= 75 ? '中等风险' : '高风险'}',
                    valueColor: info.riskScore == null
                        ? colors.onSurfaceVariant
                        : info.riskScore! <= 25
                            ? proxyLowLatencyGreen
                            : info.riskScore! <= 75
                                ? const Color(0xFFD9822B)
                                : colors.error,
                  ),
                  const SizedBox(height: 14),
                  _InfoBlock(label: '网络类型', value: info.networkTypeLabel),
                  const SizedBox(height: 14),
                  _InfoBlock(
                    label: '代理 / VPN 标记',
                    value: info.proxyFlagLabel,
                    valueColor: info.isProxy == null
                        ? colors.onSurfaceVariant
                        : info.isProxy!
                            ? const Color(0xFFD9822B)
                            : proxyLowLatencyGreen,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '网络归属',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _InfoBlock(label: '运营商 (ISP)', value: info.isp ?? '未知'),
                  const SizedBox(height: 14),
                  _InfoBlock(label: '组织', value: info.org ?? '未知'),
                  const SizedBox(height: 14),
                  _InfoBlock(label: 'ASN', value: info.asn ?? '未知'),
                  if (info.type != null && info.type!.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _InfoBlock(label: '地址类型', value: info.type!),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '数据来源：${info.sourceLabel}，仅供参考。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}

class _NetworkTabBar extends StatelessWidget {
  const _NetworkTabBar({required this.current, required this.onChanged});

  final _NetworkTab current;
  final ValueChanged<_NetworkTab> onChanged;

  static const _labels = ['连通性', '网速', 'IP 质量'];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final standard = InterfaceTheme.isStandard(context);
    final glass = !standard &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);

    if (standard) {
      return SegmentedButton<_NetworkTab>(
        segments: const [
          ButtonSegment(value: _NetworkTab.connectivity, label: Text('连通性')),
          ButtonSegment(value: _NetworkTab.speed, label: Text('网速')),
          ButtonSegment(value: _NetworkTab.ip, label: Text('IP 质量')),
        ],
        selected: {current},
        expandedInsets: EdgeInsets.zero,
        onSelectionChanged: (values) => onChanged(values.first),
      );
    }

    final index = _NetworkTab.values.indexOf(current);
    final radius = BorderRadius.circular(11);
    return Material(
      color: glass ? pulseGlassFill(context) : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colors.outlineVariant
              .withValues(alpha: glass ? (dark ? .7 : .85) : 1),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(builder: (context, constraints) {
          const gap = 4.0;
          final cellWidth = (constraints.maxWidth - gap * 2) / 3;
          final slotStep = cellWidth + gap;
          final duration = MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200);
          return Stack(
            children: [
              if (glass)
                AnimatedPositioned(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  left: index * slotStep,
                  width: cellWidth,
                  top: 0,
                  bottom: 0,
                  child: const IgnorePointer(
                    child: GlassSurface(
                      selected: true,
                      showShadow: false,
                      radius: 11,
                      child: SizedBox.expand(),
                    ),
                  ),
                ),
              Row(
                children: [
                  for (var i = 0; i < _NetworkTab.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: gap),
                    Expanded(
                      child: Material(
                        elevation: 0,
                        color: !glass && index == i
                            ? pulseGlassFill(context)
                            : Colors.transparent,
                        borderRadius: radius,
                        child: InkWell(
                          borderRadius: radius,
                          onTap: () => onChanged(_NetworkTab.values[i]),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 40),
                            child: Center(
                              child: Text(
                                _labels[i],
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: index == i
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: index == i
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _ConnectivityRow extends StatelessWidget {
  const _ConnectivityRow({
    required this.item,
    required this.result,
    required this.onTap,
  });

  final _ConnectivityItem item;
  final _CheckResult? result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = result?.status ?? _CheckStatus.idle;
    Widget trailing;
    final countryText = _countryLabel(
      result?.countryCode,
      regionLabel: result?.regionLabel,
    );
    switch (status) {
      case _CheckStatus.idle:
        trailing = Text('待测',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant));
      case _CheckStatus.testing:
        trailing = const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case _CheckStatus.ok:
      case _CheckStatus.limited:
      case _CheckStatus.failed:
        final statusText = status == _CheckStatus.ok
            ? (result?.ms == null ? '可用' : '${result!.ms}ms')
            : (result?.detail ??
                (status == _CheckStatus.limited ? '受限' : '失败'));
        final statusColor = status == _CheckStatus.ok
            ? colors.primary
            : status == _CheckStatus.limited
                ? const Color(0xFFB78018)
                : colors.error;
        trailing = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (countryText.isNotEmpty)
              Text(
                countryText,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: colors.onSurfaceVariant,
                ),
              ),
            Text(
              statusText,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: statusColor,
              ),
            ),
          ],
        );
    }

    return InkWell(
      onTap: status == _CheckStatus.testing ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            NetworkServiceIcon(id: item.id, size: 24),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                item.name,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({
    required this.label,
    required this.value,
    this.valueColor,
  });
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            color: valueColor ?? colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.record});
  final _SpeedRecord record;

  @override
  Widget build(BuildContext context) {
    final time = DateTime.fromMillisecondsSinceEpoch(record.timestampMs);
    String two(int n) => n.toString().padLeft(2, '0');
    final label =
        '${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${record.provider} · $label',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  record.location ?? record.node,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${record.downloadMbps.toStringAsFixed(1)}↓  ${record.uploadMbps.toStringAsFixed(1)}↑',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
