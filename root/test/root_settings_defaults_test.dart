import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/core/models.dart';

void main() {
  test('new and missing settings default to TUN with mixed', () {
    const defaults = RootProxySettings(bypassLan: true);
    expect(defaults.proxyMode, 'tun');
    expect(defaults.tunStack, 'mixed');
    final restored = RootProxySettings.fromMap({});
    expect(restored.proxyMode, 'tun');
    expect(restored.tunStack, 'mixed');
  });
  test('explicit existing selections are retained', () {
    final saved =
        RootProxySettings.fromMap({'proxyMode': 'tproxy', 'tunStack': 'mips'});
    expect(saved.proxyMode, 'tproxy');
    expect(saved.tunStack, 'mips');
  });
}
