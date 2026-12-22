import 'manual_node_dialog.dart';
import 'manual_node_edit.dart';
import 'package:flutter/services.dart';
import 'node_input_file.dart';
import 'dialog_typography.dart';
import 'proxy_edit_access.dart';
import 'management_style.dart';
import 'add_action_button.dart';
import 'package:flutter/material.dart';
import 'glass_style.dart';

class AddNodePage extends StatefulWidget {
  const AddNodePage({
    super.key,
    required this.nodes,
    required this.onDelete,
    required this.onSave,
    this.onReorder,
    this.onReadNode,
    this.onSaveNode,
    this.onReadFile = pickNodeInputFile,
  });

  final Future<String?> Function() onReadFile;
  final Future<(Map<String, dynamic>?, String)> Function(String? name)?
      onReadNode;
  final Future<List<String>> Function(
      Map<String, dynamic> node, Map<String, dynamic>? original)? onSaveNode;
  final List<String> nodes;
  final Future<List<String>> Function(List<String> order)? onReorder;
  final Future<List<String>> Function(String name) onDelete;
  final Future<List<String>> Function(String link) onSave;

  @override
  State<AddNodePage> createState() => _AddNodePageState();
}

class _AddNodePageState extends State<AddNodePage> {
  final _controller = TextEditingController();
  late List<String> _nodes = List<String>.from(widget.nodes);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _change(Future<List<String>> Function() action) async {
    if (!ProxyEditAccess.allowed(context)) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final nodes = await action();
      if (!mounted) return;
      setState(() => _nodes = nodes);
    } catch (failure) {
      if (mounted) setState(() => _error = failure.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showNodeEditor([String? name]) async {
    final read = widget.onReadNode;
    final save = widget.onSaveNode;
    if (read == null || save == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final (original, host) = await read(name);
      if (!mounted) return;
      setState(() => _saving = false);
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (_) => ManualNodeDialog(
                  original: original,
                  canEdit: ProxyEditAccess.allowed,
                  host: host,
                  onSave: (node) async {
                    final nodes = await save(node, original);
                    if (mounted) setState(() => _nodes = nodes);
                  },
                )),
      );
    } on FormatException catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取节点');
    } finally {
      if (mounted && _saving) setState(() => _saving = false);
    }
  }

  Future<void> _shareNode(String name) async {
    if (_saving || widget.onReadNode == null) return;
    setState(() => _error = null);
    try {
      final (node, _) = await widget.onReadNode!(name);
      if (!mounted || node == null) return;
      final link = manualNodeShareLink(node);
      if (link == null) {
        setState(() => _error = '当前节点的参数无法用链接完整表示');
        return;
      }
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('节点链接已复制，包含节点连接信息')),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法复制节点链接');
    }
  }

  Future<void> _add() async {
    _controller.clear();
    String? error;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ProxyEditAccess.inherit(
          context,
          (context) => StatefulBuilder(
                builder: (context, update) => PopScope(
                  canPop: !_saving,
                  child: DialogTypography(
                      child: AlertDialog(
                    alignment: Alignment.center,
                    insetPadding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 24),
                    title: const Text('添加节点'),
                    titleTextStyle: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(
                            fontSize: 18,
                            height: 1.45,
                            fontWeight: FontWeight.w600),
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
                        enabled: ProxyEditAccess.allowed(context) && !_saving,
                        minLines: 1,
                        maxLines: 6,
                        decoration: managementFieldDecoration(
                                context, '节点链接或 Mihomo YAML')
                            .copyWith(
                                errorText: error,
                                errorMaxLines: 8,
                                errorStyle: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                        fontSize: 12,
                                        height: 1.45,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error)),
                      ),
                    ),
                    actions: [
                      TextButtonTheme(
                        data: TextButtonThemeData(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            textStyle: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  fontSize: 14,
                                  height: 1.45,
                                  fontWeight: FontWeight.normal,
                                ),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            TextButton(
                              onPressed: widget.onSaveNode == null ||
                                      widget.onReadNode == null ||
                                      _saving ||
                                      !ProxyEditAccess.allowed(context)
                                  ? null
                                  : () {
                                      Navigator.of(context).pop();
                                      _showNodeEditor();
                                    },
                              child: const Text('手动'),
                            ),
                            TextButton(
                              onPressed:
                                  _saving || !ProxyEditAccess.allowed(context)
                                      ? null
                                      : () async {
                                          setState(() => _saving = true);
                                          update(() => error = null);
                                          try {
                                            final content =
                                                await widget.onReadFile();
                                            if (!context.mounted) return;
                                            if (content != null) {
                                              _controller.text = content;
                                            }
                                          } catch (_) {
                                            if (context.mounted) {
                                              update(() => error =
                                                  '无法读取节点文件，请选择 UTF-8 编码的 YAML 文件（最多 8 MiB）');
                                            }
                                          } finally {
                                            if (mounted) {
                                              setState(() => _saving = false);
                                            }
                                            if (context.mounted) update(() {});
                                          }
                                        },
                              child: const Text('文件'),
                            ),
                            TextButton(
                              onPressed: _saving
                                  ? null
                                  : () => Navigator.of(context).pop(),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                                style: MiuixTheme.saveButtonStyle(
                                    context,
                                    FilledButton.styleFrom(
                                        minimumSize: const Size(0, 44),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 2),
                                        textStyle: Theme.of(context)
                                            .textTheme
                                            .labelLarge
                                            ?.copyWith(
                                                fontSize: 14,
                                                height: 1.45,
                                                fontWeight:
                                                    FontWeight.normal))),
                                onPressed: !ProxyEditAccess.allowed(context) ||
                                        _saving
                                    ? null
                                    : () async {
                                        setState(() => _saving = true);
                                        update(() => error = null);
                                        try {
                                          final nodes = await widget
                                              .onSave(_controller.text.trim());
                                          if (!mounted) return;
                                          setState(() {
                                            _nodes = nodes;
                                            _saving = false;
                                          });
                                          if (context.mounted) {
                                            Navigator.of(context).pop();
                                          }
                                        } catch (failure) {
                                          if (mounted) {
                                            setState(() => _saving = false);
                                          }
                                          if (context.mounted) {
                                            update(() =>
                                                error = failure.toString());
                                          }
                                        }
                                      },
                                child: const Text('保存')),
                          ].map((button) => Expanded(child: button)).toList(),
                        ),
                      ),
                    ],
                  )),
                ),
              )),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(title: Text('添加节点（${_nodes.length}）')),
          floatingActionButtonLocation: managementAddButtonLocation(context),
          floatingActionButton: AddActionButton(
              tooltip: '添加节点',
              onPressed:
                  !ProxyEditAccess.allowed(context) || _saving ? null : _add),
          body: ManagementBody(
            child: Column(children: [
              if (_saving) const LinearProgressIndicator(),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              if (_nodes.isEmpty) const Text('暂无手动节点'),
              Expanded(
                  child: ReorderableListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 168),
                buildDefaultDragHandles: false,
                // Keep compatibility with Flutter 3.32 CI.
                // ignore: deprecated_member_use
                onReorder: (oldIndex, newIndex) {
                  if (_saving ||
                      widget.onReorder == null ||
                      !ProxyEditAccess.allowed(context)) {
                    return;
                  }
                  if (newIndex > oldIndex) newIndex--;
                  if (oldIndex == newIndex) return;
                  final order = [..._nodes];
                  order.insert(newIndex, order.removeAt(oldIndex));
                  _change(() => widget.onReorder!(order));
                },
                children: [
                  for (var i = 0; i < _nodes.length; i++)
                    ManagementCard(
                      key: ValueKey(_nodes[i]),
                      child: ListTile(
                        title: Text(_nodes[i]),
                        trailing:
                            Row(mainAxisSize: MainAxisSize.min, children: [
                          if (widget.onReadNode != null)
                            PopupMenuButton<String>(
                              tooltip: '节点操作',
                              enabled: !_saving,
                              onSelected: (action) {
                                if (action == 'edit') {
                                  _showNodeEditor(_nodes[i]);
                                } else {
                                  _shareNode(_nodes[i]);
                                }
                              },
                              itemBuilder: (context) => [
                                if (widget.onSaveNode != null)
                                  PopupMenuItem(
                                    value: 'edit',
                                    enabled: ProxyEditAccess.allowed(context),
                                    child: const Text('编辑'),
                                  ),
                                const PopupMenuItem(
                                  value: 'share',
                                  child: Text('复制节点链接'),
                                ),
                              ],
                            ),
                          ManagementDeleteButton(
                            tooltip: '删除手动节点',
                            onPressed: _saving ||
                                    !ProxyEditAccess.allowed(context)
                                ? null
                                : () =>
                                    _change(() => widget.onDelete(_nodes[i])),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            enabled: !_saving &&
                                widget.onReorder != null &&
                                ProxyEditAccess.allowed(context),
                            child: const SizedBox(
                                width: 48,
                                height: 48,
                                child: Icon(Icons.drag_handle)),
                          ),
                        ]),
                      ),
                    ),
                ],
              )),
            ]),
          ),
        ),
      );
}
