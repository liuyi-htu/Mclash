import '../shared/outbound_route.dart';
import '../shared/interface_strings.dart';
import '../shared/single_page_config.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_connection_settings.dart';
import '../services/native_proxy_service.dart';
import '../shared/app_appearance.dart';
import '../shared/glass_style.dart';
import '../shared/settings_sheet.dart';
import '../shared/top_notice.dart';
import 'network_test_icons.dart';

import '../shared/mclash_refresh_indicator.dart';

part 'network_speed_test.dart';

const _browserUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

class NetworkTestPage extends StatefulWidget {
  const NetworkTestPage({
    super.key,
    this.proxyRunning = false,
    this.speedTest,
    this.sharedExits,
  });

  final bool proxyRunning;
  final NetworkSpeedTestController? speedTest;
  final SharedExitController? sharedExits;

  @override
  State<NetworkTestPage> createState() => _NetworkTestPageState();
}

enum _NetworkTab { connectivity, speed, ip }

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

String _countryLabel(BuildContext context, String? countryCode,
    {String? regionLabel}) {
  final code = (countryCode ?? '').trim().toUpperCase();
  if (code.length != 2) return '';
  final flag = _flagEmoji(code);
  final city = regionLabel?.trim();
  if (city != null && city.isNotEmpty) return '$flag ${context.tr(city)}';
  final name = _countryNamesZh[code] ?? code;
  return '$flag ${context.tr(name)}';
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

  String get locationLabel => localizedLocation();

  String localizedLocation({bool english = false, bool showFlag = true}) {
    final c = (country ?? '').trim();
    final ct = (city ?? '').trim();
    final parts = <String>[
      if (c.isNotEmpty)
        english
            ? (c == '中国' ? 'China' : c)
            : _countryNamesZh[countryCode?.toUpperCase()] ?? c,
      if (ct.isNotEmpty && ct.toLowerCase() != c.toLowerCase()) ct,
    ];
    if (parts.isEmpty) return region?.isNotEmpty == true ? region! : '未知';
    return '${!showFlag || flag.isEmpty ? '' : '$flag '}${parts.join(' ')}';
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
  OutboundRoute _route = const OutboundRoute.blocked();
  late OutboundClient _client = _createTestClient(_route);
  Future<void>? _resolvingRoute;
  final HttpClient _controllerClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = (_) => 'DIRECT';
  CoreConnectionSettings? get _runningConnection => _route.connection;
  int? get _proxyPort => _runningConnection?.mixedPort;
  bool get _proxyActive => _route.active;
  bool _disposed = false;
  _NetworkTab _tab = _NetworkTab.connectivity;
  double _scrollOffset = 0;

  // Connectivity state
  final Map<String, _CheckResult> _results = {};
  bool _checkingAll = false;
  int _checkGeneration = 0;

  // IP state
  _IpInfo? _ipInfo;
  bool _loadingIp = false;
  SinglePageExitInfo? _domesticExit;
  SinglePageExitInfo? _generalExit;
  final _revealedExitSlots = <String>{};
  HttpClient? _exitLookupClient;
  int _exitLookupGeneration = 0;
  String? _ipError;
  int _ipGeneration = 0;

  final List<OutboundRequest> _activeRequests = [];
  late final _ownsSpeedTest = widget.speedTest == null;
  late final _speed = widget.speedTest ??
      NetworkSpeedTestController(NativeProxyService.instance);

  Future<void> _resolveProxyPort() => _resolvingRoute ??=
      _updateRoute().whenComplete(() => _resolvingRoute = null);

  Future<void> _updateRoute() async {
    final proxy = await OutboundRoute.resolve(NativeProxyService.instance);
    if (_disposed || !mounted) return;
    final port = proxy.connection?.mixedPort;
    if (_proxyPort == port && _proxyActive == proxy.active) {
      _route = proxy;
      return;
    }
    final previous = _client;
    setState(() {
      _route = proxy;
      _ipInfo = null;
      _client = _createTestClient(proxy);
    });
    previous.close(force: true);
  }

  void _onSpeedChanged() {
    if (mounted && _tab == _NetworkTab.speed) setState(() {});
  }

  void _onSharedExitsChanged() => _syncFromSharedExits();

  void _syncFromSharedExits({bool notify = true}) {
    final shared = widget.sharedExits;
    if (shared == null) return;
    final routeKey = _route.exitCacheKey;
    final matches = routeKey == null
        ? (shared.hasExits &&
            (widget.proxyRunning
                ? (shared.routeKey?.startsWith('proxy:') ?? false)
                : shared.routeKey == 'direct'))
        : shared.matchesRoute(routeKey);
    if (matches) {
      final domesticChanged = _domesticExit?.ip != shared.domestic?.ip;
      final generalChanged = _generalExit?.ip != shared.general?.ip;
      void apply() {
        _domesticExit = shared.domestic;
        _generalExit = shared.general;
        if (domesticChanged) _revealedExitSlots.remove('domestic');
        if (generalChanged) _revealedExitSlots.remove('general');
      }

      if (notify && mounted) {
        setState(apply);
      } else {
        apply();
      }
    } else if (!shared.hasExits && !shared.refreshing) {
      if (_domesticExit != null || _generalExit != null) {
        void clearLocal() {
          _domesticExit = null;
          _generalExit = null;
          _revealedExitSlots.clear();
        }

        if (notify && mounted) {
          setState(clearLocal);
        } else {
          clearLocal();
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _speed.addListener(_onSpeedChanged);
    widget.sharedExits?.addListener(_onSharedExitsChanged);
    _syncFromSharedExits(notify: false);
    unawaited(_resolveProxyPort());
  }

  @override
  void didUpdateWidget(covariant NetworkTestPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sharedExits != widget.sharedExits) {
      oldWidget.sharedExits?.removeListener(_onSharedExitsChanged);
      widget.sharedExits?.addListener(_onSharedExitsChanged);
      _syncFromSharedExits();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _checkGeneration++;
    _ipGeneration++;
    _exitLookupGeneration++;
    _speed.removeListener(_onSpeedChanged);
    widget.sharedExits?.removeListener(_onSharedExitsChanged);
    if (_ownsSpeedTest) {
      _speed.dispose();
    } else {
      _speed._leaveForeground();
    }
    _abortActiveRequests();
    _client.close(force: true);
    if (_exitLookupClient != null) {
      _exitLookupClient!.close(force: true);
      _exitLookupClient = null;
      widget.sharedExits?.setRefreshing(false);
    }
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
      final info = await _lookupDomesticExitInfo(
        (url, {required timeout}) => _getText(url, timeout: timeout),
      );
      final code = info?.countryCode?.trim().toUpperCase();
      if (code != null && code.length == 2) {
        final city = code == 'CN' ? (info?.city ?? info?.region) : null;
        return (code: code, city: city);
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _lookupConnectionChain(String host) async {
    final connection = _runningConnection;
    if (connection == null) return null;
    final path = await _lookupConnectionPath(
      _controllerClient,
      connection,
      host: host,
    );
    return path?.firstOrNull;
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
    OutboundRequest? request;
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

  Future<void> _refreshIpInfo() async {
    final ipGen = ++_ipGeneration;
    bool isCurrent() => mounted && ipGen == _ipGeneration;
    setState(() {
      _loadingIp = true;
      _ipError = null;
    });
    try {
      await _resolveProxyPort();
      if (!isCurrent()) return;
      final info = await _fetchIpInfo();
      if (!isCurrent()) return;
      setState(() {
        _ipInfo = info;
        _loadingIp = false;
        _ipError = null;
      });
    } catch (error) {
      if (!isCurrent()) return;
      setState(() {
        _loadingIp = false;
        _ipError = '获取失败：$error';
      });
    }
  }

  Future<_IpInfo> _fetchIpInfo({bool includeRisk = true}) async {
    final base = await _lookupExitInfo(_getText);
    return includeRisk ? _enrichIpRisk(base) : base;
  }

  Future<String> _getText(String url, {int timeout = 6}) =>
      _readNetworkText(_client, url,
          timeout: timeout, activeRequests: _activeRequests);

  Future<_IpInfo> _enrichIpRisk(_IpInfo base) async {
    final encodedIp = Uri.encodeComponent(base.ip);
    int? riskScore;
    bool? pcProxy;
    String? riskType;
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
        }
      }
    } catch (_) {}
    if (riskScore == null && pcProxy == null && riskType == null) return base;
    return base.withRisk(
      riskScore: riskScore,
      isProxy: pcProxy,
      isHosting: riskType?.toLowerCase() == 'hosting' ? true : null,
      riskType: riskType,
      riskSource: 'proxycheck.io',
    );
  }

  Future<void> _showHistory() async {
    await showSettingsSheet<void>(
      context: context,
      builder: (sheetContext) => ListenableBuilder(
        listenable: _speed,
        builder: (context, _) => SettingsSheetContent(
          title: const UiText('测速历史'),
          content: _speed._history.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: UiText(
                      '暂无测速记录',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _speed._history.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _HistoryRow(record: _speed._history[i]),
                    ],
                  ],
                ),
          actions: [
            if (_speed._history.isNotEmpty)
              TextButton(
                onPressed: () async {
                  await _speed._clearHistory();
                  if (sheetContext.mounted) {
                    showTopSnackBar(
                      sheetContext,
                      const SnackBar(content: UiText('已清空测速历史')),
                    );
                  }
                },
                child: const UiText('清空'),
              ),
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const UiText('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadSpeedExits({bool force = false}) async {
    final generation = ++_exitLookupGeneration;
    if (_exitLookupClient != null) {
      _exitLookupClient!.close(force: true);
      _exitLookupClient = null;
      widget.sharedExits?.setRefreshing(false);
    }
    final shared = widget.sharedExits;
    await _resolveProxyPort();
    if (!mounted || generation != _exitLookupGeneration) return;
    final routeKey = _route.exitCacheKey;
    if (!force && shared != null && routeKey != null) {
      bool hasUsableSharedExits() =>
          shared.matchesRoute(routeKey) &&
          (shared.cardDelayApplied || !shared.canDelegateRefresh(routeKey));
      if (hasUsableSharedExits()) {
        _syncFromSharedExits();
        return;
      }
      if (shared.refreshing && shared.canDelegateRefresh(routeKey)) {
        await shared.waitForRefresh();
        if (!mounted || generation != _exitLookupGeneration) return;
        if (hasUsableSharedExits()) {
          _syncFromSharedExits();
          return;
        }
      }
    }

    if (shared != null &&
        routeKey != null &&
        shared.canDelegateRefresh(routeKey)) {
      setState(() {
        if (force) {
          _domesticExit = null;
          _generalExit = null;
        }
        _revealedExitSlots.clear();
      });
      final handled = await shared.refresh(routeKey: routeKey, clear: force);
      if (!mounted || generation != _exitLookupGeneration) return;
      if (handled) {
        _syncFromSharedExits();
        return;
      }
    }

    late final OutboundClient client;
    final raw = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _exitLookupClient = raw;
    setState(() {
      _domesticExit = null;
      _generalExit = null;
      _revealedExitSlots.clear();
    });
    if (shared != null) {
      if (force) shared.clear();
      shared.setRefreshing(true);
    }
    Future<SinglePageExitInfo?> domestic() async {
      try {
        var latencyMs = 0;
        final info = await _lookupDomesticExitInfo(
          (url, {required timeout}) async {
            final watch = Stopwatch()..start();
            final body = await _readNetworkText(client, url, timeout: timeout);
            latencyMs = watch.elapsedMilliseconds;
            return body;
          },
        );
        return info == null ? null : _toSinglePageExit(info, latencyMs);
      } catch (_) {
        return null;
      }
    }

    try {
      // The domestic and general probes both follow the active routing rules.
      client = _route.bind(raw);
      SinglePageExitInfo? nextDomestic;
      SinglePageExitInfo? nextGeneral;
      var generalLatencyMs = 0;
      await Future.wait([
        domestic().then((result) {
          nextDomestic = result;
          if (mounted && _exitLookupClient == raw) {
            setState(() => _domesticExit = result);
          }
        }),
        _lookupExitInfo((url, {required timeout}) async {
          final watch = Stopwatch()..start();
          final body = await _readNetworkText(client, url, timeout: timeout);
          generalLatencyMs = watch.elapsedMilliseconds;
          return body;
        }).then<void>((info) {
          final exit = _toSinglePageExit(info, generalLatencyMs);
          if (exit != null) {
            nextGeneral = exit;
            if (mounted && _exitLookupClient == raw) {
              setState(() => _generalExit = exit);
            }
          }
        }, onError: (Object _) {}),
      ]);
      if (mounted && _exitLookupClient == raw && shared != null) {
        if (routeKey != null) {
          shared.update(
            domestic: nextDomestic,
            general: nextGeneral,
            routeKey: routeKey,
            cardDelayApplied: false,
            refreshing: false,
          );
        } else {
          shared.setRefreshing(false);
        }
      }
    } finally {
      raw.close(force: true);
      if (_exitLookupClient == raw) {
        _exitLookupClient = null;
        shared?.setRefreshing(false);
      }
    }
  }

  Future<void> _refreshCurrentTab() async {
    switch (_tab) {
      case _NetworkTab.connectivity:
        _checkGeneration++;
        _abortActiveRequests();
        setState(() {
          _checkingAll = false;
          _results.clear();
          _scrollOffset = 0;
        });
      case _NetworkTab.speed:
        _speed._leaveForeground();
        setState(() {
          _speed._resetSpeedResults();
          _speed._speedPhase = '待测';
          _scrollOffset = 0;
        });
        await _loadSpeedExits(force: true);
      case _NetworkTab.ip:
        setState(() => _ipInfo = null);
        await _refreshIpInfo();
    }
  }

  void _selectTab(_NetworkTab tab) {
    if (_tab == tab) return;
    if (_tab == _NetworkTab.speed) {
      _speed._leaveForeground();
      _exitLookupGeneration++;
      if (_exitLookupClient != null) {
        _exitLookupClient!.close(force: true);
        _exitLookupClient = null;
        widget.sharedExits?.setRefreshing(false);
      }
    }
    setState(() {
      _tab = tab;
      _scrollOffset = 0;
    });
    if (tab == _NetworkTab.speed) unawaited(_loadSpeedExits());
    if (tab == _NetworkTab.ip &&
        (_ipInfo == null || !_ipInfo!.hasRisk) &&
        !_loadingIp) {
      unawaited(_refreshIpInfo());
    }
  }

  void _handleHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 180) return;
    final forward =
        (velocity < 0) == (Directionality.of(context) == TextDirection.ltr);
    final nextIndex = _NetworkTab.values.indexOf(_tab) + (forward ? 1 : -1);
    if (nextIndex >= 0 && nextIndex < _NetworkTab.values.length) {
      _selectTab(_NetworkTab.values[nextIndex]);
    }
  }

  Future<void> _selectSpeedProvider(_SpeedProvider provider) async {
    if (provider != _SpeedProvider.custom) {
      _speed._setProvider(provider);
      return;
    }

    final form = GlobalKey<FormState>();
    var address = _speed._customDownload?.toString() ?? '';
    final uri = await showSettingsSheet<Uri>(
      context: context,
      builder: (sheetContext) {
        void submit() {
          if (form.currentState?.validate() != true) return;
          Navigator.of(sheetContext).pop(_parseSpeedDownloadUri(address));
        }

        return SettingsSheetContent(
          title: const UiText('自定义下载链接'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: address,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: sheetContext.tr('下载链接'),
                hintText: 'https://',
                helperText: sheetContext.tr('使用可直接下载的 HTTP 或 HTTPS 链接'),
              ),
              onChanged: (value) => address = value,
              onFieldSubmitted: (_) => submit(),
              validator: (value) => _parseSpeedDownloadUri(value ?? '') == null
                  ? '请输入有效的 HTTP 或 HTTPS 下载链接'
                  : null,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const UiText('取消'),
            ),
            FilledButton(onPressed: submit, child: const UiText('使用链接')),
          ],
        );
      },
    );
    if (mounted && uri != null) {
      _speed._setProvider(provider, customDownload: uri);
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
          tooltip: context.tr('测速历史'),
          onPressed: _showHistory,
          icon: const Icon(Icons.history_rounded),
        ),
      _NetworkTab.connectivity => IconButton(
          tooltip: context.tr(_checkingAll ? '停止测试' : '开始测试'),
          onPressed: _runAllConnectivity,
          icon: Icon(
            _checkingAll
                ? Icons.stop_circle_outlined
                : Icons.play_circle_outline_rounded,
          ),
        ),
      _NetworkTab.ip => IconButton(
          tooltip: context.tr('重新检测'),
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
                  child: UiText(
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
                child: UiText(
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
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: _handleHorizontalSwipe,
            child: MclashRefreshIndicator(
              edgeOffset: contentTopInset,
              onRefresh: _refreshCurrentTab,
              child: NotificationListener<ScrollNotification>(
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
                    _NetworkTab.speed =>
                      _buildSpeed(horizontal, contentTopInset),
                    _NetworkTab.ip => _buildIp(horizontal, contentTopInset),
                  },
                ),
              ),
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
      physics: const AlwaysScrollableScrollPhysics(),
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
                  child: UiText(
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final standard = InterfaceTheme.isStandard(context);
    final glass = !standard &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
    final border = colors.outlineVariant;
    final rounding = BorderRadius.circular(standard ? 20 : 24);
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final exits = <(String, SinglePageExitInfo)>[
      if (_domesticExit case final domestic?) ('domestic', domestic),
      if (_generalExit case final general?) ('general', general),
    ];
    final actionLabel = _speed._testingSpeed ? '停止测速' : '开始测速';
    final transferredBytes = _speed._rxBytes + _speed._txBytes;
    final downloadOnly = _speed._directDownloadUri != null;

    const noReading = '—';
    String rates(double? down, double? up) {
      if (down == null && up == null) return noReading;
      final readings = [
        if (down != null) '↓ ${down.toStringAsFixed(1)}',
        if (up != null) '↑ ${up.toStringAsFixed(1)}',
      ];
      return '${readings.join('    ')} Mbps';
    }

    return ListView(
      key: const ValueKey('nettest-list-speed'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        horizontal,
        topInset + 8,
        horizontal,
        MediaQuery.paddingOf(context).bottom + 18,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassSurface(
                  radius: rounding.topLeft.x,
                  proxy: true,
                  blur: glass,
                  showShadow: false,
                  borderSide: glass ? null : BorderSide(color: border),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        UiText('测速端点', style: caption),
                        const SizedBox(height: 6),
                        Material(
                          color: glass
                              ? colors.surface.withValues(alpha: .38)
                              : colors.surfaceContainerLow,
                          shape: RoundedRectangleBorder(
                            side: BorderSide(color: border),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: PopupMenuButton<_SpeedProvider>(
                            enabled: _speed._ready && !_speed._testingSpeed,
                            tooltip: context.tr('选择测速端点'),
                            initialValue: _speed._provider,
                            onSelected: _selectSpeedProvider,
                            itemBuilder: (_) => [
                              for (final provider in _SpeedProvider.values)
                                PopupMenuItem(
                                  value: provider,
                                  child: UiText(provider.label),
                                ),
                            ],
                            position: PopupMenuPosition.under,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.dns_outlined,
                                      size: 20, color: colors.primary),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        UiText(
                                          _speed._provider.label,
                                          style: theme.textTheme.titleSmall,
                                        ),
                                        Text(
                                          _speed._speedNode,
                                          style: caption,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (downloadOnly)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: UiText('仅下载', style: caption),
                                    ),
                                  Icon(
                                    Icons.expand_more_rounded,
                                    color: _speed._testingSpeed
                                        ? colors.outlineVariant
                                        : colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: UiText('线程数上限', style: caption)),
                            Text('${_speed._threads}',
                                style: theme.textTheme.labelLarge),
                          ],
                        ),
                        Slider(
                          min: 1,
                          max:
                              NetworkSpeedTestController._maxThreads.toDouble(),
                          divisions: NetworkSpeedTestController._maxThreads - 1,
                          value: _speed._threads.toDouble(),
                          label: '${_speed._threads}',
                          semanticFormatterCallback: (value) =>
                              '${value.round()} 个并发请求',
                          onChanged: _speed._ready && !_speed._testingSpeed
                              ? _speed._setThreads
                              : null,
                        ),
                        const SizedBox(height: 12),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: glass
                                ? colors.surface.withValues(alpha: .36)
                                : colors.surfaceContainerLow,
                            border: Border.all(color: border),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              _SpeedMetric(
                                label: '总流量',
                                value: transferredBytes == 0
                                    ? noReading
                                    : _formatBytes(transferredBytes),
                                detail: transferredBytes == 0
                                    ? null
                                    : '↓ ${_formatBytes(_speed._rxBytes)}  '
                                        '↑ ${_formatBytes(_speed._txBytes)}',
                                icon: Icons.cloud_outlined,
                              ),
                              Divider(height: 1, color: border),
                              _SpeedMetric(
                                label: '平均速率',
                                value: rates(
                                  _speed._rxBytes == 0
                                      ? null
                                      : _speed._downloadMbps,
                                  _speed._txBytes == 0
                                      ? null
                                      : _speed._uploadMbps,
                                ),
                                icon: Icons.speed_rounded,
                              ),
                              Divider(height: 1, color: border),
                              _SpeedMetric(
                                label: '峰值带宽',
                                value: rates(
                                  _speed._peakDownloadMbps,
                                  _speed._peakUploadMbps,
                                ),
                                icon: Icons.bolt_outlined,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Center(
                          child: Tooltip(
                            message: context.tr(actionLabel),
                            child: FilledButton(
                              onPressed: _speed._ready
                                  ? () => _speed._toggleSpeedTest()
                                  : null,
                              style: FilledButton.styleFrom(
                                shape: const CircleBorder(),
                                fixedSize: const Size.square(82),
                                padding: EdgeInsets.zero,
                                elevation: 3,
                                shadowColor: colors.primary,
                              ),
                              child: Icon(
                                _speed._testingSpeed
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded,
                                size: 38,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        UiText(
                          _speed._testingSpeed || _speed._speedPhase != '待测'
                              ? _speed._speedPhase
                              : actionLabel,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelLarge,
                        ),
                        if (_speed._speedError case final error?) ...[
                          const SizedBox(height: 6),
                          UiText(error,
                              textAlign: TextAlign.center,
                              style: caption?.copyWith(color: colors.error)),
                        ],
                      ],
                    ),
                  ),
                ),
                if (exits.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  GlassSurface(
                    key: const ValueKey('speed-exits'),
                    radius: 14,
                    proxy: true,
                    blur: glass,
                    showShadow: false,
                    borderSide: glass ? null : BorderSide(color: border),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Column(
                        children: [
                          for (final (slot, exit) in exits)
                            _SpeedExitRow(
                              exit: exit,
                              showIp: _revealedExitSlots.contains(slot),
                              style: caption,
                              onTap: () => setState(() {
                                if (!_revealedExitSlots.remove(slot)) {
                                  _revealedExitSlots.add(slot);
                                }
                              }),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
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
    final riskScore = info?.riskScore;
    final riskLevel = switch (riskScore) {
      null => '未知',
      <= 25 => '极低风险',
      <= 50 => '低风险',
      <= 75 => '中等风险',
      _ => '高风险',
    };
    return ListView(
      key: const ValueKey('nettest-list-ip'),
      physics: const AlwaysScrollableScrollPhysics(),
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
                    child: const UiText('重试'),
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
                  const SnackBar(content: UiText('已复制出口 IP')),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UiText(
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
                    _InfoBlock(
                        label: '地区',
                        value: info.localizedLocation(
                            english: context.usesEnglish)),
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
                  UiText(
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
                    value: riskScore == null
                        ? riskLevel
                        : '$riskScore · ${context.tr(riskLevel)}',
                    valueColor: riskScore == null
                        ? colors.onSurfaceVariant
                        : riskScore <= 25
                            ? proxyLowLatencyGreen
                            : riskScore <= 75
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
                  UiText(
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
            child: UiText(
              '数据来源：${info.sourceLabel}，仅供参考。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}

class _SpeedExitRow extends StatelessWidget {
  const _SpeedExitRow({
    required this.exit,
    required this.showIp,
    required this.style,
    required this.onTap,
  });

  final SinglePageExitInfo exit;
  final bool showIp;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final location = exit.localizedLocation(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (exit.flag.isNotEmpty) ...[
          Text(
            exit.flag,
            style: style?.copyWith(fontFamily: 'CountryFlags', fontSize: 16),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Tooltip(
            message: context.tr(showIp ? '显示地区' : '显示 IP'),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                child: Text(
                  showIp ? exit.ip : location,
                  textAlign: TextAlign.center,
                  style: style?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${exit.latencyMs} ms',
          style: style?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
      ],
    );
  }
}

class _SpeedMetric extends StatelessWidget {
  const _SpeedMetric({
    required this.label,
    required this.value,
    required this.icon,
    this.detail,
  });

  final String label;
  final String value;
  final IconData icon;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                UiText(label, style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
                if (detail case final detail?)
                  UiText(
                    detail,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(icon, size: 20, color: colors.primary),
            ),
          ),
        ],
      ),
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
          ButtonSegment(value: _NetworkTab.connectivity, label: UiText('连通性')),
          ButtonSegment(value: _NetworkTab.speed, label: UiText('网速')),
          ButtonSegment(value: _NetworkTab.ip, label: UiText('IP 质量')),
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
                              child: UiText(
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
      context,
      result?.countryCode,
      regionLabel: result?.regionLabel,
    );
    switch (status) {
      case _CheckStatus.idle:
        trailing = UiText('待测',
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
              UiText(
                countryText,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: colors.onSurfaceVariant,
                ),
              ),
            UiText(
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
              child: UiText(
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
        UiText(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        UiText(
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
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final exit = record.exit;
    final location = exit?.localizedLocation(
      english: context.usesEnglish,
      showFlag: false,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${context.tr(record.provider)} · $label',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (exit != null && exit.flag.isNotEmpty) ...[
                      Text(
                        exit.flag,
                        style: small?.copyWith(
                            fontFamily: 'CountryFlags', fontSize: 13),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        location ?? record.node,
                        style: small,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            [
              '↓ ${record.downloadMbps.toStringAsFixed(1)}',
              if (record.txBytes > 0 || record.uploadMbps > 0)
                '↑ ${record.uploadMbps.toStringAsFixed(1)}',
            ].join('  '),
            style: small?.copyWith(fontWeight: FontWeight.w600),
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
