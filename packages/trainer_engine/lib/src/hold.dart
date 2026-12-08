/// Tracks isometric "hold" exercises (plank, side plank, dead hang, stretches):
/// detects entering the position, measures how long it is held and ends the
/// current hold when tracking or posture is lost. Not simulated as a rep.
/// Mirrors packages/engine/src/reps/hold.ts.
class HoldState {
  /// A hold is currently open.
  final bool active;

  /// Duration of the currently open hold (0 when inactive).
  final double currentMs;

  /// Finished holds + the currently open one.
  final double totalMs;
  final double longestMs;
  final int count;
  const HoldState({
    required this.active,
    required this.currentMs,
    required this.totalMs,
    required this.longestMs,
    required this.count,
  });
}

class HoldMonitor {
  double? _since;
  double _done = 0;
  double _longest = 0;
  int _count = 0;

  HoldState update(double ts, bool inPosition) {
    if (inPosition && _since == null) {
      _since = ts;
      _count++;
    } else if (!inPosition && _since != null) {
      final seg = ts - _since!;
      _done += seg;
      if (seg > _longest) _longest = seg;
      _since = null;
    }
    return state(ts);
  }

  /// Closes any open hold (e.g. at set end).
  HoldState flush(double ts) => update(ts, false);

  HoldState state(double ts) {
    final cur = _since != null ? ts - _since! : 0.0;
    return HoldState(
      active: _since != null,
      currentMs: cur,
      totalMs: _done + cur,
      longestMs: _longest,
      count: _count,
    );
  }
}
