import { describe, expect, it } from "vitest";
import { EXERCISES } from "../src/exercises";
import { FEATURES } from "../src/features/registry";
import { requiredFor } from "../src/camera/calibration";
import { importProfiles, importedDefs, importReport, PROFILE_VERSION } from "../src/profiles";
import { PROFILE_ID_MAP } from "../src/profiles/idMap";
import { RepetitionDetector } from "../src/reps/detector";
import type { Measurement } from "../src/core/types";

const m = (value: number): Measurement => ({ value, confidence: 0.95 });

/** Drives the detector through one full start -> end -> start excursion. */
function runRep(defId: string, sequence: [number, number][]): number {
  const def = EXERCISES[defId]!;
  const d = new RepetitionDetector(def.repetition, def.movementPhases);
  let t = 0;
  for (const [value, ms] of sequence) {
    for (let k = 0; k < ms / 33; k++) d.update((t += 33), m(value));
  }
  return d.repCount;
}

describe("exercise_profiles.json importer", () => {
  it("imports profiles and reports rejected ones with reasons", () => {
    expect(importedDefs.length).toBeGreaterThanOrEqual(75);
    expect(importReport.rejected.length).toBeGreaterThan(0);
    for (const r of importReport.rejected) expect(r.reasons.length).toBeGreaterThan(0);
    expect(importReport.rejected.map((r) => r.id)).toContain("wrist_curl");
  });

  it("keeps imported ids unique and maps them to catalog ids", () => {
    const ids = importedDefs.map((d) => d.id);
    expect(new Set(ids).size).toBe(ids.length);
    for (const [jsonId, engineId] of Object.entries(importReport.idMap)) {
      expect(engineId).toBe(PROFILE_ID_MAP[jsonId] ?? jsonId.replace(/_/g, "-"));
    }
  });

  it("maps known catalog ids explicitly", () => {
    expect(PROFILE_ID_MAP.back_squat).toBe("back-squat");
    expect(PROFILE_ID_MAP.flat_barbell_bench).toBe("bench-press");
    expect(PROFILE_ID_MAP.one_arm_dumbbell_row).toBe("db-row");
    expect(PROFILE_ID_MAP.reverse_fly).toBe("rear-delt-fly");
    expect(PROFILE_ID_MAP.rowing_ergometer).toBe("rowing-machine");
  });

  it("marks imported defs experimental — never overwrites handwritten defs", () => {
    for (const d of importedDefs) {
      expect(d.experimental).toBe(true);
      expect(d.profileVersion).toBe(PROFILE_VERSION);
      expect(d.scoringConfiguration).toEqual({});
    }
    // Handwritten verified definitions win on collisions.
    expect(EXERCISES["back-squat"]!.experimental).toBeFalsy();
    expect(EXERCISES["romanian-deadlift"]!.experimental).toBeFalsy();
    expect(EXERCISES["conventional-deadlift"]!.id).toBe("conventional-deadlift");
  });

  it("builds the rep counter from the JSON thresholds", () => {
    const pu = EXERCISES["push-up"]!;
    expect(pu.repetition.signal).toBe("elbowAngle");
    expect(pu.repetition.lowThreshold).toBe(85);
    expect(pu.repetition.highThreshold).toBe(155);
    expect(pu.repetition.startPosition).toBe("high");
    expect(pu.repetition.countAt).toBe("high");
    const raise = EXERCISES["lateral-raise"]!;
    expect(raise.repetition.signal).toBe("shoulderAngle");
    expect(raise.repetition.startPosition).toBe("low");
    expect(raise.repetition.countAt).toBe("low");
  });

  it("translates rules into stat conditions + live checks", () => {
    const pu = EXERCISES["push-up"]!;
    for (const chk of pu.liveChecks ?? []) {
      const rule = pu.evaluationRules.find((r) => r.type === chk.rule);
      expect(rule, chk.rule).toBeDefined();
      expect(rule!.condition.kind).toBe("stat");
      for (const p of chk.phases) expect(pu.movementPhases.map((x) => x.id)).toContain(p);
      expect(chk.persistMs).toBeGreaterThanOrEqual(0);
    }
    expect(pu.evaluationRules.length).toBeGreaterThan(0);
    for (const r of pu.evaluationRules) expect(r.joints ?? []).toBeDefined();
  });

  it("every metric referenced by imported defs exists in the registry", () => {
    for (const def of importedDefs) {
      for (const r of def.evaluationRules) {
        const c = r.condition;
        if (c.kind === "stat") expect(FEATURES[c.feature], `${def.id}/${r.type}: ${c.feature}`).toBeDefined();
      }
      expect(FEATURES[def.repetition.signal], `${def.id}: ${def.repetition.signal}`).toBeDefined();
    }
  });

  it("counts a rep with the imported detector config (push-up, side signal)", () => {
    // 155 -> 85 -> 155 over ~1.4 s: one full push-up.
    const reps = runRep("push-up", [
      [155, 400],
      [85, 600],
      [85, 200],
      [155, 600],
      [155, 400],
    ]);
    expect(reps).toBe(1);
  });

  it("counts a rep for a low-start exercise (lateral raise)", () => {
    // Profile thresholds: low 20, high 80 — feed inside the bands.
    const reps = runRep("lateral-raise", [
      [10, 400],
      [85, 600],
      [85, 200],
      [10, 600],
      [10, 900],
    ]);
    expect(reps).toBe(1);
  });

  it("does not count when the excursion is too shallow", () => {
    const reps = runRep("push-up", [
      [155, 400],
      [140, 600],
      [155, 600],
      [155, 400],
    ]);
    expect(reps).toBe(0);
  });

  it("front/rear views do not demand ankle landmarks (push-up regression)", () => {
    const def = EXERCISES["push-up"]!;
    for (const view of ["front", "rear", "front-side"] as const) {
      const req = requiredFor(def, view, "left");
      expect(req).not.toContain("leftAnkle");
      expect(req).not.toContain("rightAnkle");
      expect(req).not.toContain("leftKnee");
      expect(req).toContain("leftShoulder");
      expect(req).toContain("leftElbow");
      expect(req).toContain("leftWrist");
    }
  });

  it("maps 'hold' profiles to hold tracking with a HOLD phase", () => {
    const plank = EXERCISES["plank"]!;
    expect(plank.trackingMode).toBe("hold");
    expect(plank.movementPhases.map((p) => p.id)).toContain("HOLD");
    expect(plank.postureGate?.feature).toBe("trunkInclination");
    for (const chk of plank.liveChecks ?? []) expect(chk.phases).toContain("HOLD");
  });

  it("aliases profile metric names onto existing features", () => {
    // torsoVerticalDeviation -> trunkInclination, *Difference -> *Diff
    const used = new Set<string>();
    for (const def of importedDefs)
      for (const r of def.evaluationRules) if (r.condition.kind === "stat") used.add(r.condition.feature);
    expect(used).toContain("trunkInclination");
    expect(used).toContain("elbowAngleDiff");
    expect(used).not.toContain("torsoVerticalDeviation");
    expect(used).not.toContain("elbowAngleDifference");
  });

  it("rejects invalid profile structures with readable reasons", () => {
    const { defs, report } = importProfiles({
      exercises: [
        { id: "a", name: "A", cameraView: "moon", trackingMode: "reps", repCounter: { metric: "elbowAngle", startAngle: 1, endAngle: 2, unit: "degrees", startOperator: ">=", endOperator: "<=", sequence: ["start", "end", "start"] } },
        { id: "a", name: "A2", cameraView: "side", trackingMode: "reps", repCounter: { metric: "elbowAngle", startAngle: 1, endAngle: 2, unit: "degrees", startOperator: ">=", endOperator: "<=", sequence: ["start", "end", "start"] } },
        { id: "b", name: "B", cameraView: "side", trackingMode: "reps", repCounter: { metric: "nopeMetric", startAngle: 1, endAngle: 2, unit: "degrees", startOperator: ">=", endOperator: "<=", sequence: ["start", "end", "start"] } },
        { id: "c", name: "C", cameraView: "side", trackingMode: "yoga" },
        { id: "d", name: "D", cameraView: "side", trackingMode: "reps" },
      ],
    });
    expect(defs.length).toBe(0);
    const byId = Object.fromEntries(report.rejected.map((r) => [r.id, r.reasons.join(" ")]));
    expect(byId.a).toMatch(/cameraView|zduplikowany/);
    expect(byId.b).toMatch(/nieznana metryka/);
    expect(byId.c).toMatch(/trackingMode/);
    expect(byId.d).toMatch(/repCounter/);
  });
});
