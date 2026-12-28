import 'dart:convert';
import 'dart:io';

import 'package:socks_socket/socks_connection.dart';

import 'models.dart';
import 'outbound_route.dart';

class SubscriptionNetwork {
  const SubscriptionNetwork._(this._socksPort, this._httpPort, this._fakeRanges)
      : _confirmStopped = null;

  const SubscriptionNetwork.system(Future<ProxyStatus> Function() check)
      : _socksPort = null,
        _httpPort = null,
        _fakeRanges = const [_defaultFakeRange],
        _confirmStopped = check;

  final Future<ProxyStatus> Function()? _confirmStopped;

  factory SubscriptionNetwork.fromRuntime(Map config) {
    int? port(String key) {
      final value = int.tryParse(config[key]?.toString() ?? '');
      return value != null && value >= 1 && value <= 65535 ? value : null;
    }

    final socks = port('mixed-port') ?? port('socks-port');
    final http = port('port');
    if (socks == null && http == null) {
      throw StateError('运行配置缺少有效的本机代理端口。');
    }
    final rawDns = config['dns'];
    final dns = rawDns is Map ? rawDns : const {};
    return SubscriptionNetwork._(socks, http, [
      if (dns['fake-ip-range'] is String)
        dns['fake-ip-range'] as String
      else if (dns['enhanced-mode'] == 'fake-ip')
        _defaultFakeRange,
      if (dns['fake-ip-range6'] is String) dns['fake-ip-range6'] as String,
    ]);
  }

  static const _defaultFakeRange = '198.18.0.0/16';
  final int? _socksPort;
  final int? _httpPort;
  final List<String> _fakeRanges;

  OutboundClient client(Duration timeout) {
    final client = HttpClient()..connectionTimeout = timeout;
    final socksPort = _socksPort;
    if (socksPort != null) {
      // SOCKS handles all connections from this client, including redirects.
      client.findProxy = (_) => 'DIRECT';
      client.connectionFactory = (uri, _, __) async => SocksConnection.start(
            proxyHost: InternetAddress.loopbackIPv4,
            proxyPort: socksPort,
            targetHost: uri.host,
            targetPort: uri.port,
            tlsHost: uri.scheme == 'https' ? uri.host : null,
            timeout: timeout,
          );
    } else if (_httpPort != null) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$_httpPort';
    } else {
      return OutboundClient.stopped(client, _confirmStopped!);
    }
    return OutboundClient.proxied(client);
  }

  Future<List<InternetAddress>> lookup(String host, {Uri? endpoint}) async {
    endpoint ??= Uri.https('cloudflare-dns.com', '/dns-query');
    const timeout = Duration(seconds: 3);
    final http = client(timeout);
    try {
      final ipv4 = await _query(http, endpoint, host, 1).timeout(
        timeout,
        onTimeout: () => [],
      );
      if (ipv4.isNotEmpty) return ipv4;
      return await _query(http, endpoint, host, 28).timeout(
        timeout,
        onTimeout: () => [],
      );
    } finally {
      http.close(force: true);
    }
  }

  Future<List<InternetAddress>> _query(
      OutboundClient http, Uri endpoint, String host, int type) async {
    try {
      final uri = endpoint.replace(queryParameters: {
        'name': host,
        'type': type.toString(),
      });
      final request = await http.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return [];
      final body = <int>[];
      await for (final chunk in response) {
        if (body.length + chunk.length > 65536) return [];
        body.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(body));
      if (decoded is! Map || decoded['Status'] != 0 || decoded['TC'] == true) {
        return [];
      }
      final rawAnswers = decoded['Answer'];
      if (rawAnswers is! List) return [];
      final answers = rawAnswers.whereType<Map>().toList();
      String? canonical(Object? value) => value is String
          ? value.toLowerCase().replaceFirst(RegExp(r'\.$'), '')
          : null;
      final names = {canonical(host)!};
      var size = 0;
      while (names.length != size) {
        size = names.length;
        for (final answer in answers) {
          final alias = canonical(answer['data']);
          if (answer['type'] == 5 &&
              names.contains(canonical(answer['name'])) &&
              alias != null) {
            names.add(alias);
          }
        }
      }
      return answers
          .where((answer) =>
              answer['type'] == type &&
              names.contains(canonical(answer['name'])))
          .map((answer) =>
              InternetAddress.tryParse(answer['data']?.toString() ?? ''))
          .whereType<InternetAddress>()
          .where((ip) =>
              ip.type ==
                  (type == 1
                      ? InternetAddressType.IPv4
                      : InternetAddressType.IPv6) &&
              !_fakeRanges.any((range) => _containsAddress(range, ip)))
          .toList();
    } on Exception {
      return [];
    }
  }

  static bool _containsAddress(String cidr, InternetAddress address) {
    final parts = cidr.split('/');
    if (parts.length != 2) return false;
    final network = InternetAddress.tryParse(parts.first);
    final bits = int.tryParse(parts.last);
    final bytes = address.rawAddress;
    if (network == null ||
        network.type != address.type ||
        bits == null ||
        bits < 0 ||
        bits > bytes.length * 8) {
      return false;
    }
    final prefix = network.rawAddress;
    for (var i = 0; i < bits ~/ 8; i++) {
      if (bytes[i] != prefix[i]) return false;
    }
    final shift = 8 - bits % 8;
    return shift == 8 ||
        bytes[bits ~/ 8] >> shift == prefix[bits ~/ 8] >> shift;
  }
}
