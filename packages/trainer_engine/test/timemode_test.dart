/// Time-mode (free tracking) regression tests with a synthetic front-view
/// figure. Imported 'time' profiles (e.g. farmer-walk) declare live checks on
/// the single 'HOLD' phase; the analyzer must pass that phase to _checkLive or
/// they never fire. Also covers: live errors are aggregated into the report
/// and dropped from currentErrors once the violation resolves.
library;

import 'package:test/test.dart';
import 'package:trainer_engine/trainer_engine.dart';

const _meta = CameraMetadata(width: 1280, height: 720, mirrored: false, facing: CameraFacing.environment, rotation: 0);
const _aspect = 1280 / 720;
const _dt = 1000 / 30;

/// Upright front-view figure; [shoulderTilt] lowers the LEFT shoulder in image
/// space, which trips farmer_walk_1 (shoulderHeightDifferenceRatio > 0.12).
PoseFrame _frontFrame(double t, [double shoulderTilt = 0]) {
  final lm = <String, Landmark>{};
  void put(String name, double x, double y, [double v = 0.9, double z = 0]) {
    lm[name] = Landmark(x: x / _aspect, y: y, z: z, visibility: v);
  }

  put('leftShoulder', 0.98, 0.4 + shoulderTilt);
  put('rightShoulder', 0.82, 0.4);
  put('leftHip', 0.98, 0.7);
  put('rightHip', 0.82, 0.7);
  put('leftKnee', 0.98, 0.95);
  put('rightKnee', 0.82, 0.95);
  put('leftAnkle', 0.98, 1.15);
  put('rightAnkle', 0.82, 1.15);
  put('leftHeel', 0.98, 1.17, 0.85);
  put('rightHeel', 0.82, 1.17, 0.85);
  put('leftFootIndex', 0.98, 1.19, 0.85);
  put('rightFootIndex', 0.82, 1.19, 0.85);
  put('leftElbow', 0.98, 0.55);
  put('rightElbow', 0.82, 0.55);
  put('leftWrist', 0.98, 0.7);
  put('rightWrist', 0.82, 0.7);
  put('nose', 0.9, 0.34, 0.9, -0.2);
  put('leftEye', 0.94, 0.33, 0.9, -0.2);
  put('rightEye', 0.86, 0.33, 0.9, -0.2);
  put('leftEar', 0.96, 0.34, 0.85);
  put('rightEar', 0.84, 0.34, 0.85);
  return PoseFrame(timestamp: t, landmarks: lm, modelConfidence: 0.9, cameraMetadata: _meta, source: 'synthetic');
}

List<PoseFrame> _seq(double start, List<(double, double)> parts) {
  final frames = <PoseFrame>[];
  var t = start;
  for (final (ms, tilt) in parts) {
    for (var k = 0; k < ms / _dt; k++) {
      frames.add(_frontFrame(t, tilt));
      t += _dt;
    }
  }
  return frames;
}

LiveState _feed(ExerciseAnalyzer a, List<PoseFrame> frames) {
  late LiveState s;
  for (final f in frames) {
    s = a.processFrame(f);
  }
  return s;
}

void main() {
  group('time tracking mode (SYNTHETIC farmer-walk)', () {
    test('runs live checks on the declared movement phase', () {
      final a = ExerciseAnalyzer(exercises['farmer-walk']!);
      final s = _feed(a, _seq(0, [(1500, 0.0), (1500, 0.09)]));
      expect(s.status, AnalyzerStatus.analysing);
      expect(s.phase, 'HOLD');
      expect(s.repCount, 0);
      expect(s.currentErrors.any((e) => e.type == 'farmer_walk_1'), isTrue);
    });

    test('aggregates live errors into the report (no rep boundary exists)', () {
      final a = ExerciseAnalyzer(exercises['farmer-walk']!);
      _feed(a, _seq(0, [(1500, 0.0), (1500, 0.09)]));
      final r = a.endSet();
      expect(r.repetitionCount, 0);
      expect(r.detectedErrors.any((e) => e.type == 'farmer_walk_1'), isTrue);
    });

    test('drops a resolved live error from currentErrors', () {
      final a = ExerciseAnalyzer(exercises['farmer-walk']!);
      final bad = _feed(a, _seq(0, [(1500, 0.0), (1500, 0.09)]));
      expect(bad.currentErrors.any((e) => e.type == 'farmer_walk_1'), isTrue);
      final good = _feed(a, _seq(3200, [(1500, 0.0)]));
      expect(good.currentErrors.any((e) => e.type == 'farmer_walk_1'), isFalse);
    });
  });
}
