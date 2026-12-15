import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/subscription_network.dart';

void main() {
  test('uses the configured SOCKS5 port and passes original host names',
      () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    final hosts = <String>[];
    final requests = <String>[];
    proxy.listen((socket) async {
      final input = StreamIterator(socket);
      final pending = <int>[];
      Future<List<int>> read(int length) async {
        while (pending.length < length) {
          if (!await input.moveNext()) throw StateError('Unexpected EOF');
          pending.addAll(input.current);
        }
        final result = pending.sublist(0, length);
        pending.removeRange(0, length);
        return result;
      }

      try {
        expect(await read(3), [5, 1, 0]);
        socket.add([5, 0]);
        await socket.flush();
        expect(await read(4), [5, 1, 0, 3]);
        final length = (await read(1)).single;
        final host = ascii.decode(await read(length));
        hosts.add(host);
        expect(await read(2), [0, 80]);
        socket.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
        await socket.flush();
        final request = StringBuffer();
        while (!request.toString().endsWith('\r\n\r\n')) {
          request.writeCharCode((await read(1)).single);
        }
        requests.add(request.toString());
        if (host == 'airport.invalid') {
          socket.write(
              'HTTP/1.1 302 Found\r\nLocation: http://redirect.invalid/next\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
        } else {
          socket.write(
              'HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK');
        }
        await socket.flush();
      } finally {
        socket.destroy();
        await input.cancel();
      }
    });
    final network = SubscriptionNetwork.fromRuntime({
      'mixed-port': proxy.port,
      'port': proxy.port == 1 ? 2 : 1,
    });
    final client = network.client(const Duration(seconds: 3));
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.http('airport.invalid', '/sub'));
    final response = await request.close();
    expect(await utf8.decodeStream(response), 'OK');
    expect(hosts, ['airport.invalid', 'redirect.invalid']);
    expect(requests[1], startsWith('GET /next HTTP/1.1'));

    final dns = await network.lookup('edge.invalid',
        endpoint: Uri.http('resolver.invalid', '/dns-query'));
    expect(dns, isEmpty);
    expect(requests[2], startsWith('GET /dns-query?name=edge.invalid&type=1 '));
    expect(
        requests[3], startsWith('GET /dns-query?name=edge.invalid&type=28 '));
    expect(hosts.skip(2), ['resolver.invalid', 'resolver.invalid']);
  });
}
