import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/delay_test_queue.dart';

void main() {
  test('overlapping group joins a node and tests only missing keys', () async {
    final queue = DelayTestQueue();
    final gate = Completer<void>();
    final started = <String>[];
    final single = queue.schedule('A', () => gate.future);
    final group = queue.scheduleGroup(
        {'A', 'B'},
        () async => fail('must not probe A twice'),
        (key) => queue.schedule(key, () async => started.add(key)));
    expect(started, ['B']);
    gate.complete();
    await Future.wait([group, single]);
    expect(queue.contains('A'), isFalse);
    expect(queue.contains('B'), isFalse);
  });

  test(
      'cancel discards queued batches and late completions cannot release a new queue',
      () async {
    final old = DelayTestQueue(concurrency: 1);
    final first = Completer<void>();
    final batch = old.scheduleGroup({'A', 'B'}, () => first.future,
        (_) async => fail('unexpected fallback'));
    final joined = old.schedule('B', () async => fail('duplicate request'));
    final queued = old.scheduleGroup(
        {'C', 'D'},
        () async => fail('cancelled batch ran'),
        (_) async => fail('unexpected fallback'));
    old.dispose();
    await queued;
    final current = DelayTestQueue();
    final next = Completer<void>();
    final pending = current.schedule('A', () => next.future);
    first.complete();
    await Future.wait([batch, joined]);
    expect(current.contains('A'), isTrue);
    next.complete();
    await pending;
    expect(current.contains('A'), isFalse);
  });
}
