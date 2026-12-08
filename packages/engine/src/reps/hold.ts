/**
 * Tracks isometric "hold" exercises (plank, side plank, dead hang, stretches):
 * detects entering the position, measures how long it is held and ends the
 * current hold when tracking or posture is lost. Not simulated as a rep.
 */

export interface HoldState {
  /** A hold is currently open. */
  active: boolean;
  /** Duration of the currently open hold (0 when inactive). */
  currentMs: number;
  /** Finished holds + the currently open one. */
  totalMs: number;
  longestMs: number;
  count: number;
}

export class HoldMonitor {
  private since: number | null = null;
  private done = 0;
  private longest = 0;
  private count = 0;

  update(ts: number, inPosition: boolean): HoldState {
    if (inPosition && this.since === null) {
      this.since = ts;
      this.count++;
    } else if (!inPosition && this.since !== null) {
      const seg = ts - this.since;
      this.done += seg;
      if (seg > this.longest) this.longest = seg;
      this.since = null;
    }
    return this.state(ts);
  }

  /** Closes any open hold (e.g. at set end). */
  flush(ts: number): HoldState {
    return this.update(ts, false);
  }

  state(ts: number): HoldState {
    const cur = this.since !== null ? ts - this.since : 0;
    return { active: this.since !== null, currentMs: cur, totalMs: this.done + cur, longestMs: this.longest, count: this.count };
  }
}
