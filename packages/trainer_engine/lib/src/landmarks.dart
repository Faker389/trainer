/// Canonical, model-independent landmark set. Pose models are mapped onto these
/// names by adapters, so the rest of the engine never depends on a model topology.
const landmarkNames = <String>[
  'nose',
  'leftEye',
  'rightEye',
  'leftEar',
  'rightEar',
  'leftShoulder',
  'rightShoulder',
  'leftElbow',
  'rightElbow',
  'leftWrist',
  'rightWrist',
  'leftIndex',
  'rightIndex',
  'leftHip',
  'rightHip',
  'leftKnee',
  'rightKnee',
  'leftAnkle',
  'rightAnkle',
  'leftHeel',
  'rightHeel',
  'leftFootIndex',
  'rightFootIndex',
];

enum Side { left, right }

Side otherSide(Side s) => s == Side.left ? Side.right : Side.left;

/// e.g. sided(Side.left, 'Knee') == 'leftKnee'
String sided(Side side, String base) => '${side.name}$base';

const _sidedBases = {
  'eye', 'ear', 'shoulder', 'elbow', 'wrist', 'index', 'hip', 'knee', 'ankle', 'heel', 'footIndex',
};

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Expands profile rule names into canonical landmark names: sided bases
/// ("shoulder") become [leftShoulder, rightShoulder]; canonical names pass
/// through; unknown names are dropped.
List<String> expandLandmarkNames(List<String>? names) {
  final out = <String>[];
  for (final n in names ?? const <String>[]) {
    if (landmarkNames.contains(n)) {
      out.add(n);
    } else if (_sidedBases.contains(n)) {
      out.add('left${_cap(n)}');
      out.add('right${_cap(n)}');
    }
  }
  return out;
}

/// Pairs swapped when an image is mirrored.
const mirrorPairs = <(String, String)>[
  ('leftEye', 'rightEye'),
  ('leftEar', 'rightEar'),
  ('leftShoulder', 'rightShoulder'),
  ('leftElbow', 'rightElbow'),
  ('leftWrist', 'rightWrist'),
  ('leftIndex', 'rightIndex'),
  ('leftHip', 'rightHip'),
  ('leftKnee', 'rightKnee'),
  ('leftAnkle', 'rightAnkle'),
  ('leftHeel', 'rightHeel'),
  ('leftFootIndex', 'rightFootIndex'),
];

/// Bones drawn by skeleton overlays.
const skeletonConnections = <(String, String)>[
  ('leftShoulder', 'rightShoulder'),
  ('leftShoulder', 'leftElbow'),
  ('leftElbow', 'leftWrist'),
  ('rightShoulder', 'rightElbow'),
  ('rightElbow', 'rightWrist'),
  ('leftShoulder', 'leftHip'),
  ('rightShoulder', 'rightHip'),
  ('leftHip', 'rightHip'),
  ('leftHip', 'leftKnee'),
  ('leftKnee', 'leftAnkle'),
  ('rightHip', 'rightKnee'),
  ('rightKnee', 'rightAnkle'),
  ('leftAnkle', 'leftHeel'),
  ('leftHeel', 'leftFootIndex'),
  ('leftAnkle', 'leftFootIndex'),
  ('rightAnkle', 'rightHeel'),
  ('rightHeel', 'rightFootIndex'),
  ('rightAnkle', 'rightFootIndex'),
  ('leftEar', 'leftShoulder'),
  ('rightEar', 'rightShoulder'),
];
