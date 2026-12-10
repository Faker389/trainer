/// Whole-database smoke coverage (SYNTHETIC): every exercise definition is
/// replayed through the analyzer with a neutral figure in its preferred
/// view/posture. Proves no profile crashes the pipeline or yields a broken
/// report — NOT that its thresholds are correct (that needs labelled data).
/// Mirrors test/coverage.test.ts in the TS engine.
library;

import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:trainer_engine/trainer_engine.dart';

const _meta = CameraMetadata(width: 1280, height: 720, mirrored: false, facing: CameraFacing.environment, rotation: 0);
const _aspect = 1280 / 720;
const _dt = 1000 / 30;

String _postureFor(String id) {
  if (RegExp(r'pull-up|chin-up|dead-hang|hanging-leg-raise').hasMatch(id)) return 'hanging';
  if (RegExp(r'push-up|ab-wheel|plank|mountain|superman|burpee|bear-crawl').hasMatch(id)) return 'horizontal';
  if (RegExp(r'bench-press|bench_press|skull-crusher|crunch|sit-up|lying-|hip-thrust|glute-bridge|db-fly|cable-crunch').hasMatch(id)) {
    return 'horizontal';
  }
  if (RegExp(r'seated-|leg-press|leg-extension|stationary-bike|pec-deck|chest-press-machine|machine-shoulder-press|lat-pulldown|preacher|concentration')
      .hasMatch(id)) {
    return 'seated';
  }
  return 'standing';
}

/// Side-view stick figure (x in height units; converted to normalized coords).
Map<String, Landmark> _sideFigure({double shin = 0, double thigh = 2, double torso = 1}) {
  const s = 0.8;
  const lShin = 0.27 * s, lThigh = 0.27 * s, lTorso = 0.32 * s, lArm = 0.36 * s, lHead = 0.12 * s, lFoot = 0.17 * s;
  const rad = 3.141592653589793 / 180;
  const ax = _aspect * 0.5, ay = 0.93;
  final lm = <String, Landmark>{};
  void put(String n, double x, double y, [double v = 0.95, double z = 0]) {
    lm[n] = Landmark(x: x / _aspect, y: y, z: z, visibility: v);
  }

  final kx = ax + lShin * math.sin(shin * rad), ky = ay - lShin * math.cos(shin * rad);
  final hx = kx - lThigh * math.sin(thigh * rad), hy = ky - lThigh * math.cos(thigh * rad);
  final sx = hx + lTorso * math.sin(torso * rad), sy = hy - lTorso * math.cos(torso * rad);
  final wx = sx, wy = sy + lArm;
  final ex = sx, ey = sy + lArm * 0.52;
  final earX = sx + 0.2 * lHead * math.sin(torso * rad), earY = sy - lHead * math.cos(torso * rad) * 0.8;
  for (final (base, p, v) in [
    ('Shoulder', (sx, sy), 0.95),
    ('Elbow', (ex, ey), 0.95),
    ('Wrist', (wx, wy), 0.95),
    ('Index', (wx, wy + 0.03), 0.9),
    ('Hip', (hx, hy), 0.95),
    ('Knee', (kx, ky), 0.95),
    ('Ankle', (ax, ay), 0.95),
    ('Heel', (ax - 0.05 * s, ay + 0.02 * s), 0.9),
    ('FootIndex', (ax + lFoot - 0.05 * s, ay + 0.03 * s), 0.9),
    ('Ear', (earX, earY), 0.9),
    ('Eye', (earX + 0.05 * s, earY - 0.005), 0.9),
  ]) {
    put('left$base', p.$1, p.$2, v, -0.1);
    put('right$base', p.$1 - 0.008, p.$2 - 0.004, 0.6, 0.1);
  }
  put('nose', earX + 0.07 * s, earY + 0.01, 0.9, -0.15);
  return lm;
}

/// Symmetric front-view figure, arms at sides.
Map<String, Landmark> _frontFigure() {
  const s = 0.8;
  const cx = _aspect * 0.5;
  final lm = <String, Landmark>{};
  void put(String n, double x, double y, [double v = 0.9, double z = 0]) {
    lm[n] = Landmark(x: x / _aspect, y: y, z: z, visibility: v);
  }

  final shY = 0.5 - 0.36 * s, hipY = 0.5 - 0.04 * s, kY = 0.5 + 0.23 * s, anY = 0.5 + 0.5 * s;
  final shX = 0.1 * s, hipX = 0.07 * s, anX = 0.09 * s;
  for (final (side, g) in [('left', 1.0), ('right', -1.0)]) {
    put('${side}Shoulder', cx + g * shX, shY);
    put('${side}Elbow', cx + g * (shX + 0.02 * s), (shY + hipY) / 2 + 0.04 * s);
    put('${side}Wrist', cx + g * (shX + 0.02 * s), hipY + 0.1 * s);
    put('${side}Index', cx + g * (shX + 0.02 * s), hipY + 0.13 * s);
    put('${side}Hip', cx + g * hipX, hipY);
    put('${side}Knee', cx + g * (hipX + 0.02 * s), kY);
    put('${side}Ankle', cx + g * anX, anY);
    put('${side}Heel', cx + g * anX, anY + 0.02 * s);
    put('${side}FootIndex', cx + g * (anX + 0.03 * s), anY + 0.02 * s);
    put('${side}Eye', cx + g * 0.03 * s, shY - 0.09 * s, 0.9, -0.2);
    put('${side}Ear', cx + g * 0.07 * s, shY - 0.08 * s, 0.85);
  }
  put('nose', cx, shY - 0.07 * s, 0.92, -0.2);
  return lm;
}

Map<String, Landmark> _figureFor(String view, String posture) {
  if (view == 'front') return _frontFigure();
  var lm = posture == 'seated' ? _sideFigure(thigh: 82) : _sideFigure();
  if (posture == 'horizontal') {
    // Rotate about the left hip -> body horizontal, head toward +x.
    final hip = lm['leftHip']!;
    lm = {
      for (final e in lm.entries)
        e.key: Landmark(
          x: hip.x - (e.value.y - hip.y),
          y: hip.y + (e.value.x - hip.x),
          z: e.value.z,
          visibility: e.value.visibility,
        ),
    };
  } else if (posture == 'hanging') {
    // Arms overhead: reflect elbow/wrist/index vertically about the shoulder.
    lm = Map.of(lm);
    for (final side in ['left', 'right']) {
      final sh = lm['${side}Shoulder'];
      if (sh == null) continue;
      for (final part in ['Elbow', 'Wrist', 'Index']) {
        final p = lm['$side$part'];
        if (p != null) {
          lm['$side$part'] = Landmark(x: p.x, y: sh.y - (p.y - sh.y), z: p.z, visibility: p.visibility);
        }
      }
    }
  }
  return lm;
}

List<PoseFrame> _seq(String view, String posture, [double seconds = 3]) {
  final lm = _figureFor(view, posture);
  return [
    for (var i = 0; i < seconds * 30; i++)
      PoseFrame(timestamp: i * _dt, landmarks: lm, modelConfidence: 0.95, cameraMetadata: _meta, source: 'synthetic'),
  ];
}

void main() {
  group('exercise database coverage (SYNTHETIC)', () {
    test('no profile crashes the analyzer and every report is well-formed', () {
      final noPerson = <String>[];
      final badReport = <String>[];
      for (final def in exercises.values) {
        final view = def.preferredCameraAngle == CameraView.front ? 'front' : 'side';
        final posture = _postureFor(def.id);
        final a = ExerciseAnalyzer(def);
        TechniqueAnalysis report;
        try {
          for (final f in _seq(view, posture)) {
            a.processFrame(f);
          }
          report = a.endSet();
        } catch (e) {
          fail('${def.id} crashed: $e');
        }
        if (report.processingMetrics.framesAnalysed == 0) noPerson.add(def.id);
        final metricsOk = report.cameraQuality.usableFrameRatio.isFinite &&
            report.analysisConfidence.isFinite &&
            report.processingMetrics.meanEngineMs.isFinite;
        if (report.exerciseId != def.id || !metricsOk) badReport.add(def.id);
      }
      expect(noPerson, isEmpty, reason: 'analyzer accepted no frames for: $noPerson');
      expect(badReport, isEmpty, reason: 'malformed reports for: $badReport');
    });
  });
}
