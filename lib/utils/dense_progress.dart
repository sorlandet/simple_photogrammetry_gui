/// How far dense reconstruction has got, from OpenMVS's own lines.
class DenseProgress {
  const DenseProgress({required this.done, required this.total, this.pass = 1});

  /// Depth maps finished in the current pass.
  final int done;

  /// Images selected for dense reconstruction. 0 until that line arrives.
  final int total;

  /// 1 for the first estimate. OpenMVS then estimates the same images again.
  final int pass;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0, 1);
}

final _imagesSelected = RegExp(
  r'Selecting images for dense reconstruction completed:\s*(\d+)\s+images',
);

final _depthMap = RegExp(r'Depth-map for image\s+(\d+)\s+estimated');

/// Reads one densify run. A repeated image number starts the next pass, so the
/// bar fills again instead of sitting full while later passes run.
class DenseReader {
  int _total = 0;
  int _pass = 1;
  int _done = 0;
  final Set<int> _seen = {};

  DenseProgress? read(String line) {
    final selected = _imagesSelected.firstMatch(line);
    if (selected != null) {
      _total = int.parse(selected.group(1)!);
      return _snapshot();
    }
    final depth = _depthMap.firstMatch(line);
    if (depth == null) return null;
    final image = int.parse(depth.group(1)!);
    if (_seen.contains(image)) {
      _pass += 1;
      _done = 0;
      _seen.clear();
    }
    _seen.add(image);
    _done += 1;
    return _snapshot();
  }

  DenseProgress _snapshot() =>
      DenseProgress(done: _done, total: _total, pass: _pass);
}

/// "Depth maps 12 of 33", and "· pass 2" once OpenMVS starts over.
String describeDenseProgress(DenseProgress progress) {
  final maps = progress.total <= 0
      ? 'Depth maps ${progress.done}'
      : 'Depth maps ${progress.done} of ${progress.total}';
  return progress.pass <= 1 ? maps : '$maps · pass ${progress.pass}';
}
