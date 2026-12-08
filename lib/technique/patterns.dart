import 'package:trainer_engine/trainer_engine.dart';

import '../data/models.dart';

/// How deep the camera analysis goes for an exercise.
enum TechniqueSupport {
  /// Dedicated, verified technique rules (handwritten definitions).
  full,

  /// Dedicated rules imported from exercise_profiles.json — thresholds not yet
  /// validated, so no numeric technique score is shown.
  experimental,

  /// Generic rep counting from the movement pattern.
  repCounting,

  /// Skeleton + metrics only (holds without a gate, cardio, manual exercises).
  trackingOnly,
}

/// Imported (experimental) profiles enabled for users. More can be flipped on
/// here once validated — unlisted imported defs stay in the registry but the
/// app falls back to the pattern definition.
const _enabledImported = <String>{
  'barbell-curl',
  'push-up',
  'bench-press',
  'overhead-press',
  'pull-up',
  'lateral-raise',
  'hip-thrust',
  'barbell-row',
  'plank',
  'triceps-pushdown',
};

/// Dedicated engine definition for the exercise, or null when the app should
/// fall back to the movement-pattern definition.
ExerciseDefinition? dedicatedDefinitionFor(Exercise ex) {
  final byEngine = ex.engineId != null ? exercises[ex.engineId] : null;
  if (byEngine != null) return byEngine;
  if (_enabledImported.contains(ex.id)) return exercises[ex.id];
  return null;
}

/// Engine definition used by the camera check: the dedicated one (with technique rules) when the engine has it,
/// otherwise a movement-pattern definition that calibrates, tracks the skeleton and counts reps.
/// The definition focuses on the muscle groups marked for the exercise ([Exercise.muscles] / [Exercise.category]).
ExerciseDefinition techniqueDefinitionFor(Exercise ex) => dedicatedDefinitionFor(ex) ?? patternDefinition(ex);

TechniqueSupport techniqueSupportFor(Exercise ex) {
  final d = dedicatedDefinitionFor(ex);
  if (d != null) {
    if (d.trackingMode == 'tracking' || d.trackingMode == 'time') return TechniqueSupport.trackingOnly;
    if (d.evaluationRules.isEmpty && d.trackingMode == 'reps') return TechniqueSupport.repCounting;
    return d.experimental ? TechniqueSupport.experimental : TechniqueSupport.full;
  }
  if (ex.pattern == TechniquePattern.hold || ex.pattern == TechniquePattern.tracking) {
    return TechniqueSupport.trackingOnly;
  }
  return TechniqueSupport.repCounting;
}

/// Verified, dedicated analysis (score + technique rules).
bool hasFullAnalysis(Exercise ex) => techniqueSupportFor(ex) == TechniqueSupport.full;

/// Any dedicated definition the camera can run (full or experimental).
bool hasDedicatedAnalysis(Exercise ex) =>
    techniqueSupportFor(ex) == TechniqueSupport.full || techniqueSupportFor(ex) == TechniqueSupport.experimental;

bool countsReps(Exercise ex) {
  final d = dedicatedDefinitionFor(ex);
  if (d != null) return d.trackingMode == 'reps';
  return ex.pattern != TechniquePattern.hold && ex.pattern != TechniquePattern.tracking;
}

const _legs = ['leftShoulder', 'rightShoulder', 'leftHip', 'rightHip', 'leftKnee', 'rightKnee', 'leftAnkle', 'rightAnkle'];
const _arms = ['leftElbow', 'rightElbow', 'leftWrist', 'rightWrist'];
const _feet = ['leftFootIndex', 'rightFootIndex'];
const _shoulders = ['leftShoulder', 'rightShoulder'];
const _hips = ['leftHip', 'rightHip'];
const _calvesFocus = ['leftKnee', 'rightKnee', 'leftHeel', 'rightHeel', 'leftFootIndex', 'rightFootIndex'];
const _occludable = ['leftHeel', 'rightHeel', 'leftFootIndex', 'rightFootIndex'];

/// Landmarks the rep signal actually consumes — drives the per-view required list,
/// so a front view of a push-up does not demand ankles it cannot see.
List<String> _signalLandmarks(String signal) => switch (signal) {
      'elbowAngle' => const [..._shoulders, ..._arms],
      'shoulderAngle' => const [..._shoulders, ..._hips, ..._arms],
      'kneeAngle' => const [..._hips, 'leftKnee', 'rightKnee', 'leftAnkle', 'rightAnkle'],
      'hipAngle' => const [..._shoulders, ..._hips, 'leftKnee', 'rightKnee'],
      'ankleAngle' =>
        const ['leftKnee', 'rightKnee', 'leftAnkle', 'rightAnkle', 'leftHeel', 'rightHeel', ..._feet],
      'bodyLineAngle' => const [..._shoulders, ..._hips, 'leftAnkle', 'rightAnkle'],
      'trunkInclination' => const [..._shoulders, ..._hips],
      _ => _legs,
    };

/// Expected trunk inclination for exercises done lying / prone, keyed by exercise id.
/// A rep signal measured outside the range is ignored — e.g. an upright squat can no
/// longer be counted in the middle of a push-up set.
const _postureGates = <String, (double? min, double? max)>{
  'push-up': (55, null),
  'plank': (55, null),
  'side-plank': (55, null),
  'bench-press': (50, null),
  'decline-bench-press': (50, null),
  'db-bench-press': (50, null),
  'db-fly': (50, null),
  'incline-bench-press': (40, null),
  'incline-db-press': (40, null),
  'incline-db-curl': (40, null),
  'lying-leg-curl': (55, null),
  'lying-leg-raise': (55, null),
  'glute-bridge': (55, null),
  'hip-thrust': (45, null),
  'back-extension': (45, null),
  'crunch': (40, null),
  'cable-crunch': (35, null),
};

/// Joints the check focuses on for the exercise's marked muscle group — on top of the
/// shoulders/hips/knees/ankles chain that body calibration always needs.
const _focusLandmarks = <MuscleCategory, List<String>>{
  MuscleCategory.chest: _arms,
  MuscleCategory.back: _arms,
  MuscleCategory.shoulders: _arms,
  MuscleCategory.biceps: _arms,
  MuscleCategory.triceps: _arms,
  MuscleCategory.forearms: _arms,
  MuscleCategory.calves: _calvesFocus,
  MuscleCategory.cardio: _arms,
};

/// Joint metrics measured and shown for the exercise's marked muscle group.
const _focusMetrics = <MuscleCategory, List<String>>{
  MuscleCategory.chest: ['elbowAngle', 'shoulderAngle'],
  MuscleCategory.shoulders: ['shoulderAngle', 'elbowAngle'],
  MuscleCategory.biceps: ['elbowAngle'],
  MuscleCategory.triceps: ['elbowAngle'],
  MuscleCategory.forearms: ['elbowAngle', 'forearmInclination'],
  MuscleCategory.back: ['elbowAngle', 'trunkInclination'],
  MuscleCategory.legs: ['kneeAngle', 'hipAngle'],
  MuscleCategory.glutes: ['hipAngle', 'kneeAngle'],
  MuscleCategory.calves: ['ankleAngle'],
  MuscleCategory.core: ['hipAngle', 'bodyLineAngle'],
  MuscleCategory.cardio: ['kneeAngle'],
};

const _fullBody = 'Całe ciało (razem ze stopami) musi być w kadrze, bo z niego liczona jest kalibracja.';
const _sideSetup = 'Postaw telefon bokiem do siebie, ok. 2,5–3 m dalej, na wysokości bioder. $_fullBody';
const _benchSetup =
    'Postaw telefon z boku ławki/maszyny, na wysokości tułowia, ok. 2–3 m dalej. $_fullBody Zacznij od kilku sekund bez ruchu.';
const _frontSetup = 'Postaw telefon przodem do siebie, ok. 2,5–3 m dalej, na wysokości klatki. $_fullBody';

/// Unreachable thresholds: the detector never starts a cycle, so only the skeleton and live metrics are shown.
const _noReps = (-1e9, 1e9);

class _Spec {
  final String signal;
  final String start;
  final (double, double) range;
  final double hysteresis, minRange;
  final String calibration;
  final CameraView view;
  final List<String> extra;
  final String setup;
  final List<String> metrics;

  /// Labels for the low / rising / high / falling states.
  final (String, String, String, String) labels;

  const _Spec({
    required this.signal,
    required this.start,
    required this.range,
    this.hysteresis = 5,
    this.minRange = 25,
    required this.calibration,
    this.view = CameraView.side,
    this.extra = const [],
    required this.setup,
    this.metrics = const [],
    required this.labels,
  });
}

const _specs = <TechniquePattern, _Spec>{
  TechniquePattern.squat: _Spec(
      signal: 'kneeAngle',
      start: 'high',
      range: (110, 155),
      minRange: 35,
      calibration: 'standing',
      setup: _sideSetup,
      metrics: ['hipAngle', 'trunkInclination'],
      labels: ('Dół', 'Wstawanie', 'Pozycja stojąca', 'Zejście')),
  TechniquePattern.legPress: _Spec(
      signal: 'kneeAngle',
      start: 'high',
      range: (110, 155),
      minRange: 35,
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Dół', 'Wypychanie', 'Wyprost', 'Opuszczanie')),
  TechniquePattern.lunge: _Spec(
      signal: 'kneeAngle',
      start: 'high',
      range: (115, 155),
      minRange: 30,
      calibration: 'standing',
      setup: _sideSetup,
      metrics: ['trunkInclination'],
      labels: ('Dół', 'Wstawanie', 'Pozycja stojąca', 'Zejście')),
  TechniquePattern.hinge: _Spec(
      signal: 'hipAngle',
      start: 'high',
      range: (125, 160),
      calibration: 'standing',
      setup: _sideSetup,
      metrics: ['kneeAngle', 'trunkInclination'],
      labels: ('Skłon', 'Prostowanie', 'Wyprost', 'Pochylanie')),
  TechniquePattern.hipExtension: _Spec(
      signal: 'hipAngle',
      start: 'low',
      range: (125, 160),
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Dół', 'Unoszenie bioder', 'Pełny wyprost', 'Opuszczanie')),
  TechniquePattern.kneeExtension: _Spec(
      signal: 'kneeAngle',
      start: 'low',
      range: (110, 155),
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Ugięcie', 'Prostowanie', 'Wyprost', 'Opuszczanie')),
  TechniquePattern.kneeFlexion: _Spec(
      signal: 'kneeAngle',
      start: 'high',
      range: (105, 150),
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Pełne ugięcie', 'Powrót', 'Wyprost', 'Uginanie')),
  TechniquePattern.press: _Spec(
      signal: 'elbowAngle',
      start: 'high',
      range: (100, 150),
      calibration: 'any',
      extra: _arms,
      setup: _benchSetup,
      metrics: ['shoulderAngle'],
      labels: ('Dół', 'Wyciskanie', 'Wyprost ramion', 'Opuszczanie')),
  TechniquePattern.pull: _Spec(
      signal: 'elbowAngle',
      start: 'high',
      range: (90, 145),
      calibration: 'any',
      extra: _arms,
      setup: _benchSetup,
      metrics: ['trunkInclination'],
      labels: ('Pełne przyciągnięcie', 'Powrót', 'Ramiona wyprostowane', 'Przyciąganie')),
  TechniquePattern.curl: _Spec(
      signal: 'elbowAngle',
      start: 'high',
      range: (75, 140),
      calibration: 'any',
      extra: _arms,
      setup: _sideSetup,
      metrics: ['shoulderAngle'],
      labels: ('Pełne ugięcie', 'Opuszczanie', 'Ramiona wyprostowane', 'Uginanie')),
  TechniquePattern.elbowExtension: _Spec(
      signal: 'elbowAngle',
      start: 'low',
      range: (95, 150),
      calibration: 'any',
      extra: _arms,
      setup: _sideSetup,
      labels: ('Ugięcie', 'Prostowanie', 'Wyprost', 'Powrót')),
  TechniquePattern.raise: _Spec(
      signal: 'shoulderAngle',
      start: 'low',
      range: (30, 70),
      calibration: 'standing',
      view: CameraView.front,
      extra: _arms,
      setup: _frontSetup,
      metrics: ['elbowAngle'],
      labels: ('Ramiona w dole', 'Unoszenie', 'Ramiona w górze', 'Opuszczanie')),
  TechniquePattern.pullover: _Spec(
      signal: 'shoulderAngle',
      start: 'high',
      range: (45, 110),
      calibration: 'any',
      extra: _arms,
      setup: _sideSetup,
      labels: ('Ramiona przy tułowiu', 'Powrót', 'Ramiona w górze', 'Ściąganie')),
  TechniquePattern.crunch: _Spec(
      signal: 'hipAngle',
      start: 'high',
      range: (95, 120),
      hysteresis: 4,
      minRange: 15,
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Spięcie', 'Powrót', 'Pozycja wyjściowa', 'Unoszenie tułowia')),
  TechniquePattern.legRaise: _Spec(
      signal: 'hipAngle',
      start: 'high',
      range: (115, 155),
      calibration: 'any',
      setup: _benchSetup,
      labels: ('Nogi w górze', 'Opuszczanie', 'Nogi w dole', 'Unoszenie')),
  TechniquePattern.calf: _Spec(
      signal: 'ankleAngle',
      start: 'low',
      range: (118, 132),
      hysteresis: 3,
      minRange: 10,
      calibration: 'standing',
      extra: _feet,
      setup: '$_sideSetup Stopy muszą być dobrze widoczne.',
      labels: ('Pięty w dole', 'Wspięcie', 'Na palcach', 'Opuszczanie')),
  TechniquePattern.hold: _Spec(
      signal: 'bodyLineAngle',
      start: 'high',
      range: _noReps,
      calibration: 'any',
      setup: _benchSetup,
      metrics: ['hipAngle'],
      labels: ('', '', 'Pozycja', '')),
  TechniquePattern.tracking: _Spec(
      signal: 'trunkInclination',
      start: 'high',
      range: _noReps,
      calibration: 'any',
      setup: _sideSetup,
      metrics: ['kneeAngle', 'elbowAngle'],
      labels: ('', '', 'Ruch', '')),
};

ExerciseDefinition patternDefinition(Exercise ex) {
  final pattern = ex.pattern;
  final s = _specs[pattern]!;
  final (lowL, risingL, highL, fallingL) = s.labels;
  final fromLow = s.start == 'low';
  final focus = _focusLandmarks[ex.category] ?? const <String>[];
  final metrics = {...s.metrics, ...?_focusMetrics[ex.category]}.toList();
  final gate = _postureGates[ex.id];
  final frontRequired = {..._shoulders, ..._signalLandmarks(s.signal), ...s.extra, ...focus}.toList();
  return ExerciseDefinition(
    id: 'pattern-${pattern.name}',
    name: ex.name,
    family: pattern.name,
    requiredLandmarks: {..._legs, ...s.extra, ...focus}.toList(),
    requiredLandmarksByView: {
      CameraView.front: frontRequired,
      CameraView.rear: frontRequired,
      CameraView.frontSide: frontRequired,
    },
    requireSides: 'near',
    postureGate: gate == null ? null : (feature: 'trunkInclination', min: gate.$1, max: gate.$2),
    preferredCameraAngle: s.view,
    allowedCameraAngles: const [CameraView.side, CameraView.frontSide, CameraView.front, CameraView.rear],
    cameraSetup: s.setup,
    calibrationPose: s.calibration,
    occludableLandmarks:
        s.extra.contains('leftFootIndex') || ex.category == MuscleCategory.calves ? const ['leftHeel', 'rightHeel'] : _occludable,
    movementPhases: [
      PhaseDefinition('LOW', fromLow ? PhaseKind.start : PhaseKind.end, lowL),
      PhaseDefinition('RISING', PhaseKind.concentric, risingL),
      PhaseDefinition('HIGH', fromLow ? PhaseKind.end : PhaseKind.start, highL),
      PhaseDefinition('FALLING', PhaseKind.eccentric, fallingL),
    ],
    repetition: RepetitionConfig(
      signal: s.signal,
      startPosition: s.start,
      lowThreshold: s.range.$1,
      highThreshold: s.range.$2,
      hysteresis: s.hysteresis,
      minPhaseMs: 150,
      minRepMs: 700,
      maxRepMs: 20000,
      minRange: s.minRange,
      phases: const RepPhases(low: 'LOW', rising: 'RISING', high: 'HIGH', falling: 'FALLING'),
      countAt: fromLow ? 'high' : 'low',
      requireReturn: true,
    ),
    evaluationRules: const [],
    scoringConfiguration: const {},
    recognition: const [],
    comparisonFeatures: metrics,
    keyCheckpoints: const [],
    trackingMode: switch (pattern) {
      TechniquePattern.hold => 'hold',
      TechniquePattern.tracking => 'tracking',
      _ => 'reps',
    },
  );
}
