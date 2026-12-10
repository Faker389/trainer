# Exercise Technique Engine

Dual implementation of the camera-based technique analysis engine:

- `packages/engine` — TypeScript, **source of truth** for all exercise definitions.
- `packages/trainer_engine` — Dart, generated/ported to match 1:1. Parity tests
  (`test/parity_test.dart`) feed identical `PoseFrame` sequences through both and
  require identical reports.

Any behaviour change must be applied to **both** implementations.

## Architecture

```
camera image ──> ML Kit pose ──> PoseFrame ──> ExerciseAnalyzer.processFrame()
                                                    │
                       ┌────────────────────────────┼──────────────────────────┐
                       │                            │                          │
                 normalizeLandmarks        ContinuityTracker           LandmarkFilter
                 (aspect-normalised,       (gap/jump detection          (One Euro,
                       mirrored flip)       -> sceneCut resets)          confidence out)
                       │                            │                          │
                 ViewTracker (view, nearSide)         │                          │
                 CalibrationMonitor (baseline,        │                          │
                   refSamples, required landmarks     │                          │
                   per view)                          │                          │
                       │                              │                          │
                 FeatureExtractor (only metrics       │                          │
                   required by the profile)           │                          │
                       │                              │                          │
                 RepetitionDetector  OR  HoldMonitor (trackingMode)              │
                 liveChecks + evaluationRules -> currentErrors / rep errors      │
                       │                                                       │
                 endSet() -> TechniqueAnalysis (report)                        │
```

`ExerciseAnalyzer` exposes `LiveState` per frame (status, calibration guidance,
phase, rep count, currentErrors with `affectedJoints`, holdMs, view) and
`TechniqueAnalysis` after `endSet()` (reps, partial reps, aggregated errors,
technique score, measurableRatio, processing metrics, profile version).

## Support levels

| Level | Meaning |
|---|---|
| `full` | Hand-written, verified definitions: conventional-deadlift, romanian-deadlift, back-squat |
| `experimental` | Imported from `exercise_profiles.json` — dedicated rules, unverified thresholds. Numeric score is suppressed in the report |
| `repCounting` | Pattern-based definition (`lib/technique/patterns.dart`) — counts reps only |
| `trackingOnly` | Skeleton/metric tracking only; `manual` JSON profiles are rejected by the importer. `time` profiles are imported — they track without rep counting and run liveChecks against the declared single movement phase |

`patterns.dart` resolves the effective definition:
catalog `engineId`/`id` -> `EXERCISES[id]` -> else `_patterns` fallback.
Missing profiles never crash the app.

## Exercise profiles (`exercise_profiles.json`)

One JSON object per exercise:

```jsonc
{
  "id": "push_up",                       // catalog id (snake_case)
  "view": "side",                        // preferred view
  "experimental": true,
  "trackingMode": "reps",                // reps | hold | manual | time
  "repCounter": {
    "feature": "elbowAngle",             // metric name (must exist or be aliased)
    "unit": "deg",                       // deg | ratio | s
    "startPosition": "high",
    "startAngle": 155, "endAngle": 85,   // degree thresholds
    // or "startValue"/"endValue" + "startOperator"/"endOperator" for ratio units
    "hysteresis": 6, "minRange": 60, "minRepMs": 800, "maxRepMs": 8000
  },
  "movementPhases": ["setup", "descent", "ascent"],   // mapped to phase ids
  "rules": [
    { "id": "sag", "type": "form", "metric": "bodyLineDeviation",
      "phase": "all", "op": "gt", "threshold": 0.1, "unit": "ratio",
      "durationMs": 200, "severity": "moderate", "cue": "...",
      "joints": ["hip", "shoulder"] }
  ]
}
```

`trackingMode: hold` profiles have `repCounter: null` and are driven by
`HoldMonitor` (entry detection, holdMs/holdCount/longestHoldMs, measurement
pause on tracking loss). `time`/`tracking` profiles run free-form tracking:
the analyzer reports the single declared movement phase (e.g. `HOLD`) so
liveChecks fire, and live errors are collected into the report — there is no
rep boundary to attach them to. `manual` is rejected.

### Importer (`packages/engine/src/profiles/`)

`import.ts` -> `importProfile(profile, engineId)` validates:

- required structure, unique ids, known metric names (with aliases:
  `torsoVerticalDeviation`->`trunkInclination`,
  `forearmVerticalDeviation`->`forearmInclination`,
  `elbowAngleDifference`->`elbowAngleDiff`),
- landmark names, movement phase ids, threshold units
  (`deg`/`ratio`/`s`/`ms`/`percent`), reps/hold tracking mode.

Rejected profiles are reported via `importAllProfiles()` with reasons.

`idMap.ts` maps catalog ids to engine ids explicitly (e.g.
`back_squat` -> `back-squat`, `deadlift` -> `conventional-deadlift`).
Never map by automatic `snake_case`->`kebab-case` alone.

Imported definitions additionally get:

- `requiredLandmarksByView` — signal joint + shoulder/hip; front/rear views do
  not require ankles (solves "push-ups from the front asking for ankles"),
- `postureGate` for prone/lying profiles (trunkInclination min 55 deg, side
  views only) — a squat performed while a push-up profile is active cannot be
  counted,
- rule `views` extended with `unknown` — undecided view classification does not
  block rules.

## Regenerating Dart definitions

```
cd packages/engine
npx tsx scripts/gen-dart.ts      # writes packages/trainer_engine/lib/src/exercises.dart
```

Never edit `exercises.dart` by hand. Hand-written defs live in
`packages/engine/src/exercises/*.ts`; imported defs come from the JSON at
import time — `EXERCISES` = 3 hand-written + 79 imported = 84.

## Metrics (FeatureExtractor)

Existing: joint angles (elbow/knee/hip/shoulder/ankle + `min*/max*` bilateral
variants), `hipHeight`, `trunkInclination`, `bodyLineAngle`,
`forearmInclination`, `elbowAngleDiff`, `footLift`, bar-path proxies, etc.

Calibration captures `referenceValues` (median raw values during stillness) on
`CalibrationState.referenceValues`; the extractor receives them via
`FeatureContext.referenceValues` — used by `*Deviation` metrics:

| Metric | Unit | Meaning |
|---|---|---|
| torsoDeviation | ratio | trunk inclination change vs calibration reference |
| upperArmDeviation | deg | shoulder angle change vs reference |
| forearmVerticalDeviation (alias forearmInclination) | deg | forearm tilt from vertical |
| bodyLineDeviation | ratio | departure from shoulder-hip-knee line |
| bilateralAngleDifference (alias *Diff) | deg | left/right angle difference |
| normalizedJointDisplacement | ratio | joint travel normalized by body proportions |

All metrics return `Measurement | null` — null when required landmarks are
below `minVisibility` (never report 0 for unmeasured values).

`signalForView(signal, view)` picks the repetition signal per camera view:
side views use the near-side signal; front/rear use `min*`/`max*` bilateral
variants so reps count regardless of body side.

## Rule configuration

`ErrorDefinition` fields: `type`, `label`, `category`, `condition`
(`{kind:'stat', feature, stat, op, value}` or `{kind:'live', feature, op,
value}`), `phases`, `persistMs`, `minConfidence`, `views`, `reliability`,
`severity`, `correction`, `voice`, `joints` (-> `affectedJoints` on emitted
`TechniqueError` for skeleton coloring).

Live checks (`phase: 'all'` + `durationMs`) evaluate every frame and drive
`LiveState.currentErrors`; `stat` conditions evaluate per finished repetition.

## Testing

```
cd packages/engine           npx vitest run        # TS unit + importer + hold + robustness
cd packages/engine           npx tsc --noEmit
cd packages/trainer_engine   dart test             # Dart<->TS parity fixtures
cd packages/trainer_engine   dart analyze
cd .                         flutter test          # app widget/logic tests
cd .                         flutter analyze
```

Deterministic `PoseFrame` sequences (`test/hold.test.ts`, `test/robustness.test.ts`,
`test/timemode.test.ts` — its Dart twin is `test/timemode_test.dart`) cover:
hold tracking + live errors, imported push-up end-to-end reps, scene cut
(keeps completed reps, recalibrates), tracking loss (counter preserved),
low-visibility input, old-def compatibility, and time/tracking-mode live
checks (fire, aggregate into the report, clear from `currentErrors`).

## Validation dataset (`packages/engine/validation/`)

```
cd packages/engine    npm run validate   # replays annotations.json -> RESULTS.md (+ gate)
cd packages/engine    npm run bench      # processFrame/endSet latency
```

- `annotations.json` holds one `DatasetAnnotation` per recording:
  `expectedRepCount`, `errors` with `annotatorConfidence`, `landmarksFile`
  (`{frames: PoseFrame[]}` in normalized coords — same JSON shape the Dart
  `PoseFrame.toJson` produces), optional `sceneCutsMs`, `expectUnscorable`.
- **KPIs**: exact rep count, rep MAE, error precision/recall/**F1** globally
  and **per error type** (`perErrorMetrics`), `scoredWhenUnscorable`.
- **Database coverage** (`src/validation/coverage.ts`, `test/coverage.test.ts`,
  `test/coverage_test.dart`): all 84 profiles are replayed through the analyzer
  with a neutral synthetic figure (`generateNeutralSequence`) in the posture
  and view guessed from the profile (`postureForExercise`: standing / seated /
  horizontal / hanging). It proves no profile crashes the pipeline and every
  report is well-formed — a smoke layer, not threshold validation.
- The **synthetic suite** is deterministic and gated: exact reps on all 28
  sequences, recall 100%, precision ≥ 85%, 0 coverage crashes/bad reports and
  ≥80% profiles analysed — a regression exits 1 (runs in CI).
- The **real set** (3 recordings, non-expert labels) is a robustness check,
  not an accuracy measure — it is reported but not gated.
- **Recording new sessions**: debug builds show a save button in the live
  screen app bar; it dumps the pose stream to `*.landmarks.json` in the
  app documents dir (capped at 9000 frames). Copy the file to
  `validation/real/`, add an `annotations.json` entry with honest
  `annotatorConfidence`, and `npm run validate` picks it up.
- Known FP worth watching: synthetic `hipRiseEarly` sequences also trigger
  `BAR_AWAY_FROM_BODY` (4 FP, precision 88%) — likely a threshold to revisit
  once real labeled data exists.

## Camera-analysis limitations

- Single-view 2D pose: depth is unobservable; occlusion drops confidence.
- `unknown` view = classifier undecided — rules still evaluate (neutral factor)
  but `requiredLandmarks` falls back to the profile's base set.
- Posture gates only run on side-ish views; a front view of a prone exercise
  cannot measure trunk inclination reliably.
- Filter lag: rapid excursions need ~200-300 ms at the range extremes for the
  filtered signal to cross rep thresholds.
- Experimental thresholds are unverified starting values — the report shows no
  numeric technique score for those profiles.
- All processing is local (ML Kit on-device). No frames or landmarks leave the
  device.
