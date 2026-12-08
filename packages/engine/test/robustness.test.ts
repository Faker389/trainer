/**
 * Robustness: camera change (sceneCut), tracking loss, old-def compatibility
 * and low-visibility input — deterministic synthetic PoseFrames.
 */
import { describe, expect, it } from "vitest";
import { ExerciseAnalyzer, type LiveState } from "../src/analysis/analyzer";
import { EXERCISES } from "../src/exercises";
import type { LandmarkName } from "../src/core/landmarks";
import type { CameraMetadata, LandmarkSet, PoseFrame } from "../src/core/types";

const META: CameraMetadata = { width: 1280, height: 720, mirrored: false, facing: "environment", rotation: 0 };
const ASPECT = 1280 / 720;
const DT = 1000 / 30;

function proneFrame(t: number, elbowDeg: number, meta: CameraMetadata = META): PoseFrame {
  const S: [number, number] = [0.3, 0.58];
  const W: [number, number] = [0.3, 0.78];
  const sw = Math.hypot(W[0] - S[0], W[1] - S[1]);
  const h = (sw / 2) / Math.tan(((elbowDeg / 2) * Math.PI) / 180);
  const E: [number, number] = [(S[0] + W[0]) / 2 + h, (S[1] + W[1]) / 2];
  const base: [string, [number, number], number][] = [
    ["Shoulder", S, 0.95],
    ["Elbow", E, 0.95],
    ["Wrist", W, 0.95],
    ["Hip", [0.55, 0.632], 0.95],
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
  return { timestamp: t, landmarks: lm, modelConfidence: 0.95, cameraMetadata: meta, source: "synthetic" };
}

function emptyFrame(t: number): PoseFrame {
  return { timestamp: t, landmarks: {}, modelConfidence: 0, cameraMetadata: META, source: "synthetic" };
}

/** Feeds one full push-up rep starting at timestamp t0; returns end time. */
function pushUpRep(a: ExerciseAnalyzer, t0: number): { t: number; last: LiveState } {
  let t = t0;
  let last!: LiveState;
  const step = (deg: number, ms: number) => {
    for (let k = 0; k < ms / DT; k++) {
      last = a.processFrame(proneFrame(t, deg));
      t += DT;
    }
  };
  for (let k = 0; k <= 20; k++) last = a.processFrame(proneFrame(t + (k * 700) / 20, 155 - (77 * k) / 20));
  t += 700;
  step(78, 600);
  for (let k = 0; k <= 20; k++) last = a.processFrame(proneFrame(t + (k * 700) / 20, 78 + (82 * k) / 20));
  t += 700;
  step(160, 700);
  return { t, last };
}

function calibrate(a: ExerciseAnalyzer, t0: number): number {
  let t = t0;
  for (let i = 0; i < 70; i++) {
    a.processFrame(proneFrame(t, 160));
    t += DT;
  }
  return t;
}

describe("robustness", () => {
  it("scene cut resets calibration but keeps completed reps", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["push-up"]! });
    let t = calibrate(a, 0);
    const r1 = pushUpRep(a, t);
    expect(r1.last.repCount).toBe(1);
    t = r1.t;

    // Simulate camera flip / scene change.
    const cut = proneFrame(t, 160, { ...META, facing: "user", sceneCut: true });
    const s = a.processFrame(cut);
    expect(s.repCount).toBe(1); // completed rep survives the cut
    t += DT;

    t = calibrate(a, t);
    const r2 = pushUpRep(a, t);
    expect(r2.last.repCount).toBe(2);
  });

  it("tracking loss pauses but does not zero the rep counter", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["push-up"]! });
    let t = calibrate(a, 0);
    const r1 = pushUpRep(a, t);
    expect(r1.last.repCount).toBe(1);
    t = r1.t;

    let s!: LiveState;
    for (let i = 0; i < 30; i++) {
      s = a.processFrame(emptyFrame(t));
      t += DT;
    }
    expect(s.status).toBe("no-person");
    expect(s.repCount).toBe(1); // counter not zeroed

    // Recover and count another rep.
    t = calibrate(a, t);
    const r2 = pushUpRep(a, t);
    expect(r2.last.repCount).toBe(2);
  });

  it("hand-written defs stay non-experimental rep-mode profiles", () => {
    for (const id of ["conventional-deadlift", "romanian-deadlift", "back-squat"]) {
      const d = EXERCISES[id];
      expect(d, id).toBeDefined();
      expect(d!.trackingMode ?? "reps").toBe("reps");
      expect(d!.experimental ?? false).toBe(false);
      expect(d!.repetition).toBeDefined();
      expect(d!.evaluationRules.length).toBeGreaterThan(0);
    }
  });

  it("low-visibility frames never reach analysing and never crash", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["push-up"]! });
    let t = 0;
    let s!: LiveState;
    for (let i = 0; i < 90; i++) {
      const f = proneFrame(t, 160);
      for (const k of Object.keys(f.landmarks)) f.landmarks[k as LandmarkName]!.visibility = 0.1;
      s = a.processFrame(f);
      t += DT;
    }
    expect(s.status).not.toBe("analysing");
    expect(s.currentErrors).toHaveLength(0);
    const report = a.endSet();
    expect(report.repetitionCount).toBe(0);
  });
});
