import 'package:flutter/painting.dart';

import 'remote_icon_cache.dart';

/// Budgets apply to reusable entries only. Images still on screen stay live.
class ClientMemory {
  String _profile = 'balanced';
  bool _hidden = false;

  void apply(String profile, {required bool hidden}) {
    _profile = profile;
    _hidden = hidden;
    final (megabytes, icons) = switch (profile) {
      'performance' => (64, maxRemoteIconMemoryEntries),
      'balanced' => (32, 32),
      _ => (16, 16),
    };
    final divisor = hidden ? 4 : 1;
    PaintingBinding.instance.imageCache.maximumSizeBytes =
        megabytes * 1024 * 1024 ~/ divisor;
    RemoteIconCache.instance
      ..setCapacity(icons ~/ divisor)
      ..suspendDownloads(hidden);
  }

  void update(String profile) {
    if (_profile != profile) apply(profile, hidden: _hidden);
  }

  void lifecycle(bool hidden) {
    if (hidden != _hidden) apply(_profile, hidden: hidden);
  }

  void pressure() {
    // PaintingBinding already evicts Flutter's image cache under pressure.
    RemoteIconCache.instance.releaseMemory();
  }
}
