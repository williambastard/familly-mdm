import 'dart:async';
import 'dart:math' show max;

// A delayed frame must catch up to the sample, without accumulating timer drift.
// A scheduled wake-up is also a lower bound when the clock has coarse precision.
class CountdownTicker {
  final _watch = Stopwatch();
  Timer? _timer;
  int elapsed = 0;

  void start({
    int initial = 0,
    required int? Function(int elapsed) nextDelay,
    required void Function() redraw,
  }) {
    cancel();
    _watch
      ..reset()
      ..start();
    elapsed = initial;
    void schedule() {
      final delay = nextDelay(elapsed);
      if (delay == null) return;
      final target = elapsed + max<int>(1, delay);
      _timer = Timer(Duration(milliseconds: target - elapsed), () {
        elapsed = max(target, initial + _watch.elapsedMilliseconds);
        redraw();
        schedule();
      });
    }

    schedule();
  }

  void cancel() {
    _timer?.cancel();
    _watch.stop();
    elapsed = 0;
  }
}

// Remaining time rounds up. Wake when the displayed second actually changes.
int nextSecond(int remaining) => (remaining - 1) % 1000 + 1;

// Native Android snapshots may have waited in the platform channel.
int sampleAge(Object? sampledAt) => sampledAt is int
    ? max(0, DateTime.now().millisecondsSinceEpoch - sampledAt)
    : 0;
