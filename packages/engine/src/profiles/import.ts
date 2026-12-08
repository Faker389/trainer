/**
 * Importer: exercise_profiles.json -> ExerciseDefinition.
 * Validates structure, ids, metrics, landmarks, phases, threshold units and
 * operators; rejects unsupported conditions with a readable report. JSON
 * thresholds are unvalidated starting values -> defs are `experimental` and
 * produce no numeric technique score.
 */
import { expandLandmarkNames, type LandmarkName } from "../core/landmarks";
import { FEATURES } from "../features/registry";
import type {
  CameraView,
  ErrorDefinition,
  ExerciseDefinition,
  LiveCheck,
  PhaseDefinition,
  PhaseKind,
  RepetitionConfig,
  RuleCondition,
  ScoreCategory,
} from "../core/types";
import { defaultEngineId } from "./idMap";

export const PROFILE_VERSION = "profiles-1.0.0";

/** Profile metric names that already exist under a different canonical id. */
const METRIC_ALIAS: Record<string, string> = {
  torsoVerticalDeviation: "trunkInclination",
  forearmVerticalDeviation: "forearmInclination",
  elbowAngleDifference: "elbowAngleDiff",
  shoulderAngleDifference: "shoulderAngleDiff",
};

const metricId = (name: string): string => METRIC_ALIAS[name] ?? name;

interface JsonRule {
  id?: string;
  metric?: string;
  operator?: string;
  threshold?: number;
  durationMs?: number;
  phase?: string;
  message?: string;
  highlight?: string[];
  weight?: number;
}
interface JsonRepCounter {
  metric?: string;
  startAngle?: number;
  endAngle?: number;
  startValue?: number;
  endValue?: number;
  unit?: string;
  startOperator?: string;
  endOperator?: string;
  minPhaseMs?: number;
  minRepMs?: number;
  sequence?: string[];
}
interface JsonProfile {
  id?: string;
  name?: string;
  muscleGroup?: string;
  cameraView?: string;
  trackingMode?: string;
  repCounter?: JsonRepCounter | null;
  rules?: JsonRule[] | null;
  requiredLandmarks?: string[] | null;
  thresholdStatus?: string;
  selectable?: boolean;
  analysisStatus?: string;
}
interface JsonFile {
  schemaVersion?: string;
  exercises?: JsonProfile[];
  metrics?: Record<string, { landmarks?: string[] }>;
}

export interface ImportReport {
  imported: string[];
  /** profile id -> why it was rejected */
  rejected: { id: string; reasons: string[] }[];
  /** non-fatal issues: skipped rules, unknown landmarks, defaults applied */
  warnings: string[];
  /** profile id -> engine id actually used */
  idMap: Record<string, string>;
}

export interface ImportResult {
  defs: ExerciseDefinition[];
  report: ImportReport;
}

const CAT_BY_METRIC: Record<string, ScoreCategory> = {
  trunkInclination: "trunkAlignment",
  torsoDeviation: "trunkAlignment",
  bodyLineDeviation: "trunkAlignment",
  bodyLineAngle: "trunkAlignment",
  shoulderHeightDifferenceRatio: "trunkAlignment",
  supportOffsetRatio: "stability",
  kneeAngleDeviation: "stability",
  hipAngleDeviation: "stability",
  elbowAngleDeviation: "stability",
  forearmInclination: "jointAlignment",
  forearmDeviation: "jointAlignment",
  upperArmDeviation: "jointAlignment",
  heelRiseRatio: "jointAlignment",
  shoulderRiseRatio: "trunkAlignment",
  wristSpanRatio: "startingPosition",
  elbowSpanRatio: "startingPosition",
  elbowAngleDiff: "symmetry",
  shoulderAngleDiff: "symmetry",
  elbowAngle: "rangeOfMotion",
  kneeAngle: "rangeOfMotion",
  hipAngle: "rangeOfMotion",
  shoulderAngle: "rangeOfMotion",
  ankleAngle: "rangeOfMotion",
};

const PULL_HINT =
  /curl|uginani|row|wiosłow|pull|podciąg|ściągan|pulldown|przyciągan|face|shrug|wznosy bark|martwy|deadlift/i;

/** Expected trunk inclination (deg) for exercises done lying/prone — the rep
 * signal is ignored while the body is outside the gate (e.g. an upright squat
 * can no longer be counted in the middle of a push-up set) and for holds it is
 * the in-position condition. */
const POSTURE_GATES: Record<string, { min?: number; max?: number }> = {
  "push-up": { min: 55 },
  "bench-press": { min: 50 },
  "decline-bench-press": { min: 50 },
  "db-bench-press": { min: 50 },
  "db-fly": { min: 50 },
  "incline-bench-press": { min: 40 },
  "incline-db-press": { min: 40 },
  "incline-db-curl": { min: 40 },
  "lying-leg-curl": { min: 55 },
  "lying-leg-raise": { min: 55 },
  "glute-bridge": { min: 55 },
  "hip-thrust": { min: 45 },
  "back-extension": { min: 45 },
  crunch: { min: 40 },
  "cable-crunch": { min: 35 },
  plank: { min: 55 },
  "side-plank": { min: 55 },
};

function familyOf(signal: string, name: string): ExerciseDefinition["family"] {
  if (PULL_HINT.test(name)) return "pull";
  switch (signal) {
    case "kneeAngle":
    case "ankleAngle":
      return "squat";
    case "hipAngle":
      return /thrust|bridge|wznos bioder/i.test(name) ? "bridge" : "hinge";
    case "shoulderAngle":
      return "press";
    case "elbowAngle":
      return "press";
    default:
      return "squat";
  }
}

const VALID_VIEWS: CameraView[] = ["side", "front", "rear", "front-side", "unknown"];

/** Unreachable rep detector config for non-rep tracking modes. */
function noRepConfig(signal: string): RepetitionConfig {
  return {
    signal,
    startPosition: "high",
    highThreshold: 1e9,
    lowThreshold: -1e9,
    hysteresis: 1,
    minPhaseMs: 0,
    minRepMs: 1e9,
    maxRepMs: 1e9,
    minRange: 1e6,
    phases: { low: "HOLD", rising: "HOLD", high: "HOLD", falling: "HOLD" },
    countAt: "high",
    requireReturn: false,
  };
}

export function importProfiles(raw: unknown): ImportResult {
  const report: ImportReport = { imported: [], rejected: [], warnings: [], idMap: {} };
  const defs: ExerciseDefinition[] = [];
  const json = raw as JsonFile | null;
  if (!json || typeof json !== "object" || !Array.isArray(json.exercises)) {
    report.rejected.push({ id: "<file>", reasons: ["nieprawidłowa struktura: brak tablicy `exercises`"] });
    return { defs, report };
  }
  const metricsDef = json.metrics ?? {};
  const seen = new Set<string>();

  for (const p of json.exercises) {
    const id = p.id ?? "<bez-id>";
    const reasons: string[] = [];
    if (!p.id || typeof p.id !== "string") reasons.push("brak `id`");
    if (!p.name) reasons.push("brak `name`");
    if (p.id && seen.has(p.id)) reasons.push("zduplikowany `id`");
    if (p.id) seen.add(p.id);
    if (!p.cameraView || !VALID_VIEWS.includes(p.cameraView as CameraView))
      reasons.push(`nieobsługiwany cameraView: ${p.cameraView}`);
    const mode = p.trackingMode ?? "reps";
    if (!["reps", "hold", "time", "manual"].includes(mode))
      reasons.push(`nieobsługiwany trackingMode: ${mode}`);
    if (mode === "manual") reasons.push("trackingMode `manual` — ćwiczenie poza zakresem analizy kamery");
    if (reasons.length) {
      report.rejected.push({ id, reasons });
      continue;
    }
    const engineId = defaultEngineId(p.id!);
    report.idMap[p.id!] = engineId;
    const view = p.cameraView as CameraView;
    const preferred: CameraView = view === "front" ? "front" : "side";
    const allowed: CameraView[] = view === "front" ? ["front", "front-side"] : ["side", "front-side"];
    // Rule-level views also tolerate 'unknown': view classification is a model
    // estimate and may stay undecided on real footage; gates/confidence still apply.
    const ruleViews: CameraView[] = [...allowed, "unknown"];
    const muscle = p.muscleGroup ?? p.name!;

    // --- rep counter ---
    let repSignal = "hipAngle";
    let startHigh = true;
    let lo = 0;
    let hi = 0;
    if (mode === "reps") {
      const rc = p.repCounter;
      if (!rc?.metric) reasons.push("repCounter: brak `metric`");
      const sig = rc?.metric ? metricId(rc.metric) : null;
      if (sig && !FEATURES[sig]) reasons.push(`repCounter: nieznana metryka '${rc!.metric}'`);
      if (rc?.unit !== "degrees" && rc?.unit !== "ratio")
        reasons.push(`repCounter: nieobsługiwana jednostka '${rc?.unit}'`);
      const sv = rc?.startAngle ?? rc?.startValue;
      const ev = rc?.endAngle ?? rc?.endValue;
      if (!Number.isFinite(sv) || !Number.isFinite(ev))
        reasons.push("repCounter: nieprawidłowe startAngle/startValue i endAngle/endValue");
      if (rc?.startOperator !== ">=" && rc?.startOperator !== "<=")
        reasons.push(`repCounter: nieobsługiwany startOperator '${rc?.startOperator}'`);
      if (rc?.endOperator !== ">=" && rc?.endOperator !== "<=")
        reasons.push(`repCounter: nieobsługiwany endOperator '${rc?.endOperator}'`);
      const seq = rc?.sequence ?? [];
      if (seq.length !== 3 || seq[0] !== "start" || seq[1] !== "end" || seq[2] !== "start")
        reasons.push(`repCounter: nieobsługiwana sekwencja ${JSON.stringify(seq)}`);
      if (reasons.length) {
        report.rejected.push({ id, reasons });
        continue;
      }
      repSignal = sig!;
      startHigh = rc!.startOperator === ">=";
      lo = Math.min(sv!, ev!);
      hi = Math.max(sv!, ev!);
    }

    // --- landmarks (union of declared + rep-signal deps, side-expanded) ---
    const reqNames = new Set<LandmarkName>();
    for (const n of p.requiredLandmarks ?? []) {
      const ex = expandLandmarkNames([n]);
      if (!ex.length) report.warnings.push(`${id}: nieznany punkt '${n}' w requiredLandmarks`);
      for (const e of ex) reqNames.add(e);
    }
    if (mode === "reps") {
      for (const n of metricsDef[p.repCounter!.metric!]?.landmarks ?? []) for (const e of expandLandmarkNames([n])) reqNames.add(e);
    }
    // Front-ish views of a side-preferred exercise only need what the rep
    // signal and the posture gate consume — a front camera cannot see the
    // ankles of a prone athlete, so demanding them blocked the whole analysis.
    let byView: ExerciseDefinition["requiredLandmarksByView"];
    if (view === "side") {
      const fr = new Set<LandmarkName>();
      const sigMetric = mode === "reps" ? p.repCounter!.metric! : repSignal;
      for (const n of metricsDef[sigMetric]?.landmarks ?? []) for (const e of expandLandmarkNames([n])) fr.add(e);
      for (const e of expandLandmarkNames(["shoulder", "hip"])) fr.add(e);
      if (fr.size) {
        const list = [...fr];
        byView = { front: list, rear: list, "front-side": list };
      }
    }

    // --- movement phases + repetition ---
    const span = hi - lo;
    const phaseList: PhaseDefinition[] = [];
    let repetition: RepetitionConfig;
    let startPhaseId: string;
    let endPhaseId: string;
    if (mode === "reps") {
      // Leaving the start position is concentric for pulls (curl/row/pull-up:
      // flexion IS the effort) and eccentric elsewhere (squat/push-up descent).
      const fam = familyOf(repSignal, p.name!);
      const workKind: PhaseKind = fam === "pull" ? "concentric" : startHigh ? "eccentric" : "concentric";
      const returnKind: PhaseKind = workKind === "concentric" ? "eccentric" : "concentric";
      const s = startHigh ? "HIGH" : "LOW";
      const e = startHigh ? "LOW" : "HIGH";
      const work = startHigh ? "FALLING" : "RISING";
      const back = startHigh ? "RISING" : "FALLING";
      startPhaseId = s;
      endPhaseId = e;
      phaseList.push(
        { id: s, kind: "start", label: "Pozycja startowa" },
        { id: work, kind: workKind, label: "Faza robocza" },
        { id: e, kind: "end", label: "Pozycja końcowa" },
        { id: back, kind: returnKind, label: "Powrót" },
      );
      const isRatio = p.repCounter!.unit === "ratio";
      repetition = {
        signal: repSignal,
        startPosition: startHigh ? "high" : "low",
        highThreshold: hi,
        lowThreshold: lo,
        hysteresis: isRatio ? Math.max(0.005, span * 0.08) : Math.max(2, Math.round(span * 0.08)),
        minPhaseMs: p.repCounter!.minPhaseMs ?? 150,
        minRepMs: p.repCounter!.minRepMs ?? 700,
        maxRepMs: 20000,
        minRange: isRatio ? Math.max(0.01, span * 0.5) : Math.max(5, Math.round(span * 0.5)),
        phases: { low: "LOW", rising: "RISING", high: "HIGH", falling: "FALLING" },
        countAt: startHigh ? "high" : "low",
        requireReturn: true,
      };
    } else {
      startPhaseId = "HOLD";
      endPhaseId = "HOLD";
      phaseList.push({ id: "HOLD", kind: "start", label: mode === "hold" ? "Pozycja" : "Ruch" });
      repetition = noRepConfig(repSignal);
    }

    // --- rules ---
    const rules: ErrorDefinition[] = [];
    const liveChecks: LiveCheck[] = [];
    const cmp = new Set<string>(mode === "reps" ? [repSignal] : []);
    for (const r of p.rules ?? []) {
      const rid = r.id ?? "rule";
      if (!r.metric) {
        report.warnings.push(`${id}/${rid}: brak metryki — reguła pominięta`);
        continue;
      }
      const feat = metricId(r.metric);
      if (!FEATURES[feat]) {
        report.warnings.push(`${id}/${rid}: nieznana metryka '${r.metric}' — reguła pominięta`);
        continue;
      }
      if (r.operator !== ">" && r.operator !== "<") {
        report.warnings.push(`${id}/${rid}: nieobsługiwany operator '${r.operator}' — reguła pominięta`);
        continue;
      }
      if (!Number.isFinite(r.threshold)) {
        report.warnings.push(`${id}/${rid}: brak progu — reguła pominięta`);
        continue;
      }
      const rp = r.phase ?? "all";
      if (!["all", "start", "end"].includes(rp)) {
        report.warnings.push(`${id}/${rid}: nieobsługiwana faza '${rp}' — reguła pominięta`);
        continue;
      }
      const dur = Math.max(0, r.durationMs ?? 300);
      const thr = r.threshold!;
      const step = Math.max(Math.abs(thr) * 0.25, 0.02);
      const condPhase = rp === "all" ? "rep" : rp === "start" ? startPhaseId : endPhaseId;
      const cond: RuleCondition = {
        kind: "stat",
        phase: condPhase,
        feature: feat,
        stat: r.operator === ">" ? "max" : "min",
        compare: r.operator as ">" | "<",
        threshold: thr,
        bands: [step, step * 2],
      };
      const joints = expandLandmarkNames(r.highlight);
      if (r.highlight && !joints.length) report.warnings.push(`${id}/${rid}: nieznane punkty w highlight`);
      const msg = r.message ?? rid;
      rules.push({
        type: rid,
        label: msg,
        category: CAT_BY_METRIC[feat] ?? "stability",
        importance: Math.min(0.9, Math.max(0.3, (r.weight ?? 20) / 50)),
        views: ruleViews,
        reliability: 0.6,
        minConfidence: 0.4,
        condition: cond,
        description: `${msg} (próg niezweryfikowany)`,
        correction: msg,
        voice: msg,
        joints,
      });
      cmp.add(feat);
      // Live firing: 'all' rules run through the whole rep/hold; phase-scoped rules
      // stay restricted to their phase.
      const phases = rp === "all" ? phaseList.map((ph) => ph.id) : [condPhase];
      liveChecks.push({ rule: rid, phases, persistMs: dur });
    }

    const fam = mode === "reps" ? familyOf(repSignal, p.name!) : "squat";
    const def: ExerciseDefinition = {
      id: engineId,
      name: p.name!,
      family: fam,
      requiredLandmarks: [...reqNames],
      requiredLandmarksByView: byView,
      requireSides: view === "front" ? "both" : "near",
      preferredCameraAngle: preferred,
      allowedCameraAngles: allowed,
      cameraSetup:
        view === "front"
          ? `Postaw telefon przodem do siebie, ok. 2,5–3 m dalej, na wysokości klatki. Partie analizowane: ${muscle}.`
          : `Postaw telefon bokiem do siebie, ok. 2,5–3 m dalej, na wysokości bioder. Partie analizowane: ${muscle}.`,
      calibrationPose: "any",
      occludableLandmarks: (["leftHeel", "rightHeel", "leftFootIndex", "rightFootIndex"] as const).filter((x) =>
        reqNames.has(x),
      ),
      movementPhases: phaseList,
      repetition,
      scoringConfiguration: {},
      evaluationRules: rules,
      recognition: [],
      liveChecks,
      comparisonFeatures: [...cmp],
      keyCheckpoints: [],
      postureGate: POSTURE_GATES[engineId]
        ? { feature: "trunkInclination", ...POSTURE_GATES[engineId] }
        : undefined,
      experimental: p.thresholdStatus !== "validated",
      trackingMode: mode === "hold" ? "hold" : mode === "time" ? "time" : "reps",
      profileVersion: PROFILE_VERSION,
    };
    defs.push(def);
    report.imported.push(`${p.id} -> ${engineId} (${mode})`);
  }
  return { defs, report };
}
