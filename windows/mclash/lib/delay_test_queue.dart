import 'dart:async';
import 'dart:collection';

/// Shares duplicate requests and limits concurrent controller health checks.
class DelayTestQueue {
  DelayTestQueue({this.concurrency = 4}) : assert(concurrency > 0);

  final int concurrency;
  final _pending = Queue<({Set<String> keys, Future<void> Function() run})>();
  final _requests = <String, Completer<void>>{};
  var _active = 0;
  var _disposed = false;

  Future<void> schedule(String key, Future<void> Function() run) {
    if (_disposed) return Future<void>.value();
    final existing = _requests[key];
    if (existing != null) return existing.future;
    return _enqueue({key}, run);
  }

  bool contains(String key) => _requests.containsKey(key);

  Future<void> waitFor(String key) =>
      _requests[key]?.future ?? Future<void>.value();

  /// A group HTTP request cannot exclude an already running node. In that
  /// case join existing probes and schedule only the missing members.
  Future<void> scheduleGroup(Set<String> keys, Future<void> Function() run,
      Future<void> Function(String) probe) async {
    if (_disposed || keys.isEmpty) return;
    if (keys.any(contains)) {
      await Future.wait(
          [for (final key in keys) _requests[key]?.future ?? probe(key)]);
    } else {
      await _enqueue(keys, run);
    }
  }

  Future<void> _enqueue(Set<String> keys, Future<void> Function() run) {
    final result = Completer<void>();
    for (final key in keys) {
      _requests[key] = result;
    }
    _pending.add((keys: keys, run: run));
    _drain();
    return result.future;
  }

  void _drain() {
    while (!_disposed && _active < concurrency && _pending.isNotEmpty) {
      final task = _pending.removeFirst();
      final result = _requests[task.keys.first]!;
      _active++;
      unawaited(() async {
        try {
          await task.run();
          result.complete();
        } catch (error, stack) {
          result.completeError(error, stack);
        } finally {
          for (final key in task.keys) {
            _requests.remove(key);
          }
          _active--;
          _drain();
        }
      }());
    }
  }

  void dispose() {
    _disposed = true;
    while (_pending.isNotEmpty) {
      final task = _pending.removeFirst();
      final result = _requests[task.keys.first]!;
      for (final key in task.keys) {
        _requests.remove(key);
      }
      result.complete();
    }
  }
}
