import 'interface_strings.dart';
import 'manual_node_edit.dart' show manualNodeProtocolLabel;
import 'node_input_file.dart';
import 'dialog_typography.dart';
import 'management_style.dart';
import 'package:flutter/material.dart';

class ProxyNodeCardBody extends StatelessWidget {
  const ProxyNodeCardBody({
    super.key,
    required this.title,
    this.subtitle,
    this.nodeDetails,
    this.showEndpoint = false,
    this.delayText,
    this.delayColor,
    this.selected = false,
    this.compact = false,
    this.showShare = true,
    this.onShare,
    this.showEdit = true,
    this.onEdit,
    this.showDelete = true,
    this.onDelete,
    this.deleteTooltip = '删除',
  });

  final String title;
  final String? subtitle;
  final Map<String, dynamic>? nodeDetails;
  final bool showEndpoint;
  final String? delayText;
  final Color? delayColor;
  final bool selected;
  final bool compact;
  final bool showShare;
  final VoidCallback? onShare;
  final bool showEdit;
  final VoidCallback? onEdit;
  final bool showDelete;
  final VoidCallback? onDelete;
  final String deleteTooltip;

  @override
  Widget build(BuildContext context) {
    final endpoint = showEndpoint ? formatProxyNodeEndpoint(nodeDetails) : null;
    final protocol = formatProxyNodeProtocol(nodeDetails);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final protocolColor =
        dark ? const Color(0xFFFF8C2B) : const Color(0xFFD96B00);

    Widget actionButton({
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
      double size = 20,
    }) =>
        IconButton(
          tooltip: context.tr(tooltip),
          onPressed: onPressed,
          icon: Icon(icon, size: compact ? size - 2 : size),
          color: colors.onSurface,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: BoxConstraints.tightFor(
            width: compact ? 34 : 38,
            height: compact ? 28 : 34,
          ),
        );

    final hasActions = showShare || showEdit || showDelete;
    final buttonHeight = compact ? 28.0 : 34.0;
    final baseActionHeight =
        theme.materialTapTargetSize == MaterialTapTargetSize.padded &&
                kMinInteractiveDimension > buttonHeight
            ? kMinInteractiveDimension
            : buttonHeight;
    final actionMinHeight =
        (baseActionHeight + VisualDensity.compact.baseSizeAdjustment.dy)
            .clamp(0.0, double.infinity);

    final protocolStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: compact ? 12 : 13,
      height: compact ? 1.25 : 1.35,
      fontWeight: FontWeight.w500,
      color: protocolColor,
    );
    final delayStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: compact ? 12 : 13,
      height: compact ? 1.25 : 1.35,
      fontWeight: FontWeight.w500,
      color: delayColor ?? colors.onSurfaceVariant,
    );

    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(14, 7, 6, 8)
          : const EdgeInsets.fromLTRB(16, 10, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: compact ? 15 : 16,
                    fontWeight: FontWeight.w500,
                    height: compact ? 1.25 : 1.35,
                    color: selected ? colors.primary : colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!hasActions) SizedBox(height: actionMinHeight),
                  if (showShare)
                    actionButton(
                      tooltip: '复制节点链接',
                      icon: Icons.share_rounded,
                      onPressed: onShare,
                    ),
                  if (showEdit)
                    actionButton(
                      tooltip: '编辑',
                      icon: Icons.edit_rounded,
                      onPressed: onEdit,
                    ),
                  if (showDelete)
                    actionButton(
                      tooltip: deleteTooltip,
                      icon: Icons.delete_forever_rounded,
                      size: 21,
                      onPressed: onDelete,
                    ),
                ],
              ),
            ],
          ),
          if (endpoint != null) ...[
            SizedBox(height: compact ? 2 : 6),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                endpoint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: compact ? 12.5 : 13.5,
                  height: compact ? 1.25 : 1.35,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (protocol != null || subtitle != null || delayText != null) ...[
            SizedBox(height: compact ? 4 : 8),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: subtitle != null
                  ? LayoutBuilder(
                      builder: (context, constraints) {
                        final hasSides = protocol != null || delayText != null;
                        final maxSubtitleWidth = constraints.hasBoundedWidth
                            ? constraints.maxWidth * (hasSides ? 0.6 : 1.0)
                            : double.infinity;
                        return Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: protocol == null
                                    ? const SizedBox.shrink()
                                    : Text(
                                        protocol,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: protocolStyle,
                                      ),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: maxSubtitleWidth,
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                child: Text(
                                  subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: compact ? 11.5 : 12.5,
                                    height: compact ? 1.25 : 1.35,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: delayText == null
                                    ? const SizedBox.shrink()
                                    : Text(
                                        delayText!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: delayStyle,
                                      ),
                              ),
                            ),
                          ],
                        );
                      },
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: protocol == null
                              ? const SizedBox.shrink()
                              : Text(
                                  protocol,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: protocolStyle,
                                ),
                        ),
                        if (delayText != null) ...[
                          const SizedBox(width: 12),
                          Text(
                            delayText!,
                            maxLines: 1,
                            style: delayStyle,
                          ),
                        ],
                      ],
                    ),
            ),
          ] else ...[
            SizedBox(height: compact ? 4 : 8),
            Text('', maxLines: 1, style: protocolStyle),
          ],
        ],
      ),
    );
  }
}

Color proxyNodeDelayColor(BuildContext context, int? delay) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  if (delay == null) return colors.onSurfaceVariant;
  if (delay <= 500) {
    return dark ? const Color(0xFF28B978) : const Color(0xFF1F8F5C);
  }
  if (delay <= 1000) {
    return dark ? const Color(0xFFE5A93B) : const Color(0xFFB78018);
  }
  return colors.error;
}

String? formatProxyNodeEndpoint(Map<String, dynamic>? node) {
  if (node == null) return null;
  var server = node['server']?.toString().trim() ?? '';
  var port = node['port']?.toString().trim() ?? '';
  if (port.isEmpty) {
    port = (node['ports'] ?? node['port-range'])?.toString().trim() ?? '';
  }
  if (server.isEmpty && node['peers'] is List) {
    for (final peer in node['peers'] as List) {
      if (peer is Map) {
        server = peer['server']?.toString().trim() ?? '';
        port = peer['port']?.toString().trim() ?? '';
        if (server.isNotEmpty) break;
      }
    }
  }
  if (server.isEmpty) return null;
  if (port.isEmpty) return server;
  return '$server : $port';
}

String? formatProxyNodeProtocol(Map<String, dynamic>? node) {
  if (node == null) return null;
  final type = node['type']?.toString().trim() ?? '';
  if (type.isEmpty) return null;
  final protocol = manualNodeProtocolLabel(type);
  var network = node['network']?.toString().trim().toLowerCase() ?? '';
  if (network == 'ws' &&
      (node['ws-opts'] as Map?)?['v2ray-http-upgrade'] == true) {
    network = 'httpupgrade';
  }
  if (network.isEmpty || network == 'tcp') return protocol;
  return '$protocol / $network';
}

Future<void> showAddNodeDialog(
  BuildContext context, {
  required Future<void> Function(String link) onSave,
  VoidCallback? onManual,
  Future<String?> Function() onReadFile = pickNodeInputFile,
}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _AddNodeDialog(
        onSave: onSave,
        onManual: onManual,
        onReadFile: onReadFile,
      ),
    );

class _AddNodeDialog extends StatefulWidget {
  const _AddNodeDialog({
    required this.onSave,
    required this.onManual,
    required this.onReadFile,
  });

  final Future<void> Function(String link) onSave;
  final VoidCallback? onManual;
  final Future<String?> Function() onReadFile;

  @override
  State<_AddNodeDialog> createState() => _AddNodeDialogState();
}

class _AddNodeDialogState extends State<_AddNodeDialog> {
  final _controller = TextEditingController();
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: DialogTypography(
          child: AlertDialog(
            alignment: Alignment.center,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            title: const UiText('添加节点'),
            titleTextStyle: pulseDialogTitleStyle(context),
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            scrollable: true,
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            content: SizedBox(
              width: 400,
              child: TextField(
                controller: _controller,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontSize: 14, height: 1.45),
                enabled: !_saving,
                minLines: 1,
                maxLines: 6,
                decoration:
                    managementFieldDecoration(context, '节点链接或 Mihomo YAML')
                        .copyWith(
                  errorText: context.trOptional(_error),
                  errorMaxLines: 8,
                  errorStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.45,
                        color: Theme.of(context).colorScheme.error,
                      ),
                ),
              ),
            ),
            actions: [
              TextButtonTheme(
                data: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontSize: 14,
                          height: 1.45,
                          fontWeight: FontWeight.normal,
                        ),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    TextButton(
                      onPressed: widget.onManual == null || _saving
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.onManual!();
                            },
                      child: const UiText('手动'),
                    ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () async {
                              setState(() {
                                _saving = true;
                                _error = null;
                              });
                              try {
                                final content = await widget.onReadFile();
                                if (!mounted) return;
                                if (content != null) {
                                  _controller.text = content;
                                }
                              } catch (_) {
                                if (mounted) {
                                  _error =
                                      '无法读取节点文件，请选择 UTF-8 编码的 YAML 文件（最多 8 MiB）';
                                }
                              } finally {
                                if (mounted) setState(() => _saving = false);
                              }
                            },
                      child: const UiText('文件'),
                    ),
                    TextButton(
                      onPressed:
                          _saving ? null : () => Navigator.of(context).pop(),
                      child: const UiText('取消'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        textStyle:
                            Theme.of(context).textTheme.labelLarge?.copyWith(
                                  fontSize: 14,
                                  height: 1.45,
                                  fontWeight: FontWeight.normal,
                                ),
                      ),
                      onPressed: _saving
                          ? null
                          : () async {
                              setState(() {
                                _saving = true;
                                _error = null;
                              });
                              try {
                                await widget.onSave(_controller.text.trim());
                                if (!context.mounted) return;
                                setState(() => _saving = false);
                                Navigator.of(context).pop();
                              } catch (failure) {
                                if (mounted) {
                                  setState(() {
                                    _saving = false;
                                    _error = failure.toString();
                                  });
                                }
                              }
                            },
                      child: const UiText('保存'),
                    ),
                  ].map((button) => Expanded(child: button)).toList(),
                ),
              ),
            ],
          ),
        ),
      );
}
