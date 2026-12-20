import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mihomo_node_input.dart';
import 'proxy_group_icon.dart';

Future<String?> pickNodeInputFile() async {
  final path = await _pickInputFile(groupIcon: false);
  if (path == null) return null;
  try {
    return utf8.decode(
        await _boundedRead(path, maxNodeInputBytes, '节点文件过大（最多 8 MiB）'));
  } on FileSystemException {
    throw const FileSystemException('无法读取节点文件');
  }
}

Future<GroupIconFile?> pickGroupIconFile() async {
  final path = await _pickInputFile(groupIcon: true);
  if (path == null) return null;
  return (
    name: File(path).uri.pathSegments.last,
    bytes: await _boundedRead(path, maxGroupIconBytes, '图片超过 512 KiB')
  );
}

Future<Uint8List> _boundedRead(String path, int limit, String tooLarge) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in File(path).openRead()) {
    if (bytes.length + chunk.length > limit) throw FormatException(tooLarge);
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Future<String?> _pickInputFile({required bool groupIcon}) async {
  const script = r'''
Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'MCLASH_FILE_FILTER'
try {
  if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    [Console]::Out.WriteLine($dialog.FileName)
  }
} finally { $dialog.Dispose() }
''';
  final filter = groupIcon
      ? 'Images (*.png;*.jpg;*.jpeg;*.webp;*.svg)|*.png;*.jpg;*.jpeg;*.webp;*.svg'
      : 'Mihomo YAML (*.yaml;*.yml;*.txt)|*.yaml;*.yml;*.txt|All files (*.*)|*.*';
  final result = await Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-STA',
        '-Command',
        script.replaceFirst('MCLASH_FILE_FILTER', filter)
      ],
      stdoutEncoding: utf8);
  if (result.exitCode != 0) {
    throw FileSystemException(groupIcon ? '无法打开图片文件选择器' : '无法打开节点文件选择器');
  }
  final path = (result.stdout as String).trim();
  return path.isEmpty ? null : path;
}
