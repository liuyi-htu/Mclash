import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'proxy_group_icon_config.dart';
import 'remote_icon_cache.dart';

const maxGroupIconBytes = 512 * 1024;
typedef GroupIconFile = ({String name, Uint8List bytes});

String groupIconLabel(String value) {
  if (!value.startsWith('data:')) return value;
  try {
    return UriData.parse(value).parameters['name'] ?? '内嵌图片';
  } on FormatException {
    return '内嵌图片';
  }
}

Future<String> encodeGroupIcon(GroupIconFile file) async {
  final bytes = file.bytes;
  if (bytes.isEmpty || bytes.length > maxGroupIconBytes) {
    throw const FormatException('请选择不超过 512 KiB 的图片');
  }
  final extension = file.name.split('.').last.toLowerCase();
  final mime = const {
    'svg': 'image/svg+xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
  }[extension];
  if (mime == null) throw const FormatException('请选择 PNG、JPEG、WebP 或 SVG 图片');

  if (extension == 'svg') {
    final picture =
        await vg.loadPicture(SvgStringLoader(utf8.decode(bytes)), null);
    picture.picture.dispose();
  } else {
    final validHeader = switch (mime) {
      'image/png' => bytes.length >= 8 &&
          base64Encode(bytes.sublist(0, 8)) == 'iVBORw0KGgo=',
      'image/jpeg' => bytes.length >= 3 &&
          bytes[0] == 255 &&
          bytes[1] == 216 &&
          bytes[2] == 255,
      _ => bytes.length >= 12 &&
          ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
          ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP',
    };
    if (!validHeader) throw const FormatException('图片格式与文件扩展名不一致');
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 4096 || descriptor.height > 4096) {
          throw const FormatException('图片宽高不能超过 4096 像素');
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  return UriData.fromBytes(bytes,
      mimeType: mime, parameters: {'name': file.name}).toString();
}

class ProxyGroupIcon extends StatefulWidget {
  const ProxyGroupIcon(
      {required this.source,
      this.size = 20,
      this.spacing = 0,
      this.fit = BoxFit.contain,
      super.key});

  final String? source;
  final double size;
  final double spacing;
  final BoxFit fit;

  @override
  State<ProxyGroupIcon> createState() => _ProxyGroupIconState();
}

class _ProxyGroupIconState extends State<ProxyGroupIcon> {
  // MemoryImage uses byte identity in its cache key. Retain the decoded source
  // across modal transitions and panel rebuilds rather than resetting the frame.
  late Widget _image = _buildImage();

  @override
  void didUpdateWidget(covariant ProxyGroupIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.size != widget.size ||
        oldWidget.spacing != widget.spacing ||
        oldWidget.fit != widget.fit) {
      _image = _buildImage();
    }
  }

  @override
  Widget build(BuildContext context) => _image;

  Widget _buildImage() {
    final value = groupIconValue(widget.source);
    if (value == null) return const SizedBox.shrink();
    const inlineSvg = 'data:image/svg+xml,';
    if (value.startsWith('data:image/')) {
      try {
        if (value.startsWith(inlineSvg) &&
            value.substring(inlineSvg.length).trimLeft().startsWith('<')) {
          return _space(SvgPicture.string(value.substring(inlineSvg.length),
              width: widget.size,
              height: widget.size,
              fit: widget.fit,
              errorBuilder: _empty));
        }
        final data = UriData.parse(value);
        if (data.mimeType == 'image/svg+xml') {
          return _space(SvgPicture.string(utf8.decode(data.contentAsBytes()),
              width: widget.size,
              height: widget.size,
              fit: widget.fit,
              errorBuilder: _empty));
        }
        if (data.mimeType.startsWith('image/')) {
          return Image.memory(data.contentAsBytes(),
              width: widget.size,
              height: widget.size,
              cacheWidth: 96,
              fit: widget.fit,
              frameBuilder: _frame,
              errorBuilder: _empty);
        }
      } on FormatException {
        return const SizedBox.shrink();
      }
    }
    if (!isGroupIconUrl(value)) return const SizedBox.shrink();
    return _ProxiedRemoteIcon(
      url: value,
      size: widget.size,
      spacing: widget.spacing,
      fit: widget.fit,
    );
  }

  Widget _space(Widget image) => Padding(
      padding: EdgeInsetsDirectional.only(end: widget.spacing), child: image);

  Widget _frame(
          BuildContext context, Widget child, int? frame, bool synchronous) =>
      frame == null ? const SizedBox.shrink() : _space(child);

  static Widget _empty(BuildContext context, Object error, StackTrace? stack) =>
      const SizedBox.shrink();
}

class _ProxiedRemoteIcon extends StatefulWidget {
  const _ProxiedRemoteIcon({
    required this.url,
    required this.size,
    required this.spacing,
    required this.fit,
  });

  final String url;
  final double size;
  final double spacing;
  final BoxFit fit;

  @override
  State<_ProxiedRemoteIcon> createState() => _ProxiedRemoteIconState();
}

class _ProxiedRemoteIconState extends State<_ProxiedRemoteIcon> {
  CachedRemoteIcon? _icon;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _icon = RemoteIconCache.instance.peekMemory(widget.url);
    if (_icon == null) _fetch();
  }

  @override
  void didUpdateWidget(covariant _ProxiedRemoteIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _generation++;
      _icon = RemoteIconCache.instance.peekMemory(widget.url);
      if (_icon == null) _fetch();
    }
  }

  Future<void> _fetch() async {
    final generation = _generation;
    final loaded = await RemoteIconCache.instance.load(widget.url);
    if (!mounted || generation != _generation || loaded == null) return;
    setState(() => _icon = loaded);
  }

  @override
  Widget build(BuildContext context) {
    final icon = _icon;
    if (icon == null) return const SizedBox.shrink();
    final child = icon.isSvg
        ? SvgPicture.string(
            utf8.decode(icon.bytes, allowMalformed: true),
            width: widget.size,
            height: widget.size,
            fit: widget.fit,
            errorBuilder: _ProxyGroupIconState._empty,
          )
        : Image.memory(
            icon.bytes,
            width: widget.size,
            height: widget.size,
            cacheWidth: 96,
            fit: widget.fit,
            errorBuilder: _ProxyGroupIconState._empty,
          );
    return Padding(
      padding: EdgeInsetsDirectional.only(end: widget.spacing),
      child: child,
    );
  }
}
