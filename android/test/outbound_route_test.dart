import 'package:mclash/shared/proxy_node_details.dart';
import 'package:mclash/shared/remote_icon_cache.dart';
import 'dart:io';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/core/core_connection_settings.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/shared/client_memory.dart';
import 'package:mclash/shared/outbound_route.dart';
import 'package:mclash/pages/network_test_page.dart';

class _LoopbackHttp extends HttpOverrides {}

class _Client extends Fake implements HttpClient {
  late String Function(Uri) select;
  late Future<ConnectionTask<Socket>> Function(Uri, String?, int?) connect;
  @override
  set findProxy(String Function(Uri)? value) => select = value!;
  @override
  set connectionFactory(
          Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? value) =>
      connect = value!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.https('example.invalid', '/');
  Future<CoreConnectionSettings> settings() async =>
      const CoreConnectionSettings(mixedPort: 7899);

  test('blocked routes never issue homepage requests or select direct',
      () async {
    for (final route in [
      await OutboundRoute.read(
          () async => throw StateError('unknown'), settings),
      await OutboundRoute.read(() async => ProxyStatus.stopping, settings),
      await OutboundRoute.read(() async => ProxyStatus.stopped, settings,
          requireProxy: true),
      await OutboundRoute.read(() async => ProxyStatus.running,
          () async => throw StateError('no port')),
      for (final port in [-1, 0, 65536])
        await OutboundRoute.read(() async => ProxyStatus.running,
            () async => CoreConnectionSettings(mixedPort: port)),
    ]) {
      final client = _Client();
      route.bind(client);
      expect(() => client.select(uri), throwsStateError);
      expect(await probeSinglePageExits(route: route, client: client),
          (domestic: null, general: null));
    }
  });

  test('pending start cannot downgrade to direct', () async {
    for (final next in [ProxyStatus.stopped, ProxyStatus.running]) {
      var first = true;
      final route = await OutboundRoute.read(() async {
        if (!first) return next;
        first = false;
        return ProxyStatus.starting;
      }, settings);
      final client = _Client();
      route.bind(client);
      if (next == ProxyStatus.running) {
        expect(client.select(uri), 'PROXY 127.0.0.1:7899');
        expect(
            client.select(Uri.https('backup.invalid')), 'PROXY 127.0.0.1:7899');
      } else {
        expect(() => client.select(uri), throwsStateError);
      }
    }
  });

  test('a previously stopped route blocks new sockets after start', () async {
    var status = ProxyStatus.stopped;
    final route = await OutboundRoute.read(() async => status, settings);
    final client = _Client();
    route.bind(client);
    expect(client.select(uri), 'DIRECT');
    status = ProxyStatus.running;
    await expectLater(client.connect(uri, null, null), throwsStateError);
  });

  test(
      'same-origin keep-alive redirect checks status before reusing the socket',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var status = ProxyStatus.stopped;
    var calls = 0;
    server.listen((request) async {
      calls++;
      status = ProxyStatus.running;
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
          HttpHeaders.locationHeader, 'http://127.0.0.1:${server.port}/next');
      request.response.contentLength = 0;
      await request.response.close();
    });
    final client = _LoopbackHttp().createHttpClient(null);
    addTearDown(() => client.close(force: true));
    final route = await OutboundRoute.read(() async => status, settings);
    final http = route.bind(client);
    final request =
        await http.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
    await expectLater(request.close(), throwsStateError);
    expect(calls, 1);
  });

  test('pooled and concurrent direct requests fail closed after state changes',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final ports = <int>[];
    server.listen((req) async {
      ports.add(req.connectionInfo!.remotePort);
      req.response.contentLength = 0;
      await req.response.close();
    });
    var status = ProxyStatus.stopped;
    final client = OutboundClient.stopped(
        _LoopbackHttp().createHttpClient(null), () async => status);
    addTearDown(() => client.close(force: true));
    final target = Uri.http('127.0.0.1:${server.port}', '/');
    Future<void> fetch() async {
      final req = await client.getUrl(target);
      await (await req.close()).drain<void>();
    }

    await fetch();
    await fetch();
    expect(ports.toSet(), hasLength(1));
    final pending = await client.getUrl(target);
    status = ProxyStatus.starting;
    await Future.wait([
      expectLater(pending.close(), throwsStateError),
      expectLater(fetch(), throwsStateError),
    ]);
    expect(ports, hasLength(2));
  });

  test('a pooled upload checks state before writing its body', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var hits = 0;
    server.listen((req) async {
      hits++;
      req.response.contentLength = 0;
      await req.response.close();
    });
    var status = ProxyStatus.stopped;
    final client = OutboundClient.stopped(
        _LoopbackHttp().createHttpClient(null), () async => status);
    addTearDown(() => client.close(force: true));
    final target = Uri.http('127.0.0.1:${server.port}', '/');
    final first = await client.getUrl(target);
    await (await first.close()).drain<void>();
    final upload = await client.postUrl(target);
    status = ProxyStatus.running;
    await expectLater(upload.close(writeBody: (_) => fail('unexpected upload')),
        throwsStateError);
    expect(hits, 1);
  });

  test('a later redirect cannot skip a failed status read', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    server.listen((req) async {
      seen.add(req.uri.path);
      req.response.statusCode = HttpStatus.found;
      req.response.headers.set(HttpHeaders.locationHeader,
          seen.length == 1 ? '/middle' : '/blocked');
      req.response.contentLength = 0;
      await req.response.close();
    });
    final http = OutboundClient.stopped(_LoopbackHttp().createHttpClient(null),
        () async {
      if (seen.length >= 2) throw StateError('status unavailable');
      return ProxyStatus.stopped;
    });
    addTearDown(() => http.close(force: true));
    final request =
        await http.getUrl(Uri.http('127.0.0.1:${server.port}', '/first'));
    await expectLater(request.close(), throwsStateError);
    expect(seen, ['/first', '/middle']);
  });

  test('background icons pause and resume without caching the port', () async {
    final cache = RemoteIconCache.instance;
    final tmp = await Directory.systemTemp.createTemp('icon-lifecycle-');
    var reads = 0;
    Future<int?> resolve() async {
      reads++;
      return null;
    }

    addTearDown(() async {
      cache.detach(resolve);
      await tmp.delete(recursive: true);
    });
    cache.configure(proxyResolver: resolve, cacheDirectory: tmp);
    cache.suspendDownloads(true);
    final pending = cache.load('https://icon.invalid/pause');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(reads, 0);
    cache.suspendDownloads(false);
    expect(await pending, isNull);
    expect(reads, 1);
    await cache.load('https://icon.invalid/pause');
    expect(reads, 2);
  });

  test('panel keeps chain links and discards unrelated node data', () {
    final links = runtimeProxyDetails('''
proxies:
  - {name: exit, dialer-proxy: relay, server: exit.invalid}
  - {name: relay, server: relay.invalid}
''', chainOnly: true);
    mergeControllerChains(links, {
      'exit': {
        'history': [1, 2, 3]
      },
      'group': {
        'now': 'relay',
        'all': ['exit', 'relay']
      },
    });
    expect(links, {
      'exit': {'dialer-proxy': 'relay'},
      'group': {'now': 'relay'}
    });
    expect(
        ProxyNodeDetails('group', links, selections: {'group': 'exit'}).chain,
        ['relay', 'exit']);
  });

  test('cache budget follows profile and lifecycle without compounding', () {
    final cache = PaintingBinding.instance.imageCache;
    final old = cache.maximumSizeBytes;
    addTearDown(() => cache.maximumSizeBytes = old);
    final policy = ClientMemory();
    for (final entry
        in {'low': 16, 'balanced': 32, 'performance': 64}.entries) {
      policy.apply(entry.key, hidden: false);
      final limit = entry.value << 20;
      expect(cache.maximumSizeBytes, limit);
      policy.lifecycle(true);
      policy.lifecycle(true);
      expect(cache.maximumSizeBytes, limit ~/ 4);
      policy.pressure();
      policy.lifecycle(false);
      expect(cache.maximumSizeBytes, limit);
    }
  });
}
