import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' as mlkit;
import 'package:path_provider/path_provider.dart';
import 'package:trainer_engine/trainer_engine.dart';

import '../data/dates.dart';
import '../data/models.dart';
import 'report_screen.dart';
import 'skeleton_painter.dart';

/// Camera -> ML Kit pose (BlazePose, 33 points) -> trainer_engine -> skeleton overlay + feedback.
class LiveScreen extends StatefulWidget {
  final ExerciseDefinition exercise;
  final CameraDescription camera;
  final List<CameraDescription> cameras;
  final ResolutionPreset resolution;
  final bool accurateModel;
  final bool voice;

  /// Logbook exercise the reps can be saved to from the report.
  final Exercise? logExercise;
  const LiveScreen({
    super.key,
    required this.exercise,
    required this.camera,
    this.cameras = const [],
    required this.resolution,
    required this.accurateModel,
    required this.voice,
    this.logExercise,
  });

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  static const _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  CameraController? _controller;
  late final mlkit.PoseDetector _detector;
  late final ExerciseAnalyzer _analyzer;
  late CameraDescription _camera;
  final _tts = FlutterTts();
  final _clock = Stopwatch()..start();
  bool _busy = false;
  bool _closing = false;
  bool _switching = false;

  /// Lustrzany podgląd dla tylnej kamery — jak lustro na siłowni.
  /// Przednia kamera jest odbita z natury, więc dotyczy tylko tylnej.
  bool _mirror = true;
  String? _error;
  String? _frameError;
  LiveState? _state;
  double? _brightness;
  double _lastBrightnessAt = double.negativeInfinity;

  /// Frames captured for the validation dataset (exported via the debug save
  /// button into the *.landmarks.json format consumed by `npm run validate`).
  /// Capped at ~5 min @30fps so a forgotten session can't eat memory.
  static const _recordCap = 9000;
  final List<PoseFrame> _recorded = [];

  List<CameraDescription> get _cams => widget.cameras.isNotEmpty ? widget.cameras : [widget.camera];
  bool get _front => _camera.lensDirection == CameraLensDirection.front;

  @override
  void initState() {
    super.initState();
    _camera = widget.camera;
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _detector = mlkit.PoseDetector(
      options: mlkit.PoseDetectorOptions(
        model: widget.accurateModel ? mlkit.PoseDetectionModel.accurate : mlkit.PoseDetectionModel.base,
        mode: mlkit.PoseDetectionMode.stream,
      ),
    );
    _analyzer = ExerciseAnalyzer(
      widget.exercise,
      candidates: exercises.containsKey(widget.exercise.id) ? exercises.values.toList() : null,
    );
    if (widget.voice) _tts.setLanguage('pl-PL');
    _startCamera();
  }

  Future<void> _flipCamera() async {
    final cams = _cams;
    if (cams.length < 2 || _switching || _closing) return;
    _switching = true;
    final c = _controller;
    _controller = null;
    if (c != null) {
      if (c.value.isStreamingImages) await c.stopImageStream().catchError((_) {});
      await c.dispose();
    }
    if (mounted) {
      setState(() {
        _error = null;
        _camera = cams[(cams.indexOf(_camera) + 1) % cams.length];
      });
    }
    await _startCamera();
    _switching = false;
  }

  Future<void> _startCamera() async {
    final controller = CameraController(
      _camera,
      widget.resolution,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.yuv420 : ImageFormatGroup.bgra8888,
    );
    try {
      await controller.initialize();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await controller.startImageStream(_onImage);
    } on CameraException catch (e) {
      if (mounted) setState(() => _error = e.description ?? e.code);
      return;
    }
    if (!mounted) {
      controller.dispose();
      return;
    }
    setState(() => _controller = controller);
  }

  @override
  void dispose() {
    _closing = true;
    final c = _controller;
    _controller = null;
    if (c != null) {
      if (c.value.isStreamingImages) c.stopImageStream().catchError((_) {});
      c.dispose();
    }
    _detector.close();
    _tts.stop();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  Future<void> _onImage(CameraImage image) async {
    if (_busy || _closing) return;
    _busy = true;
    try {
      final rotation = _rotation();
      final input = _inputImage(image, rotation);
      if (input == null) return;
      final ts = _clock.elapsedMicroseconds / 1000;
      if (ts - _lastBrightnessAt > 500) {
        _lastBrightnessAt = ts;
        _brightness = _meanLuma(image);
      }
      final poses = await _detector.processImage(input);
      if (_closing) return;
      final inferenceMs = _clock.elapsedMicroseconds / 1000 - ts;

      // On Android ML Kit returns coordinates in the rotated (upright) image; on iOS frames are already upright.
      final turned = Platform.isAndroid && (rotation == 90 || rotation == 270);
      final w = (turned ? image.height : image.width).toDouble();
      final h = (turned ? image.width : image.height).toDouble();
      final frame = _toPoseFrame(poses.firstOrNull, ts, w, h, inferenceMs);
      if (_recorded.length < _recordCap) _recorded.add(frame);
      final state = _analyzer.processFrame(frame);
      final voice = state.feedback?.voice;
      if (widget.voice && voice != null) _tts.speak(voice);
      if (mounted) {
        setState(() {
          _state = state;
          _frameError = null;
        });
      }
    } catch (e) {
      debugPrint('pose frame failed: $e');
      if (mounted && !_closing) setState(() => _frameError = '$e');
    } finally {
      _busy = false;
    }
  }

  int _rotation() {
    final sensor = _camera.sensorOrientation;
    // iOS: matches the official google_mlkit camera example (sensor orientation
    // only). If pose coordinates look rotated on iOS, re-verify against the
    // device orientation + lens direction formula before changing this.
    if (Platform.isIOS) return sensor;
    final device = _orientations[_controller?.value.deviceOrientation ?? DeviceOrientation.portraitUp] ?? 0;
    return _front ? (sensor + device) % 360 : (sensor - device + 360) % 360;
  }

  mlkit.InputImage? _inputImage(CameraImage image, int rotation) {
    final rot = mlkit.InputImageRotationValue.fromRawValue(rotation);
    if (rot == null) return null;
    final size = Size(image.width.toDouble(), image.height.toDouble());
    if (Platform.isAndroid) {
      // ML Kit's Android plugin only accepts NV21/YV12, while CameraX always streams YUV_420_888.
      final bytes = image.planes.length == 1 ? image.planes.first.bytes : _yuv420ToNv21(image);
      return mlkit.InputImage.fromBytes(
        bytes: bytes,
        metadata: mlkit.InputImageMetadata(
            size: size, rotation: rot, format: mlkit.InputImageFormat.nv21, bytesPerRow: image.width),
      );
    }
    final format = mlkit.InputImageFormatValue.fromRawValue(image.format.raw as int);
    if (format == null) return null;
    return mlkit.InputImage.fromBytes(
      bytes: image.planes.first.bytes,
      metadata: mlkit.InputImageMetadata(
          size: size, rotation: rot, format: format, bytesPerRow: image.planes.first.bytesPerRow),
    );
  }

  /// Packs YUV_420_888 planes (any row/pixel stride) into a tightly packed NV21 buffer.
  static Uint8List _yuv420ToNv21(CameraImage image) {
    final w = image.width, h = image.height;
    final yPlane = image.planes[0], uPlane = image.planes[1], vPlane = image.planes[2];
    final cw = w ~/ 2, ch = h ~/ 2;
    final out = Uint8List(w * h + 2 * cw * ch);
    final yBytes = yPlane.bytes, yStride = yPlane.bytesPerRow;
    var o = 0;
    if (yStride == w && yBytes.length >= w * h) {
      out.setRange(0, w * h, yBytes);
      o = w * h;
    } else {
      for (var r = 0; r < h; r++) {
        out.setRange(o, o + w, yBytes, r * yStride);
        o += w;
      }
    }
    final uBytes = uPlane.bytes, vBytes = vPlane.bytes;
    final uvStride = uPlane.bytesPerRow, uvPixel = uPlane.bytesPerPixel ?? 1;
    if (uvPixel == 2) {
      // Semi-planar layout: the V-plane buffer already holds interleaved VU
      // samples — that IS the NV21 chroma region. It may be one byte short at
      // the end (the last U lives in the U-plane buffer), so the tail row
      // falls back to per-byte interleaving.
      final row = cw * 2;
      for (var r = 0; r < ch; r++) {
        final i = r * uvStride;
        if (i + row <= vBytes.length) {
          out.setRange(o, o + row, vBytes, i);
        } else {
          for (var j = 0; j < row; j++) {
            final k = i + j;
            out[o + j] = j.isEven
                ? (k < vBytes.length ? vBytes[k] : 0)
                : (k - 1 < uBytes.length ? uBytes[k - 1] : 0);
          }
        }
        o += row;
      }
      return out;
    }
    for (var r = 0; r < ch; r++) {
      var i = r * uvStride;
      for (var c = 0; c < cw; c++, i += uvPixel) {
        out[o++] = vBytes[i];
        out[o++] = uBytes[i];
      }
    }
    return out;
  }

  /// Mean luma in [0, 1], sampled sparsely from the first plane.
  double? _meanLuma(CameraImage image) {
    final bytes = image.planes.first.bytes;
    if (bytes.isEmpty) return null;
    final bgra = image.format.group == ImageFormatGroup.bgra8888;
    final step = bgra ? 4 * 97 : 97;
    final limit = bgra ? bytes.length : image.width * image.height;
    var sum = 0, n = 0;
    for (var i = bgra ? 1 : 0; i < limit && i < bytes.length; i += step) {
      sum += bytes[i];
      n++;
    }
    return n == 0 ? null : sum / n / 255;
  }

  PoseFrame _toPoseFrame(mlkit.Pose? pose, double ts, double w, double h, double inferenceMs) {
    final landmarks = <String, Landmark>{};
    var visSum = 0.0;
    if (pose != null) {
      for (final name in landmarkNames) {
        final l = pose.landmarks[mlkit.PoseLandmarkType.values.byName(name)];
        if (l == null) continue;
        final visibility = l.likelihood.clamp(0.0, 1.0);
        landmarks[name] = Landmark(x: l.x / w, y: l.y / h, z: l.z / w, visibility: visibility);
        visSum += visibility;
      }
    }
    return PoseFrame(
      timestamp: ts,
      landmarks: landmarks,
      modelConfidence: landmarks.isEmpty ? 0 : visSum / landmarks.length,
      cameraMetadata: CameraMetadata(
        width: w,
        height: h,
        // ML Kit sees the raw sensor image, so left/right are anatomical even for the front camera.
        mirrored: false,
        facing: _front ? CameraFacing.user : CameraFacing.environment,
        brightness: _brightness,
      ),
      source: 'mlkit-pose',
      inferenceMs: inferenceMs,
    );
  }

  /// Debug builds only: dump recorded frames as a validation landmark file
  /// ({frames: [...]}) into the documents dir. Copy it to
  /// packages/engine/validation/real/ and add an annotations.json entry to
  /// include the recording in `npm run validate`.
  Future<void> _exportRecording() async {
    if (_recorded.isEmpty) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final name = '${widget.exercise.id}_${_clock.elapsedMilliseconds}.landmarks.json';
      final file = File('${dir.path}/$name');
      await file.writeAsString(jsonEncode({'frames': _recorded.map((f) => f.toJson()).toList()}));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Zapisano ${_recorded.length} klatek: ${file.path}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Eksport nie powiódł się: $e')));
      }
    }
  }

  Future<void> _endSet() async {
    _closing = true;
    final c = _controller;
    if (c != null && c.value.isStreamingImages) await c.stopImageStream().catchError((_) {});
    _tts.stop();
    final report = _analyzer.endSet();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ReportScreen(exercise: widget.exercise, report: report, logExercise: widget.logExercise),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final state = _state;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(widget.exercise.name),
        actions: [
          if (_cams.length > 1)
            IconButton(
              icon: const Icon(Icons.cameraswitch),
              tooltip: 'Odwróć kamerę (przód/tył)',
              onPressed: _switching ? null : _flipCamera,
            ),
          if (!_front)
            IconButton(
              icon: Icon(_mirror ? Icons.flip : Icons.flip_outlined,
                  color: _mirror ? Theme.of(context).colorScheme.primary : null),
              tooltip: 'Lustrzany podgląd (jak lustro)',
              onPressed: () => setState(() => _mirror = !_mirror),
            ),
          if (kDebugMode)
            IconButton(
              icon: const Icon(Icons.save_alt),
              tooltip: 'Eksportuj nagranie do datasetu (${_recorded.length} klatek)',
              onPressed: _recorded.isEmpty ? null : _exportRecording,
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text('Kamera niedostępna: $_error'))
          : controller == null || !controller.value.isInitialized
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  children: [
                    Center(
                      child: Transform(
                        alignment: Alignment.center,
                        transform: !_front && _mirror
                            ? (Matrix4.identity()..scaleByDouble(-1.0, 1.0, 1.0, 1.0))
                            : Matrix4.identity(),
                        child: Stack(
                          children: [
                            CameraPreview(controller),
                            if (state != null)
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: SkeletonPainter(
                                    pose: state.pose,
                                    aspect: state.aspect,
                                    mirror: _front,
                                    color: _statusColor(state.status),
                                    jointColors: _errorJointColors(state).$1,
                                    linkColors: _errorJointColors(state).$2,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (state != null) _Hud(state: state),
                    if (_frameError != null)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 90,
                        child: _Banner(text: 'Błąd detekcji: $_frameError', color: Colors.red.shade900),
                      ),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 24,
                      child: FilledButton.icon(
                        icon: const Icon(Icons.stop),
                        label: const Padding(padding: EdgeInsets.all(10), child: Text('Zakończ serię')),
                        onPressed: _endSet,
                      ),
                    ),
                  ],
                ),
    );
  }
}

/// Per-joint and per-bone colors for landmarks involved in live-detected
/// errors. Highest severity wins when several errors touch the same joint.
(Map<String, Color>, Map<String, Color>) _errorJointColors(LiveState state) {
  if (state.currentErrors.isEmpty) return const ({}, {});
  const rank = {Severity.low: 1, Severity.moderate: 2, Severity.high: 3};
  final sev = <String, Severity>{};
  for (final e in state.currentErrors) {
    for (final j in e.affectedJoints) {
      final prev = sev[j];
      if (prev == null || rank[e.severity]! > rank[prev]!) sev[j] = e.severity;
    }
  }
  if (sev.isEmpty) return const ({}, {});
  Color colorOf(Severity s) => switch (s) {
        Severity.high => Colors.red.shade600,
        Severity.moderate => Colors.orange.shade700,
        _ => Colors.yellow.shade700,
      };
  final joints = {for (final e in sev.entries) e.key: colorOf(e.value)};
  final links = <String, Color>{};
  for (final (a, b) in skeletonConnections) {
    final sa = sev[a], sb = sev[b];
    if (sa == null || sb == null) continue;
    links['$a-$b'] = colorOf(rank[sa]! >= rank[sb]! ? sa : sb);
  }
  return (joints, links);
}

Color _statusColor(AnalyzerStatus s) => switch (s) {
      AnalyzerStatus.analysing => const Color(0xFF10B981),
      AnalyzerStatus.calibrating => Colors.amber,
      AnalyzerStatus.paused => Colors.orange,
      AnalyzerStatus.noPerson => Colors.white54,
    };

Color _cueColor(FeedbackItem f) => switch (f.kind) {
      FeedbackKind.safety => Colors.red.shade700,
      FeedbackKind.technique => f.severity == Severity.high ? Colors.red.shade600 : Colors.orange.shade700,
      FeedbackKind.setup => Colors.blueGrey.shade700,
      FeedbackKind.rep || FeedbackKind.info => const Color(0xFF047857),
    };

const _metricLabels = {'ankleAngle': 'Kąt skokowy', 'trunkInclination': 'Pochylenie tułowia'};

String _metricValue(KeyMetric m) => m.unit == 'deg' ? '${m.value.round()}°' : fmtNum(m.value);

class _Hud extends StatelessWidget {
  final LiveState state;
  const _Hud({required this.state});

  @override
  Widget build(BuildContext context) {
    final cal = state.calibration;
    final analysing = state.status == AnalyzerStatus.analysing;
    final guidance = !analysing && cal.guidance.isNotEmpty ? cal.guidance.first : null;
    return Positioned(
      left: 12,
      right: 12,
      top: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (state.holdActive || state.holdCount > 0)
                _Chip(label: 'Utrzymanie', value: '${(state.totalHoldMs / 1000).toStringAsFixed(0)} s')
              else
                _Chip(label: 'Powtórzenia', value: '${state.repCount}'),
              const SizedBox(width: 8),
              if (state.setScore != null) _Chip(label: 'Ocena', value: '${state.setScore}'),
              const Spacer(),
              if (state.phaseLabel != null && state.phaseLabel!.isNotEmpty)
                _Chip(label: 'Faza', value: state.phaseLabel!),
            ],
          ),
          if (analysing && state.keyMetrics.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in state.keyMetrics.take(3))
                _Chip(label: _metricLabels[m.name] ?? m.label, value: _metricValue(m)),
            ]),
          ],
          if (!analysing && cal.progress > 0 && cal.progress < 1) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: cal.progress),
          ],
          if (guidance != null) _Banner(text: guidance, color: Colors.black87),
          for (final cue in state.visualCues)
            if (cue.text != guidance) _Banner(text: cue.text, color: _cueColor(cue)),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label, value;
  const _Chip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 11, color: Colors.white70)),
            Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          ],
        ),
      );
}

class _Banner extends StatelessWidget {
  final String text;
  final Color color;
  const _Banner({required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: const TextStyle(fontSize: 16)),
      );
}
