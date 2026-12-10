/**
 * Whole-database coverage: replays a neutral synthetic figure through the
 * analyzer for EVERY exercise definition and records whether the pipeline
 * processed it (calibration -> analysing -> report) or failed/crashed.
 * This is a smoke layer on top of the labelled validation dataset — it proves
 * no profile breaks the engine, not that its thresholds are correct.
 */
import { ExerciseAnalyzer } from "../analysis/analyzer";
import type { ExerciseDefinition } from "../core/types";
import { generateNeutralSequence, type FigurePosture, type FigureView } from "./synthetic";

/** Camera-facing posture the exercise is performed in, guessed from its id. */
export function postureForExercise(def: ExerciseDefinition): FigurePosture {
  const id = def.id;
  if (/pull-up|chin-up|dead-hang|hanging-leg-raise/.test(id)) return "hanging";
  if (/push-up|ab-wheel|plank|mountain|superman|burpee|bear-crawl/.test(id)) return "horizontal";
  if (/bench-press|bench_press|skull-crusher|crunch|sit-up|lying-|hip-thrust|glute-bridge|db-fly|cable-crunch/.test(id)) return "horizontal";
  if (/seated-|leg-press|leg-extension|stationary-bike|pec-deck|chest-press-machine|machine-shoulder-press|lat-pulldown|preacher|concentration/.test(id)) return "seated";
  return "standing";
}

/** Preferred camera angle mapped onto the two figure views we can render. */
export function viewForExercise(def: ExerciseDefinition): FigureView {
  return def.preferredCameraAngle === "front" ? "front" : "side";
}

export interface CoverageResult {
  id: string;
  family: string;
  trackingMode: string;
  view: FigureView;
  posture: FigurePosture;
  /** Frames the analyzer actually consumed (0 = never recognised a person). */
  framesAnalysed: number;
  liveChecksEvaluated: number;
  detectedErrors: number;
  reportOk: boolean;
  error?: string;
}

export function coverageFor(def: ExerciseDefinition): CoverageResult {
  const view = viewForExercise(def);
  const posture = postureForExercise(def);
  const base: Omit<CoverageResult, "error"> = {
    id: def.id,
    family: def.family,
    trackingMode: def.trackingMode ?? "reps",
    view,
    posture,
    framesAnalysed: 0,
    liveChecksEvaluated: 0,
    detectedErrors: 0,
    reportOk: false,
  };
  try {
    const { frames } = generateNeutralSequence({ view, posture, seconds: 3 });
    const analyzer = new ExerciseAnalyzer({ exercise: def });
    for (const f of frames) analyzer.processFrame(f);
    const report = analyzer.endSet();
    const metricsOk =
      Number.isFinite(report.cameraQuality.usableFrameRatio) &&
      Number.isFinite(report.analysisConfidence) &&
      Number.isFinite(report.processingMetrics.meanEngineMs);
    return {
      ...base,
      framesAnalysed: report.processingMetrics.framesAnalysed,
      liveChecksEvaluated: (def.liveChecks ?? []).length,
      detectedErrors: report.detectedErrors.length,
      reportOk: report.exerciseId === def.id && metricsOk,
    };
  } catch (e) {
    return { ...base, error: e instanceof Error ? e.message : String(e) };
  }
}

export interface CoverageSummary {
  total: number;
  analysed: number;
  noPerson: number;
  crashed: number;
  badReports: number;
  results: CoverageResult[];
}

export function coverageReport(defs: readonly ExerciseDefinition[]): CoverageSummary {
  const results = defs.map(coverageFor);
  return {
    total: results.length,
    analysed: results.filter((r) => r.framesAnalysed > 0).length,
    noPerson: results.filter((r) => !r.error && r.framesAnalysed === 0).length,
    crashed: results.filter((r) => r.error).length,
    badReports: results.filter((r) => !r.error && !r.reportOk).length,
    results,
  };
}
