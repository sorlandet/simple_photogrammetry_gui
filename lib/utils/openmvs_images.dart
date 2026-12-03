import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The image table of an OpenMVS interface archive. PLY view_indices refer to
/// these zero-based entries, independently of an image's global ID.
typedef OpenMvsImage = ({String name, int? id});

List<OpenMvsImage> readOpenMvsImages(String archive) {
  try {
    final file = File(archive).openSync();
    try {
      return _InterfaceArchive(file).imageNames();
    } finally {
      file.closeSync();
    }
  } on FileSystemException {
    return [];
  } on FormatException {
    return [];
  }
}

class _InterfaceArchive {
  _InterfaceArchive(this.file) : length = file.lengthSync();

  final RandomAccessFile file;
  final int length;

  List<OpenMvsImage> imageNames() {
    if (ascii.decode(_read(4), allowInvalid: true) != 'MVSI') return [];
    final version = ByteData.sublistView(_read(4)).getUint32(0, Endian.little);
    if (version < 1 || version > 8) return [];
    _skip(4); // Reserved field.
    final platforms = _count();
    for (var platform = 0; platform < platforms; platform++) {
      _skip(_count()); // Platform name.
      final cameras = _count();
      for (var camera = 0; camera < cameras; camera++) {
        _skip(_count()); // Camera name.
        if (version >= 4) _skip(_count()); // Band name.
        _skip(2 * 4 + 21 * 8); // Resolution and K, R, C.
        if (version >= 8 && _read(1).single == 1) {
          _skip(_count() * 8); // Brown camera distortion parameters.
        }
      }
      _skip(_count() * 12 * 8); // Pose R and C.
    }
    final images = _count();
    final names = <OpenMvsImage>[];
    for (var image = 0; image < images; image++) {
      final name = utf8.decode(_read(_count()), allowMalformed: true);
      if (version >= 5) _skip(_count()); // Mask name.
      _skip(3 * 4); // Platform, camera and pose IDs.
      final id = version >= 3
          ? ByteData.sublistView(_read(4)).getUint32(0, Endian.little)
          : null;
      names.add((name: name.split(RegExp(r'[/\\]')).last, id: id));
      if (version >= 7) {
        _skip(3 * 4); // Depth range.
        _skip(_count() * 6 * 4); // Neighbor view scores.
      }
    }
    return names;
  }

  int _count() {
    final count = ByteData.sublistView(_read(8)).getUint64(0, Endian.little);
    if (count < 0 || count > length - file.positionSync()) {
      throw const FormatException('Invalid OpenMVS array size');
    }
    return count;
  }

  void _skip(int size) {
    final end = file.positionSync() + size;
    if (end > length) throw const FormatException('Truncated OpenMVS archive');
    file.setPositionSync(end);
  }

  Uint8List _read(int size) {
    final bytes = file.readSync(size);
    if (bytes.length != size) {
      throw const FormatException('Truncated OpenMVS archive');
    }
    return bytes;
  }
}
