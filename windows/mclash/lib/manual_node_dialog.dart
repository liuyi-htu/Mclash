import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'dialog_typography.dart';
import 'management_style.dart';
import 'manual_node_edit.dart';
import 'manual_node_fields.dart';
import 'glass_style.dart';

enum _Kind { text, integer, flag, list, json }

typedef _Field = (List<String>, _Kind);

const _transportOptions = [
  'http-opts',
  'ws-opts',
  'h2-opts',
  'grpc-opts',
  'xhttp-opts',
  'mkcp-opts',
  'mekya-opts',
];

class ManualNodeDialog extends StatefulWidget {
  const ManualNodeDialog({
    super.key,
    required this.original,
    required this.host,
    required this.onSave,
    this.canEdit,
  });

  final Map<String, dynamic>? original;
  final String host;
  final Future<void> Function(Map<String, dynamic>) onSave;
  final bool Function(BuildContext)? canEdit;

  @override
  State<ManualNodeDialog> createState() => _ManualNodeDialogState();
}

class _ManualNodeDialogState extends State<ManualNodeDialog> {
  late String _type = widget.original?['type'] as String? ?? 'vmess';
  late String _network = widget.original?['network'] as String? ?? 'tcp';
  late bool _httpUpgrade =
      _value(widget.original ?? {}, ['ws-opts', 'v2ray-http-upgrade']) == true;
  String? _security;
  final _draft = <String, String>{};
  bool _saving = false;
  String? _error;
  String _additional = '';

  bool get _lockedHost => _type == 'vmess' && ['http', 'ws'].contains(_network);

  bool get _usesSecuritySelector =>
      ['vmess', 'vless', 'trojan'].contains(_type);

  String get _activeTransport =>
      ['kcp', 'mkcp'].contains(_network) ? 'mkcp-opts' : '$_network-opts';

  String _securityMode(Map source) {
    final publicKey = _value(source, ['reality-opts', 'public-key']);
    if (publicKey is String && publicKey.isNotEmpty) return 'reality';
    return source['tls'] == true || _type == 'trojan' ? 'tls' : 'none';
  }

  Iterable<_Field> _fields(Map source) sync* {
    final protocol = manualNodeOptionTypes[_type];
    if (protocol == null) {
      yield (['name'], _Kind.text);
      return;
    }
    final usesSelector = manualNodeNetworks(_type).isNotEmpty;
    Iterable<_Field> expand(Map<String, String> schema,
        [List<String> parent = const []]) sync* {
      for (final entry in schema.entries) {
        final key = entry.key;
        if (parent.isEmpty && key == 'tls' && _usesSecuritySelector) continue;
        if (parent.isEmpty &&
            usesSelector &&
            (key == 'network' ||
                _transportOptions.contains(key) && key != _activeTransport)) {
          continue;
        }
        final path = [...parent, key];
        if (parent.length == 1 &&
            key == 'headers' &&
            ['http-opts', 'ws-opts'].contains(parent.single)) {
          final existing = _value(source, path);
          final host = existing is Map
              ? existing.keys.cast<String>().firstWhere(
                    (name) => name.toLowerCase() == 'host',
                    orElse: () => 'Host',
                  )
              : 'Host';
          yield ([...path, host], _network == 'http' ? _Kind.list : _Kind.text);
          continue;
        }
        if (listEquals(path, ['ws-opts', 'v2ray-http-upgrade'])) continue;
        final nested = mihomoNodeFields[entry.value];
        final present = _value(source, path);
        if (nested != null && (present == null || present is Map)) {
          yield* expand(nested, path);
        } else {
          yield (
            path,
            switch (entry.value) {
              'text' => _Kind.text,
              'integer' => _Kind.integer,
              'flag' => _Kind.flag,
              'list' => _Kind.list,
              _ => _Kind.json,
            }
          );
        }
      }
    }

    yield* expand({
      ...mihomoNodeFields[protocol]!,
      ...mihomoNodeFields['BasicOption']!,
      'smux': 'SingMuxOption',
    });
  }

  List<String> get _connectionOrder => [
        'name',
        'server',
        'port',
        ...switch (_type) {
          'vmess' => ['uuid', 'alterId', 'cipher', 'smux.enabled'],
          'ss' => ['password', 'cipher', 'udp-over-tcp', 'smux.enabled'],
          'socks5' || 'http' => ['username', 'password', 'headers'],
          'vless' => ['uuid', 'flow', 'encryption', 'smux.enabled'],
          'trojan' => ['password', 'smux.enabled'],
          'hysteria2' => [
              'password',
              'obfs',
              'obfs-password',
              'obfs-min-packet-size',
              'obfs-max-packet-size',
              'realm-opts.enable',
              'realm-opts.server-url',
              'realm-opts.token',
              'realm-opts.realm-id',
              'realm-opts.stun-servers',
              'ports',
              'hop-interval',
              'up',
              'down',
            ],
          'tuic' => ['uuid', 'password', 'congestion-controller'],
          'wireguard' => [
              'private-key',
              'public-key',
              'pre-shared-key',
              'reserved',
              'ip',
              'ipv6',
              'mtu',
              'dns',
            ],
          'anytls' => ['password'],
          'masque' => ['uri', 'private-key', 'public-key', 'ip', 'ipv6'],
          _ => <String>[],
        },
      ];

  List<String> get _transportSecurityOrder => [
        ...switch (_network) {
          'http' => ['http-opts.headers.host', 'http-opts.path'],
          'ws' => ['ws-opts.headers.host', 'ws-opts.path'],
          'h2' => ['h2-opts.host', 'h2-opts.path'],
          'grpc' => ['grpc-opts.grpc-service-name'],
          'kcp' || 'mkcp' => [
              'mkcp-opts.header',
              'mkcp-opts.mtu',
              'mkcp-opts.seed'
            ],
          'xhttp' => ['xhttp-opts.mode', 'xhttp-opts.host', 'xhttp-opts.path'],
          _ => <String>[],
        },
        'tls',
        'servername',
        'sni',
        'client-fingerprint',
        'alpn',
        'skip-cert-verify',
        'ech-opts.enable',
        'ech-opts.config',
        'name-cert-verify',
        'fingerprint',
        'certificate',
        'reality-opts.public-key',
        'reality-opts.short-id',
      ];

  List<_Field> _ordered(List<_Field> fields, List<String> paths) => [
        for (final path in paths)
          for (final field in fields)
            if (field.$1.join('.').toLowerCase() == path.toLowerCase()) field,
      ];

  bool _isLocked(List<String> path) =>
      _lockedHost &&
      path.length == 3 &&
      path[0] == '$_network-opts' &&
      path[1] == 'headers' &&
      path[2].toLowerCase() == 'host';

  Object? _value(Map source, List<String> path) {
    Object? value = source;
    for (final key in path) {
      if (value is! Map) return null;
      value = value[key];
    }
    return value;
  }

  void _write(Map node, List<String> path, Object? value) {
    if (path.length == 1) {
      if (value == null) {
        node.remove(path.single);
      } else {
        node[path.single] = value;
      }
      return;
    }
    final current = node[path.first];
    final child = current is Map ? Map.of(current) : <String, dynamic>{};
    _write(child, path.sublist(1), value);
    if (child.isEmpty) {
      node.remove(path.first);
    } else {
      node[path.first] = child;
    }
  }

  Iterable<_Field> _extraFields(Map source, List<_Field> fields,
      [List<String> parent = const []]) sync* {
    for (final entry in source.entries) {
      final key = entry.key as String;
      if (parent.isEmpty &&
          (key == 'type' ||
              (key == 'tls' && _usesSecuritySelector) ||
              (key == 'network' && manualNodeNetworks(_type).isNotEmpty) ||
              (_transportOptions.contains(key) && !_preserveTransport(key)))) {
        continue;
      }
      final path = [...parent, key];
      if (_isLocked(path) ||
          listEquals(path, ['ws-opts', 'v2ray-http-upgrade']) ||
          fields.any((field) => listEquals(field.$1, path))) {
        continue;
      }
      if (entry.value is Map && (entry.value as Map).isNotEmpty) {
        yield* _extraFields(entry.value as Map, fields, path);
      } else {
        yield (path, _Kind.json);
      }
    }
  }

  bool _preserveTransport(String key) =>
      key == _activeTransport ||
      _network == (widget.original?['network'] ?? 'tcp');

  String _display(Object value, _Kind kind) => switch (kind) {
        _Kind.list when value is List => value.join(', '),
        _Kind.json => jsonEncode(value),
        _ => value.toString(),
      };

  Object? _parse(String raw, _Field field) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    return switch (field.$2) {
      _Kind.text => field.$1.last.contains('password') ? raw : value,
      _Kind.list => value.split(',').map((item) => item.trim()).toList(),
      _Kind.integer => int.tryParse(value) ??
          (throw FormatException('${field.$1.last} 必须是整数')),
      _Kind.flag => switch (value) {
          'true' => true,
          'false' => false,
          _ => throw FormatException('${field.$1.last} 必须是 true 或 false'),
        },
      _Kind.json => jsonDecode(value),
    };
  }

  void _addParameters(
      Map node, Map<String, dynamic> additional, List<_Field> fields,
      [List<String> parent = const []]) {
    for (final entry in additional.entries) {
      final path = [...parent, entry.key];
      if (_isLocked(path) ||
          listEquals(path, ['ws-opts', 'v2ray-http-upgrade']) ||
          (parent.isEmpty &&
              (entry.key == 'type' ||
                  (entry.key == 'network' &&
                      manualNodeNetworks(_type).isNotEmpty) ||
                  (entry.key == 'tls' && _usesSecuritySelector))) ||
          fields.any((field) => listEquals(field.$1, path))) {
        throw FormatException('请在对应表单字段修改 ${path.join('.')}');
      }
      final current = _value(node, path);
      final nested = entry.value;
      if (nested is Map<String, dynamic> &&
          (current == null || current is Map)) {
        _addParameters(node, nested, fields, path);
      } else if (current == null &&
          !fields.any((field) =>
              field.$1.length > path.length &&
              listEquals(field.$1.sublist(0, path.length), path))) {
        _write(node, path, nested);
      } else {
        throw FormatException('请在对应表单字段修改 ${path.join('.')}');
      }
    }
  }

  Future<void> _save(Map source, List<_Field> fields) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final node = Map<String, dynamic>.from(source)..['type'] = _type;
      final originalNetwork = widget.original?['network'];
      if (manualNodeNetworks(_type).isNotEmpty &&
          _network != originalNetwork &&
          (_network != 'tcp' || originalNetwork != null)) {
        node['network'] = _network;
        node.removeWhere((key, _) =>
            _transportOptions.contains(key) && key != _activeTransport);
      }
      for (final field in fields) {
        final path = field.$1;
        if (_isLocked(path)) continue;
        final value = _draft[jsonEncode(path)];
        if (value == null) continue;
        _write(node, path, _parse(value, field));
      }
      final mode = _security;
      if (_usesSecuritySelector && mode != null) {
        if (_type != 'trojan') node['tls'] = mode != 'none';
        if (mode != 'reality') node.remove('reality-opts');
      }
      if (_usesSecuritySelector && (mode ?? _securityMode(node)) == 'reality') {
        final key = _value(node, ['reality-opts', 'public-key']);
        if (key is! String || key.isEmpty) {
          throw const FormatException('请输入 Reality 公钥');
        }
        if (_type != 'trojan' &&
            (mode != null ||
                _draft
                    .containsKey(jsonEncode(['reality-opts', 'public-key'])))) {
          node['tls'] = true;
        }
      }
      if (_network == 'ws' &&
          _httpUpgrade !=
              (_value(source, ['ws-opts', 'v2ray-http-upgrade']) == true)) {
        _write(node, ['ws-opts', 'v2ray-http-upgrade'],
            _httpUpgrade ? true : null);
      }
      if (_additional.trim().isNotEmpty) {
        final additional = jsonDecode(_additional);
        if (additional is! Map<String, dynamic>) {
          throw const FormatException('其他参数必须是 JSON 对象');
        }
        _addParameters(node, additional, fields);
      }
      await widget.onSave(node);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (error) {
      if (mounted) {
        setState(() => _error =
            error.source == null ? error.message : '高级参数必须是有效的 JSON 值');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法保存节点，请检查配置后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TextStyle? get _dropdownStyle => Theme.of(context)
      .textTheme
      .bodyMedium
      ?.copyWith(fontWeight: FontWeight.normal);

  Widget _input(_Field field, Map source, bool enabled) {
    final (path, kind) = field;
    final id = jsonEncode(path);
    final locked = _isLocked(path);
    final value = locked ? widget.host : _value(source, path);
    final label = switch (path.join('.')) {
      'name' => '名称',
      'server' => '服务器',
      'port' => '端口',
      'uuid' => 'UUID',
      'password' => '密码',
      'username' => '用户名',
      'private-key' => '私钥',
      'public-key' => '公钥',
      'reality-opts.public-key' => 'Reality 公钥',
      'reality-opts.short-id' => 'Reality 短 ID',
      'pre-shared-key' => '预共享密钥',
      'cipher' => '加密方式',
      'tls' => '传输安全（TLS）',
      'sni' || 'servername' => 'SNI',
      'client-fingerprint' => '客户端指纹',
      'skip-cert-verify' => '跳过证书验证',
      'smux.enabled' => '多路复用（Mux）',
      'udp-over-tcp' => 'UDP over TCP（UoT）',
      _ => locked ? 'Host' : path.join('.'),
    };
    final decoration = managementFieldDecoration(context, label);
    final initial = _draft[id] ?? (value == null ? '' : _display(value, kind));
    if (kind == _Kind.flag && ['', 'true', 'false'].contains(initial)) {
      return DropdownButtonFormField<String>(
        style: _dropdownStyle,
        key: ValueKey(id),
        // ignore: deprecated_member_use
        value: initial,
        decoration: decoration,
        items: const [
          DropdownMenuItem(value: '', child: Text('默认')),
          DropdownMenuItem(value: 'true', child: Text('开启')),
          DropdownMenuItem(value: 'false', child: Text('关闭')),
        ],
        onChanged: enabled ? (value) => _draft[id] = value! : null,
      );
    }
    final multiline = kind == _Kind.json ||
        ['certificate', 'restls-script'].contains(path.last) ||
        (path.last == 'private-key' &&
            !['wireguard', 'masque'].contains(_type));
    return TextFormField(
      key: ValueKey(id),
      initialValue: locked && widget.host.isEmpty ? '未设置' : initial,
      enabled: enabled,
      readOnly: locked,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 5 : 1,
      obscureText: !multiline &&
          (path.last.toLowerCase().contains('password') ||
              ['private-key', 'pre-shared-key', 'token', 'psk']
                  .contains(path.last)),
      autocorrect: false,
      enableSuggestions: false,
      keyboardType:
          kind == _Kind.integer ? TextInputType.number : TextInputType.text,
      decoration: decoration,
      onChanged: locked ? null : (value) => _draft[id] = value,
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_saving && (widget.canEdit?.call(context) ?? true);
    final protocolFields = mihomoNodeFields[manualNodeOptionTypes[_type]];
    final source = widget.original ??
        <String, dynamic>{
          if (protocolFields?.containsKey('udp') == true) 'udp': true
        };
    final fields = _fields(source).toList();
    final connection = _ordered(fields, _connectionOrder);
    final transportAndSecurity = _ordered(fields, _transportSecurityOrder);
    final extras = _extraFields(source, fields).toList();
    final advanced = [
      for (final field in fields)
        if (!connection.contains(field) &&
            !transportAndSecurity.contains(field))
          field,
      ...extras,
    ];
    final knownNetworks = manualNodeNetworks(_type);
    final networks = {
      ...knownNetworks,
      if (knownNetworks.contains('ws')) 'httpupgrade',
      if (knownNetworks.isNotEmpty && source['network'] is String)
        source['network'] as String,
    };
    Widget withFieldGap(Widget field) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: field,
        );
    Widget input(_Field field) => withFieldGap(_input(field, source, enabled));
    return PopScope(
      canPop: !_saving,
      child: DialogTypography(
        regularWeight: true,
        child: AlertDialog(
          title: Text(widget.original == null ? '手动添加节点' : '编辑节点'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  style: _dropdownStyle,
                  // ignore: deprecated_member_use
                  value: _type,
                  decoration: managementFieldDecoration(context, '协议'),
                  items: [
                    for (final type in {...manualNodeProtocols, _type})
                      DropdownMenuItem(
                          value: type, child: Text(type.toUpperCase())),
                  ],
                  onChanged: enabled && widget.original == null
                      ? (value) {
                          setState(() {
                            final common = ['name', 'server', 'port']
                                .map((key) => jsonEncode([key]))
                                .toSet();
                            _draft
                                .removeWhere((key, _) => !common.contains(key));
                            _additional = '';
                            _type = value!;
                            _network = 'tcp';
                            _httpUpgrade = false;
                            _security = null;
                          });
                        }
                      : null,
                ),
                ...connection.map(input),
                if (networks.isNotEmpty)
                  withFieldGap(DropdownButtonFormField<String>(
                    style: _dropdownStyle,
                    key: ValueKey(_type),
                    // ignore: deprecated_member_use
                    value: _network == 'ws' && _httpUpgrade
                        ? 'httpupgrade'
                        : _network,
                    decoration: managementFieldDecoration(context, '传输方式'),
                    items: [
                      for (final network in networks)
                        DropdownMenuItem(value: network, child: Text(network)),
                    ],
                    onChanged: enabled
                        ? (value) => setState(() {
                              _httpUpgrade = value == 'httpupgrade';
                              _network = _httpUpgrade ? 'ws' : value!;
                            })
                        : null,
                  )),
                ...transportAndSecurity
                    .where((field) => field.$1.first == _activeTransport)
                    .map(input),
                if (_usesSecuritySelector)
                  withFieldGap(
                    DropdownButtonFormField<String>(
                      style: _dropdownStyle,
                      key: ValueKey('security-$_type'),
                      // ignore: deprecated_member_use
                      value: _security ?? _securityMode(source),
                      decoration: managementFieldDecoration(context, '传输安全'),
                      items: [
                        if (_type != 'trojan')
                          const DropdownMenuItem(
                              value: 'none', child: Text('无')),
                        const DropdownMenuItem(
                            value: 'tls', child: Text('TLS')),
                        const DropdownMenuItem(
                            value: 'reality', child: Text('Reality')),
                      ],
                      onChanged: enabled
                          ? (mode) => setState(() => _security = mode)
                          : null,
                    ),
                  ),
                ...transportAndSecurity
                    .where((field) => field.$1.first != _activeTransport)
                    .map(input),
                if (advanced.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: Text('Mihomo 专有及附加参数'),
                  ),
                  ...advanced.map(input),
                ],
                ExpansionTile(
                  key: ValueKey('additional-$_type'),
                  tilePadding: EdgeInsets.zero,
                  title: const Text('其他 Mihomo 参数'),
                  children: [
                    TextFormField(
                      initialValue: _additional,
                      enabled: enabled,
                      minLines: 2,
                      maxLines: 6,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: managementFieldDecoration(context, 'JSON 对象'),
                      onChanged: (value) => _additional = value,
                    ),
                  ],
                ),
                if (_error != null)
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              style: MiuixTheme.saveButtonStyle(context),
              onPressed:
                  enabled ? () => _save(source, [...fields, ...extras]) : null,
              child: Text(_saving ? '保存中…' : '保存'),
            ),
          ],
        ),
      ),
    );
  }
}
