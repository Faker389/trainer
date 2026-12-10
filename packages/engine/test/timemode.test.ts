/**
 * Time-mode (free tracking) regression tests with a synthetic front-view figure.
 * Imported 'time' profiles (e.g. farmer-walk) declare live checks on the single
 * 'HOLD' phase; the analyzer must pass that phase to checkLive or they never
 * fire. Also covers: live errors are aggregated into the report and dropped
 * from currentErrors once the violation resolves.
 */
import { describe, expect, it } from "vitest";
import { ExerciseAnalyzer, type LiveState } from "../src/analysis/analyzer";
import { EXERCISES } from "../src/exercises";
import type { LandmarkName } from "../src/core/landmarks";
import type { CameraMetadata, LandmarkSet, PoseFrame } from "../src/core/types";

const META: CameraMetadata = { width: 1280, height: 720, mirrored: false, facing: "environment", rotation: 0 };
const ASPECT = 1280 / 720;
const DT = 1000 / 30;

/** Upright front-view figure; shoulderTilt lowers the LEFT shoulder in image space. */
function frontFrame(t: number, shoulderTilt = 0): PoseFrame {
  const lm: LandmarkSet = {};
  const put = (name: string, x: number, y: number, v = 0.9, z = 0) => {
    lm[name as LandmarkName] = { x: x / ASPECT, y, visibility: v, z };
  };
  put("leftShoulder", 0.98, 0.4 + shoulderTilt);
  put("rightShoulder", 0.82, 0.4);
  put("leftHip", 0.98, 0.7);
  put("rightHip", 0.82, 0.7);
  put("leftKnee", 0.98, 0.95);
  put("rightKnee", 0.82, 0.95);
  put("leftAnkle", 0.98, 1.15);
  put("rightAnkle", 0.82, 1.15);
  put("leftHeel", 0.98, 1.17, 0.85);
  put("rightHeel", 0.82, 1.17, 0.85);
  put("leftFootIndex", 0.98, 1.19, 0.85);
  put("rightFootIndex", 0.82, 1.19, 0.85);
  put("leftElbow", 0.98, 0.55);
  put("rightElbow", 0.82, 0.55);
  put("leftWrist", 0.98, 0.7);
  put("rightWrist", 0.82, 0.7);
  put("nose", 0.9, 0.34, 0.9, -0.2);
  put("leftEye", 0.94, 0.33, 0.9, -0.2);
  put("rightEye", 0.86, 0.33, 0.9, -0.2);
  put("leftEar", 0.96, 0.34, 0.85, 0);
  put("rightEar", 0.84, 0.34, 0.85, 0);
  return { timestamp: t, landmarks: lm, modelConfidence: 0.9, cameraMetadata: META, source: "synthetic" };
}

function seq(start: number, parts: [number, number][]): PoseFrame[] {
  const frames: PoseFrame[] = [];
  let t = start;
  for (const [ms, tilt] of parts) {
    for (let k = 0; k < ms / DT; k++) {
      frames.push(frontFrame(t, tilt));
      t += DT;
    }
  }
  return frames;
}

function feed(a: ExerciseAnalyzer, frames: PoseFrame[]): LiveState {
  let s!: LiveState;
  for (const f of frames) s = a.processFrame(f);
  return s;
}

describe("time tracking mode (SYNTHETIC farmer-walk)", () => {
  it("runs live checks on the declared movement phase", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["farmer-walk"]! });
    // ~1.5 s still for calibration, then >1 s with one shoulder dropped.
    const s = feed(a, seq(0, [[1500, 0], [1500, 0.09]]));
    expect(s.status).toBe("analysing");
    expect(s.phase).toBe("HOLD");
    expect(s.repCount).toBe(0);
    expect(s.currentErrors.some((e) => e.type === "farmer_walk_1")).toBe(true);
  });

  it("aggregates live errors into the report (no rep boundary exists)", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["farmer-walk"]! });
    feed(a, seq(0, [[1500, 0], [1500, 0.09]]));
    const r = a.endSet();
    expect(r.repetitionCount).toBe(0);
    expect(r.detectedErrors.some((e) => e.type === "farmer_walk_1")).toBe(true);
  });

  it("drops a resolved live error from currentErrors", () => {
    const a = new ExerciseAnalyzer({ exercise: EXERCISES["farmer-walk"]! });
    const bad = feed(a, seq(0, [[1500, 0], [1500, 0.09]]));
    expect(bad.currentErrors.some((e) => e.type === "farmer_walk_1")).toBe(true);
    const good = feed(a, seq(3200, [[1500, 0]]));
    expect(good.currentErrors.some((e) => e.type === "farmer_walk_1")).toBe(false);
  });
});
