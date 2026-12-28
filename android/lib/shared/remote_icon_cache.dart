import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const maxRemoteIconBytes = 512 * 1024;
const maxRemoteIconDiskCacheBytes = 16 * 1024 * 1024;
const maxRemoteIconMemoryEntries = 64;

typedef RemoteIconProxyResolver = Future<int?> Function();

class CachedRemoteIcon {
  const CachedRemoteIcon({required this.bytes, required this.isSvg});

  final Uint8List bytes;
  final bool isSvg;
}

class RemoteIconCache {
  RemoteIconCache._();

  static final RemoteIconCache instance = RemoteIconCache._();

  int _capacity = maxRemoteIconMemoryEntries;

  void setCapacity(int entries) {
    _capacity = entries.clamp(0, maxRemoteIconMemoryEntries);
    _trim();
  }

  void _trim() {
    while (_memory.length > _capacity) {
      _memory.remove(_memory.keys.first);
    }
  }

  void releaseMemory() => _memory.clear();

  Completer<void>? _resume;
  Future<int?>? _resolvingPort;

  void suspendDownloads(bool hidden) {
    if (hidden) {
      _resume ??= Completer<void>();
    } else {
      _resume?.complete();
      _resume = null;
    }
  }

  void detach(RemoteIconProxyResolver resolver) {
    if (_proxyResolver != resolver) return;
    _proxyResolver = null;
    _resolvingPort = null;
    suspendDownloads(false);
  }

  Future<int?> _resolvePort(RemoteIconProxyResolver resolver) {
    // Multiple icons in a frame share a runtime config read, never a cached port.
    late final Future<int?> task;
    task = resolver().whenComplete(() {
      if (identical(_resolvingPort, task)) _resolvingPort = null;
    });
    return task;
  }

  RemoteIconProxyResolver? _proxyResolver;
  Directory? _cacheDirectory;
  final LinkedHashMap<String, CachedRemoteIcon> _memory = LinkedHashMap();
  final Map<String, Future<CachedRemoteIcon?>> _inFlight = {};

  void configure({
    RemoteIconProxyResolver? proxyResolver,
    Directory? cacheDirectory,
  }) {
    if (proxyResolver != null && proxyResolver != _proxyResolver) {
      _proxyResolver = proxyResolver;
      _resolvingPort = null;
    }
    if (cacheDirectory != null) _cacheDirectory = cacheDirectory;
  }

  CachedRemoteIcon? peekMemory(String url) {
    final existing = _memory.remove(url);
    if (existing != null) _memory[url] = existing;
    return existing;
  }

  Future<CachedRemoteIcon?> load(String url) {
    final cached = peekMemory(url);
    if (cached != null) return Future<CachedRemoteIcon?>.value(cached);
    final inflight = _inFlight[url];
    if (inflight != null) return inflight;
    final task = _loadInternal(url).whenComplete(() {
      _inFlight.remove(url);
    });
    _inFlight[url] = task;
    return task;
  }

  Future<CachedRemoteIcon?> _loadInternal(String url) async {
    final diskHit = await _readFromDisk(url);
    if (diskHit != null) {
      _putMemory(url, diskHit);
      return diskHit;
    }
    int? proxyPort;
    do {
      while (_resume != null) {
        await _resume!.future;
      }
      final resolver = _proxyResolver;
      if (resolver == null) return null;
      try {
        proxyPort = await (_resolvingPort ??= _resolvePort(resolver));
        if (_proxyResolver != resolver) return null;
      } catch (_) {
        return null;
      }
    } while (_resume != null);
    // Strictly require active local proxy; never fall back to direct.
    if (proxyPort == null || proxyPort < 1 || proxyPort > 65535) return null;
    final fetched = await _downloadViaProxy(url, proxyPort);
    if (fetched == null) return null;
    _putMemory(url, fetched);
    await _writeToDisk(url, fetched);
    return fetched;
  }

  void _putMemory(String url, CachedRemoteIcon icon) {
    _memory.remove(url);
    _memory[url] = icon;
    _trim();
  }

  Directory _resolveCacheDir() {
    final configured = _cacheDirectory;
    if (configured != null) return configured;
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}mclash_remote_icons',
    );
  }

  String _cacheKey(String url) {
    // Stable FNV-1a 64-bit hex digest without adding third-party crypto packages.
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final byte in utf8.encode(url)) {
      h1 = ((h1 ^ byte) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ byte) * 0x85ebca6b) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  Future<CachedRemoteIcon?> _readFromDisk(String url) async {
    try {
      final dir = _resolveCacheDir();
      if (!await dir.exists()) return null;
      final key = _cacheKey(url);
      for (final isSvg in const [false, true]) {
        final ext = isSvg ? 'svg' : 'img';
        final file = File('${dir.path}${Platform.pathSeparator}$key.$ext');
        if (!await file.exists()) continue;
        final length = await file.length();
        if (length <= 0 || length > maxRemoteIconBytes) {
          await file.delete();
          continue;
        }
        final bytes = await file.readAsBytes();
        if (_looksValid(bytes, isSvg)) {
          return CachedRemoteIcon(bytes: bytes, isSvg: isSvg);
        }
        await file.delete();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _writeToDisk(String url, CachedRemoteIcon icon) async {
    try {
      final dir = _resolveCacheDir();
      await dir.create(recursive: true);
      final key = _cacheKey(url);
      final ext = icon.isSvg ? 'svg' : 'img';
      final target = File('${dir.path}${Platform.pathSeparator}$key.$ext');
      final temp = File(
        '${target.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await temp.writeAsBytes(icon.bytes, flush: true);
        if (await target.exists()) await target.delete();
        await temp.rename(target.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      await _evictDiskCacheIfNeeded(dir);
    } catch (_) {
      // Cache write errors must never fail icon rendering.
    }
  }

  Future<void> _evictDiskCacheIfNeeded(Directory dir) async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        entries.add((file: entity, size: stat.size, modified: stat.modified));
      }
      if (total <= maxRemoteIconDiskCacheBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= maxRemoteIconDiskCacheBytes) break;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<CachedRemoteIcon?> _downloadViaProxy(String url, int proxyPort) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    try {
      final request =
          await client.getUrl(uri).timeout(const Duration(seconds: 8));
      request.headers.set(HttpHeaders.userAgentHeader, 'Mclash');
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      if (response.contentLength > maxRemoteIconBytes) {
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        if (builder.length + chunk.length > maxRemoteIconBytes) {
          return null;
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return null;
      final contentType =
          (response.headers.contentType?.mimeType ?? '').toLowerCase();
      final isSvg = contentType.contains('svg') ||
          uri.path.toLowerCase().endsWith('.svg') ||
          _looksLikeSvg(bytes);
      if (!_looksValid(bytes, isSvg)) return null;
      return CachedRemoteIcon(bytes: bytes, isSvg: isSvg);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static bool _looksLikeSvg(Uint8List bytes) {
    final head = utf8
        .decode(bytes.sublist(0, bytes.length < 256 ? bytes.length : 256),
            allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    return head.startsWith('<svg') ||
        (head.startsWith('<?xml') && head.contains('<svg'));
  }

  static bool _looksValid(Uint8List bytes, bool isSvg) {
    if (bytes.isEmpty || bytes.length > maxRemoteIconBytes) return false;
    if (isSvg) return _looksLikeSvg(bytes);
    // Reject HTML error pages masquerading as images.
    final head = utf8
        .decode(bytes.sublist(0, bytes.length < 64 ? bytes.length : 64),
            allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    if (head.startsWith('<!doctype') || head.startsWith('<html')) return false;
    return true;
  }

  void clearMemoryForTest() {
    _memory.clear();
    _inFlight.clear();
  }
}
