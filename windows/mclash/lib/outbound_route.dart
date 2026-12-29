import 'dart:io';
import 'core_connection_settings.dart';
import 'models.dart';
import 'proxy_platform_service.dart';

/// Only an explicit stopped status permits a new direct connection.
class OutboundRoute {
  const OutboundRoute.blocked()
      : connection = null,
        _confirmStopped = null;
  const OutboundRoute._(this.connection, this._confirmStopped);

  final CoreConnectionSettings? connection;
  final Future<ProxyStatus> Function()? _confirmStopped;
  bool get active => _confirmStopped == null;
  String? get exitCacheKey {
    final port = connection?.mixedPort;
    if (port != null) return 'proxy:$port';
    return active ? null : 'direct';
  }

  static const _timeout = Duration(seconds: 5);

  static Future<OutboundRoute> resolve(ProxyPlatformService service,
          {bool requireProxy = false}) =>
      read(service.getProxyStatus, service.getRunningCoreConnectionSettings,
          requireProxy: requireProxy);

  static Future<OutboundRoute> read(Future<ProxyStatus> Function() status,
      Future<CoreConnectionSettings> Function() settings,
      {bool requireProxy = false}) async {
    try {
      var state = await status().timeout(_timeout);
      if (!requireProxy && state == ProxyStatus.stopped) {
        return OutboundRoute._(null, status);
      }
      // A transition that ends in stopped must not downgrade this request.
      for (var i = 0;
          i < 5 &&
              (state == ProxyStatus.starting ||
                  state == ProxyStatus.recovering);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        state = await status().timeout(_timeout);
      }
      if (state == ProxyStatus.running) {
        final config = await settings().timeout(_timeout);
        if (config.mixedPort >= 1 && config.mixedPort <= 65535) {
          return OutboundRoute._(config, null);
        }
      }
    } catch (_) {
      // A missing platform response is not evidence that the core stopped.
    }
    return const OutboundRoute.blocked();
  }

  OutboundClient bind(HttpClient client) {
    final port = connection?.mixedPort;
    final check = _confirmStopped;
    if (check != null) return OutboundClient.stopped(client, check);
    if (port == null) {
      client.findProxy = (_) => throw StateError('无法确认代理状态或端口，已禁止直连');
    } else {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
    }
    return OutboundClient.proxied(client);
  }
}

/// Socket creation alone cannot guard requests reusing a pooled connection.
/// Only direct clients need a per-request check and explicit redirect handling.
class OutboundClient {
  OutboundClient.proxied(this._http) : _stopped = null;
  OutboundClient.stopped(this._http, Future<ProxyStatus> Function() check)
      : _stopped = check {
    _http.findProxy = (_) => 'DIRECT';
    _http.connectionFactory = (uri, _, __) async {
      await _requireStopped();
      return uri.scheme == 'https'
          ? SecureSocket.startConnect(uri.host, uri.port)
          : Socket.startConnect(uri.host, uri.port);
    };
  }

  final HttpClient _http;
  final Future<ProxyStatus> Function()? _stopped;
  bool _closed = false;

  Future<void> _requireStopped() async {
    if (_closed ||
        await _stopped!().timeout(OutboundRoute._timeout) !=
            ProxyStatus.stopped ||
        _closed) {
      throw StateError('代理状态已改变，已禁止直连');
    }
  }

  void close({bool force = false}) {
    _closed = true;
    _http.close(force: force);
  }

  Future<OutboundRequest> getUrl(Uri uri) async =>
      OutboundRequest._(this, await _http.getUrl(uri));

  Future<OutboundRequest> postUrl(Uri uri) async =>
      OutboundRequest._(this, await _http.postUrl(uri));
}

class OutboundRequest {
  OutboundRequest._(this._client, this._request) {
    if (_client._stopped != null) _request.followRedirects = false;
  }

  final OutboundClient _client;
  final HttpClientRequest _request;
  bool _aborted = false;
  bool _follow = true;
  int _limit = 5;

  HttpHeaders get headers => _request.headers;
  set bufferOutput(bool value) => _request.bufferOutput = value;
  set contentLength(int value) => _request.contentLength = value;
  set followRedirects(bool value) {
    _follow = value;
    if (_client._stopped == null) _request.followRedirects = value;
  }

  set maxRedirects(int value) {
    _limit = value;
    _request.maxRedirects = value;
  }

  void abort() {
    _aborted = true;
    _request.abort();
  }

  Future<void> _check() async {
    await _client._requireStopped();
    if (_aborted) throw StateError('请求已取消');
  }

  Future<HttpClientResponse> close(
      {void Function(void Function(List<int>) add)? writeBody}) async {
    try {
      if (_client._stopped != null) await _check();
      writeBody?.call(_request.add);
      if (_client._stopped == null) return _request.close();
      var response = await _request.close();
      for (var i = 0; _follow && response.isRedirect; i++) {
        await response.drain<void>();
        if (i >= _limit) {
          throw RedirectException('重定向次数过多', response.redirects);
        }
        await _check();
        // Dart copies followRedirects=false and applies its normal header,
        // relative Location and method rules on each manual hop.
        response = await response.redirect();
      }
      return response;
    } catch (_) {
      abort();
      rethrow;
    }
  }
}
