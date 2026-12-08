/**
 * Hold-mode (isometric) tests with deterministic synthetic PoseFrames:
 * a side-view prone stick figure whose elbow bend and hip sag are parameters.
 */
import { describe, expect, it } from "vitest";
import { ExerciseAnalyzer, type LiveState } from "../src/analysis/analyzer";
import { HoldMonitor } from "../src/reps/hold";
import { EXERCISES } from "../src/exercises";
import type { LandmarkName } from "../src/core/landmarks";
import type { CameraMetadata, LandmarkSet, PoseFrame } from "../src/core/types";

const META: CameraMetadata = { width: 1280, height: 720, mirrored: false, facing: "environment", rotation: 0 };
const ASPECT = 1280 / 720;

/** Side-view prone figure (push-up / plank like). elbowDeg sets the elbow angle. */
function proneFrame(t: number, elbowDeg: number, hipSag = 0): PoseFrame {
  const S: [number, number] = [0.3, 0.58];
  const W: [number, number] = [0.3, 0.78];
  const sw = Math.hypot(W[0] - S[0], W[1] - S[1]);
  const h = (sw / 2) / Math.tan(((elbowDeg / 2) * Math.PI) / 180);
  const E: [number, number] = [(S[0] + W[0]) / 2 + h, (S[1] + W[1]) / 2];
  const base: [string, [number, number], number][] = [
    ["Shoulder", S, 0.95],
    ["Elbow", E, 0.95],
    ["Wrist", W, 0.95],
    ["Hip", [0.55, 0.632 + hipSag], 0.95],
    ["Knee", [0.72, 0.65], 0.95],
    ["Ankle", [0.87, 0.7], 0.95],
    ["Heel", [0.9, 0.72], 0.9],
    ["FootIndex", [0.93, 0.74], 0.9],
    ["Ear", [0.27, 0.52], 0.9],
    ["Eye", [0.26, 0.51], 0.9],
    ["Index", [0.3, 0.8], 0.9],
  ];
  const lm: LandmarkSet = {};
  for (const [name, [x, y], v] of base) {
    lm[`left${name}` as LandmarkName] = { x: x / ASPECT, y, visibility: v, z: -0.1 };
    lm[`right${name}` as LandmarkName] = { x: (x - 0.01) / ASPECT, y: y - 0.005, visibility: v * 0.65, z: 0.1 };
  }
  lm.nose = { x: 0.28 / ASPECT, y: 0.52, visibility: 0.9, z: -0.15 };
  return { timestamp: t, landmarks: lm, modelConfidence: 0.95, cameraMetadata: META, source: "synthetic" };
}

const DT = 1000 / 30;

function feed(a: ExerciseAnalyzer, frames: PoseFrame[]): LiveState {
  let s!: LiveState;
  for (const f of frames) s = a.processFrame(f);
  return s;
}

function seq(start: number, parts: [number, number, number][], elbow0 = 160): PoseFrame[] {
  // parts: [durationMs, elbowDeg, hipSag]
  const frames: PoseFrame[] = [];
  let t = start;
  for (const [ms, deg, sag] of parts) {
    for (let k = 0; k < ms / DT; k++) {
      frames.push(proneFrame(t, deg, sag));
      t += DT;
    }
  }
  return frames;
}

describe("HoldMonitor", () => {
  it("measures holds and pauses on tracking loss", () => {
    const h = new HoldMonitor();
    expect(h.update(0, true).active).toBe(true);
    expect(h.update(1000, true).currentMs).toBe(1000);
    const done = h.update(1500, false);
    expect(done.active).toBe(false);
    expect(done.totalMs).toBe(1500);
    expect(done.count).toBe(1);
    // resume -> a second hold
    expect(h.update(2000, true).count).toBe(2);
    const fin = h.flush(3000);
    expect(fin.totalMs).toBe(2500);
    expect(fin.longestMs).toBe(1500);
  });
});

describe("hold tracking in the analyzer (SYNTHETIC plank)", () => {
  it("detects entering the position and measures hold time without reps", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["plank"]! });
    // ~2 s of stillness for calibration, then ~3 s of holding.
    const s = feed(a, seq(0, [[2000, 160, 0], [3000, 160, 0]]));
    expect(s.status).toBe("analysing");
    expect(s.holdActive).toBe(true);
    expect(s.repCount).toBe(0);
    const r = a.endSet();
    expect(r.repetitionCount).toBe(0);
    expect(r.holdCount).toBeGreaterThanOrEqual(1);
    expect(r.holdMs).toBeGreaterThan(2000);
  });

  it("fires live rules while the hold degrades (hip sag)", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["plank"]! });
    const frames = seq(0, [[2000, 160, 0], [2000, 160, 0], [2500, 160, 0.15]]);
    const s = feed(a, frames);
    const r = a.endSet();
    expect(s.currentErrors.length + r.detectedErrors.length).toBeGreaterThan(0);
    expect(r.detectedErrors.some((e) => e.type.startsWith("plank_"))).toBe(true);
  });

  it("exposes affected joints on hold errors for skeleton coloring", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["plank"]! });
    feed(a, seq(0, [[2000, 160, 0], [1500, 160, 0], [2500, 160, 0.15]]));
    const r = a.endSet();
    const err = r.detectedErrors.find((e) => e.type.startsWith("plank_"));
    expect(err).toBeDefined();
  });
});

describe("imported rep profile end-to-end (SYNTHETIC push-up)", () => {
  it("counts push-ups from the imported def with the posture gate satisfied", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["push-up"]! });
    const frames: PoseFrame[] = [];
    frames.push(...seq(0, [[2000, 155, 0]]));
    let t = frames[frames.length - 1]!.timestamp;
    for (let rep = 0; rep < 3; rep++) {
      // lower 155 -> 78 over ~700 ms (filter lag: aim below the 85 low band)
      for (let k = 0; k <= 20; k++) {
        const deg = 155 - (77 * k) / 20;
        frames.push(proneFrame(t, deg));
        t += DT;
      }
      frames.push(...seq(t, [[600, 78, 0]]));
      t = frames[frames.length - 1]!.timestamp;
      for (let k = 0; k <= 20; k++) {
        const deg = 78 + (82 * k) / 20;
        frames.push(proneFrame(t, deg));
        t += DT;
      }
      frames.push(...seq(t, [[700, 160, 0]]));
      t = frames[frames.length - 1]!.timestamp;
    }
    feed(a, frames);
    const r = a.endSet();
    expect(r.repetitionCount).toBe(3);
    // Experimental profile: no numeric technique score is published.
    expect(r.averageTechniqueScore).toBeNull();
    expect(r.experimental).toBe(true);
    expect(r.profileVersion).toBeDefined();
  });
});
