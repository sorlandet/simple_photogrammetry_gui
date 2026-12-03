import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

/// Below this many photos, a reconstruction usually fails.
const fewPhotoCount = 20;

/// A photo softer than half the middle score. A side view scores lower, so a
/// milder drop is kept.
const blurryFractionOfMedian = 0.5;

/// The same picture shifted by a few pixels. A real change of angle on a walk
/// around starts further away and is kept.
const duplicateHashDistance = 4;

/// Longest side used for the sharpness score, in pixels.
const sharpnessLongEdge = 256;

/// Shapes within this ratio count as the same.
const aspectRatioTolerance = 1.03;

/// One photo after it has been measured. [sharpness] is the variance of a
/// Laplacian on a small copy.
class PhotoScore {
  const PhotoScore({
    required this.name,
    required this.width,
    required this.height,
    required this.sharpness,
  });

  final String name;
  final int width;
  final int height;
  final double sharpness;

  int get sharpnessLabel => sharpness.round();
}

/// Photos that look like the same frame. [kept] is the sharpest name.
class DuplicateGroup {
  const DuplicateGroup({required this.names, required this.kept});

  final List<String> names;
  final String kept;

  List<String> get leftOut => [
    for (final name in names)
      if (name != kept) name,
  ];
}

/// What the preflight found. An empty report does not warn.
class PhotoCheck {
  const PhotoCheck({
    required this.photoCount,
    required this.scores,
    required this.blurry,
    required this.duplicates,
    required this.differentSize,
    required this.differentShape,
    required this.commonWidth,
    required this.commonHeight,
    required this.sizesShareMajority,
    required this.shapesShareMajority,
    required this.leaveOut,
  });

  final int photoCount;
  final List<PhotoScore> scores;
  final List<PhotoScore> blurry;
  final List<DuplicateGroup> duplicates;
  final List<PhotoScore> differentSize;
  final List<PhotoScore> differentShape;

  /// The size most photos share. Null when no size is ahead of the others.
  final int? commonWidth;
  final int? commonHeight;
  final bool sizesShareMajority;
  final bool shapesShareMajority;

  /// Names to move aside when the user leaves the flagged photos out.
  final List<String> leaveOut;

  bool get tooFew => photoCount < fewPhotoCount;

  bool get hasWarnings =>
      tooFew ||
      blurry.isNotEmpty ||
      duplicates.isNotEmpty ||
      differentSize.isNotEmpty ||
      differentShape.isNotEmpty;
}

/// Measures every photo in [directory]. A file that cannot be decoded still
/// counts toward [fewPhotoCount].
PhotoCheck checkPhotos(String directory, {bool keepNearDuplicates = false}) {
  final names = [...photoNamesIn(directory)]..sort(comparePhotoNames);
  final scores = <PhotoScore>[];
  final hashes = <String, int>{};
  for (final name in names) {
    final decoded = img.decodeImage(
      File(path.join(directory, name)).readAsBytesSync(),
    );
    if (decoded == null) continue;
    final photo = img.bakeOrientation(decoded);
    scores.add(
      PhotoScore(
        name: name,
        width: photo.width,
        height: photo.height,
        sharpness: _laplacianVariance(_grayLongEdge(photo, sharpnessLongEdge)),
      ),
    );
    hashes[name] = _dHash(photo);
  }

  final blurry = _blurryPhotos(scores);
  // A turntable keeps every frame of a slow turn, and of a clip that loops.
  final duplicates = keepNearDuplicates
      ? const <DuplicateGroup>[]
      : _duplicateGroups(scores, hashes);
  final sizes = _split(scores, _sameSize);
  final shapes = _split(scores, _sameShape);
  final common = sizes.majority ? sizes.reference : null;

  final leaveOut = <String>{
    for (final photo in blurry) photo.name,
    for (final group in duplicates) ...group.leftOut,
    if (sizes.majority)
      for (final photo in sizes.flagged) photo.name,
    if (shapes.majority)
      for (final photo in shapes.flagged) photo.name,
  }.toList()..sort(comparePhotoNames);

  return PhotoCheck(
    photoCount: names.length,
    scores: scores,
    blurry: blurry,
    duplicates: duplicates,
    differentSize: sizes.flagged,
    differentShape: shapes.flagged,
    commonWidth: common?.width,
    commonHeight: common?.height,
    sizesShareMajority: sizes.majority,
    shapesShareMajority: shapes.majority,
    leaveOut: leaveOut,
  );
}

/// True when [imageFolder] is a folder inside the project, so leaving photos
/// out cannot move a folder the user picked from somewhere else.
bool photosLiveInProject(String projectPath, String imageFolder) {
  if (projectPath.isEmpty || imageFolder.isEmpty) return false;
  final root = path.normalize(projectPath);
  final folder = path.normalize(imageFolder);
  return folder != root && path.isWithin(root, folder);
}

/// Moves [names] from [imageFolder] into `<project>/left-out`. Returns false
/// when the photos are outside the project, or a name is not a single file
/// in that folder. Nothing is moved unless every name can be moved.
bool leaveFlaggedPhotos({
  required String projectPath,
  required String imageFolder,
  required Iterable<String> names,
}) {
  if (!photosLiveInProject(projectPath, imageFolder)) return false;
  final sources = <File>[];
  for (final name in names) {
    if (name.isEmpty ||
        path.basename(name) != name ||
        name == '.' ||
        name == '..') {
      return false;
    }
    final file = File(path.join(imageFolder, name));
    if (!file.existsSync()) return false;
    sources.add(file);
  }
  if (sources.isEmpty) return true;
  final destination = Directory(path.join(projectPath, 'left-out'));
  destination.createSync(recursive: true);
  final targets = <File>[];
  for (final source in sources) {
    final target = File(
      path.join(
        destination.path,
        _freeName(destination, path.basename(source.path)),
      ),
    );
    targets.add(target);
  }
  final moved = <(File, File)>[];
  for (var i = 0; i < sources.length; i++) {
    try {
      sources[i].renameSync(targets[i].path);
      moved.add((targets[i], sources[i]));
    } catch (_) {
      for (final (now, back) in moved.reversed) {
        try {
          now.renameSync(back.path);
        } catch (_) {}
      }
      return false;
    }
  }
  return true;
}

/// Runs [checkPhotos] off the UI isolate. The closure is built here, in a
/// synchronous function, so it does not capture the caller's async completer.
Future<PhotoCheck> checkPhotosAway(
  String directory, {
  bool keepNearDuplicates = false,
}) => Isolate.run(
  () => checkPhotos(directory, keepNearDuplicates: keepNearDuplicates),
);

String fewPhotosSentence(int count) {
  final noun = count == 1 ? 'photo' : 'photos';
  return '$count $noun. About $fewPhotoCount or more usually reconstruct.';
}

String duplicateSentence(DuplicateGroup group) {
  final alike = _joinNames(group.names);
  final dropped = _joinNames(group.leftOut);
  final verb = group.leftOut.length == 1 ? 'is' : 'are';
  return '$alike look alike. $dropped $verb left out.';
}

String sizeSentence(PhotoScore photo, {int? commonWidth, int? commonHeight}) {
  final own = '${photo.name} is ${photo.width}×${photo.height}.';
  if (commonWidth == null || commonHeight == null) return own;
  return '$own Most photos are $commonWidth×$commonHeight.';
}

String shapeSentence(PhotoScore photo) => '${photo.name} is a different shape.';

List<PhotoScore> _blurryPhotos(List<PhotoScore> scores) {
  if (scores.length < 2) return const [];
  final values = [for (final score in scores) score.sharpness]..sort();
  final median = values.length.isOdd
      ? values[values.length ~/ 2]
      : (values[values.length ~/ 2 - 1] + values[values.length ~/ 2]) / 2;
  final limit = median * blurryFractionOfMedian;
  final blurry =
      [
        for (final score in scores)
          if (score.sharpness < limit) score,
      ]..sort((a, b) {
        final byScore = a.sharpness.compareTo(b.sharpness);
        if (byScore != 0) return byScore;
        return comparePhotoNames(a.name, b.name);
      });
  return blurry;
}

List<DuplicateGroup> _duplicateGroups(
  List<PhotoScore> scores,
  Map<String, int> hashes,
) {
  final names = [for (final score in scores) score.name];
  final parent = <String, String>{for (final name in names) name: name};
  String find(String name) {
    var current = name;
    while (parent[current] != current) {
      current = parent[current]!;
    }
    var walk = name;
    while (parent[walk] != current) {
      final next = parent[walk]!;
      parent[walk] = current;
      walk = next;
    }
    return current;
  }

  void unite(String a, String b) {
    final left = find(a);
    final right = find(b);
    if (left != right) parent[right] = left;
  }

  for (var i = 0; i < names.length; i++) {
    for (var j = i + 1; j < names.length; j++) {
      final distance = _hamming(hashes[names[i]]!, hashes[names[j]]!);
      if (distance <= duplicateHashDistance) unite(names[i], names[j]);
    }
  }

  final groups = <String, List<String>>{};
  for (final name in names) {
    groups.putIfAbsent(find(name), () => []).add(name);
  }
  final sharpness = {for (final score in scores) score.name: score.sharpness};
  final result = <DuplicateGroup>[];
  for (final members in groups.values) {
    if (members.length < 2) continue;
    members.sort(comparePhotoNames);
    var kept = members.first;
    for (final name in members.skip(1)) {
      final better = sharpness[name]! > sharpness[kept]!;
      if (better) kept = name;
    }
    result.add(DuplicateGroup(names: members, kept: kept));
  }
  result.sort((a, b) => comparePhotoNames(a.names.first, b.names.first));
  return result;
}

class _Split {
  const _Split({
    required this.flagged,
    required this.majority,
    required this.reference,
  });

  final List<PhotoScore> flagged;
  final bool majority;
  final PhotoScore? reference;
}

_Split _split(
  List<PhotoScore> scores,
  bool Function(PhotoScore a, PhotoScore b) same,
) {
  final clusters = <List<PhotoScore>>[];
  for (final score in scores) {
    var placed = false;
    for (final cluster in clusters) {
      if (same(cluster.first, score)) {
        cluster.add(score);
        placed = true;
        break;
      }
    }
    if (!placed) clusters.add([score]);
  }
  if (clusters.length <= 1) {
    return _Split(
      flagged: const [],
      majority: true,
      reference: clusters.isEmpty ? null : clusters.first.first,
    );
  }
  clusters.sort((a, b) => b.length.compareTo(a.length));
  final best = clusters.first.length;
  final tied = clusters[1].length == best;
  if (tied) {
    final flagged = [for (final cluster in clusters) ...cluster]
      ..sort((a, b) => comparePhotoNames(a.name, b.name));
    return _Split(flagged: flagged, majority: false, reference: null);
  }
  final flagged = [for (final cluster in clusters.skip(1)) ...cluster]
    ..sort((a, b) => comparePhotoNames(a.name, b.name));
  return _Split(
    flagged: flagged,
    majority: true,
    reference: clusters.first.first,
  );
}

bool _sameSize(PhotoScore a, PhotoScore b) =>
    a.width == b.width && a.height == b.height;

bool _sameShape(PhotoScore a, PhotoScore b) {
  if (a.width == 0 || a.height == 0 || b.width == 0 || b.height == 0) {
    return false;
  }
  final left = a.width / a.height;
  final right = b.width / b.height;
  final scale = left > right ? left / right : right / left;
  return scale <= aspectRatioTolerance;
}

img.Image _grayLongEdge(img.Image photo, int edge) {
  final landscape = photo.width >= photo.height;
  final small = img.copyResize(
    photo,
    width: landscape ? edge : null,
    height: landscape ? null : edge,
  );
  return img.grayscale(small);
}

double _laplacianVariance(img.Image gray) {
  final width = gray.width;
  final height = gray.height;
  if (width < 3 || height < 3) return 0;
  final pixel = gray.getPixel(0, 0);
  double luma(int x, int y) => gray.getPixel(x, y, pixel).r.toDouble();
  var count = 0;
  var sum = 0.0;
  var sumSquares = 0.0;
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final lap =
          luma(x, y - 1) +
          luma(x - 1, y) +
          luma(x + 1, y) +
          luma(x, y + 1) -
          4 * luma(x, y);
      sum += lap;
      sumSquares += lap * lap;
      count++;
    }
  }
  final mean = sum / count;
  return sumSquares / count - mean * mean;
}

int _dHash(img.Image photo) {
  final tiny = img.grayscale(img.copyResize(photo, width: 9, height: 8));
  final pixel = tiny.getPixel(0, 0);
  var hash = 0;
  var bit = 0;
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      final left = tiny.getPixel(x, y, pixel).r;
      final right = tiny.getPixel(x + 1, y, pixel).r;
      if (left > right) hash |= 1 << bit;
      bit++;
    }
  }
  return hash;
}

int _hamming(int a, int b) {
  var bits = a ^ b;
  var count = 0;
  while (bits != 0) {
    count += bits & 1;
    bits >>>= 1;
  }
  return count;
}

String _joinNames(List<String> names) {
  if (names.length <= 1) return names.join();
  if (names.length == 2) return '${names[0]} and ${names[1]}';
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

String _freeName(Directory directory, String name) {
  if (!File(path.join(directory.path, name)).existsSync()) return name;
  final stem = path.basenameWithoutExtension(name);
  final extension = path.extension(name);
  var index = 2;
  while (File(path.join(directory.path, '$stem $index$extension'))
      .existsSync()) {
    index++;
  }
  return '$stem $index$extension';
}
