import 'node_link.dart';
import 'subscription_links.dart';

typedef ConfigQrValue = ({String? node, String? subscription, String? name});

ConfigQrValue parseConfigQrValue(String input) {
  final value = input.trim();
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme.isEmpty || RegExp(r'\s').hasMatch(value)) {
    throw const FormatException('没有有效的节点或机场链接');
  }

  if (const {'clash', 'clash-verge', 'mihomo'}.contains(uri.scheme) &&
      uri.host == 'install-config') {
    final url = _readAirportUrl(uri.queryParameters['url'] ?? '');
    final label = uri.queryParameters['name']?.trim();
    return (
      node: null,
      subscription: url,
      name: label == null || label.isEmpty ? Uri.parse(url).host : label,
    );
  }

  if (uri.scheme == 'http' || uri.scheme == 'https') {
    final proxyAddress = (uri.path.isEmpty || uri.path == '/') &&
        (uri.userInfo.isNotEmpty || (uri.hasPort && !uri.hasQuery));
    if (!proxyAddress) {
      final url = _readAirportUrl(value);
      return (node: null, subscription: url, name: uri.host);
    }
  }

  parseNodeLink(value);
  return (node: value, subscription: null, name: null);
}

String _readAirportUrl(String value) {
  final links = subscriptionLinks(value);
  if (links.length != 1) throw const FormatException('一次只能导入一个机场链接');
  return links.single;
}
