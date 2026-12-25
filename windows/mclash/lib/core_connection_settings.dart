import 'dart:io';

class CoreConnectionSettings {
  const CoreConnectionSettings(
      {this.controller = defaultController,
      this.secret = '',
      this.mixedPort = defaultMixedPort});
  static const defaultController = '127.0.0.1:9090';
  static const defaultMixedPort = 7890;

  final String controller;
  final String secret;
  final int mixedPort;

  factory CoreConnectionSettings.fromMap(Map<dynamic, dynamic> map,
          {int defaultPort = defaultMixedPort}) =>
      CoreConnectionSettings(
        controller: map['controller'] as String? ?? defaultController,
        secret: map['secret'] as String? ?? '',
        mixedPort: (map['mixedPort'] as num?)?.toInt() ?? defaultPort,
      );
  Map<String, Object> toMap() =>
      {'controller': controller, 'secret': secret, 'mixedPort': mixedPort};
  Uri get endpoint {
    final uri = Uri.parse('http://$controller');
    final host = switch (uri.host) {
      '0.0.0.0' || '*' => '127.0.0.1',
      '::' || '[::]' => '::1',
      _ => uri.host
    };
    return uri.replace(host: host);
  }

  bool get isLoopbackBind {
    final uri = Uri.tryParse('http://$controller');
    if (uri == null) return true;
    final host = uri.host.replaceAll('[', '').replaceAll(']', '');
    return host == '127.0.0.1' ||
        host == '::1' ||
        host.toLowerCase() == 'localhost' ||
        host.startsWith('127.');
  }

  Map<String, Object> corsConfig() {
    final uri = Uri.tryParse('http://$controller');
    final port = uri?.port ?? 9090;
    if (isLoopbackBind) {
      final host =
          (uri?.host ?? '127.0.0.1').replaceAll('[', '').replaceAll(']', '');
      final origins = <String>[
        'http://127.0.0.1:$port',
        'http://localhost:$port',
        if (host == '::1') 'http://[::1]:$port',
        if (host != '127.0.0.1' && host.startsWith('127.'))
          'http://$host:$port',
      ];
      return {
        'allow-origins': origins,
        'allow-private-network': false,
      };
    }
    // Explicit non-loopback bind (e.g. 0.0.0.0) allows LAN devices to open the dashboard.
    return {
      'allow-origins': ['*'],
      'allow-private-network': true,
    };
  }

  void validate() {
    final uri = Uri.tryParse('http://$controller');
    if (uri == null ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.path.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        InternetAddress.tryParse(
                uri.host.replaceAll('[', '').replaceAll(']', '')) ==
            null) {
      throw const FormatException('请输入有效的控制接口 IP:端口，IPv6 使用 [地址]:端口');
    }
    if (mixedPort < 1 || mixedPort > 65535) {
      throw const FormatException('代理端口范围为 1–65535');
    }
    if (mixedPort == uri.port) throw const FormatException('代理端口不能与控制接口端口相同');
    if (secret.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('密钥不能包含换行');
    }
  }
}
