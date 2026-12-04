import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;

Widget projectPhotoGallery(
  String folder,
  List<String> names, {
  DateTime? version,
}) => Wrap(
  spacing: 12,
  runSpacing: 12,
  children: [
    for (final name in names)
      _SourcePhoto(
        file: File(path.join(folder, name)),
        name: name,
        version: version,
      ),
  ],
);

class _SourcePhoto extends StatelessWidget {
  const _SourcePhoto({required this.file, required this.name, this.version});

  final File file;
  final String name;
  final DateTime? version;

  @override
  Widget build(BuildContext context) {
    final muted = HexColor('#bdae93');
    return GestureDetector(
      onTap: () => _open(context),
      child: SizedBox(
        width: 128,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _photo(
              file,
              width: 128,
              height: 96,
              cacheWidth: 256,
              version: version,
            ),
            const SizedBox(height: 4),
            Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final cream = HexColor('#ebdbb2');
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: HexColor('#282828'),
        child: SizedBox(
          width: 860,
          height: 640,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(name, style: TextStyle(color: cream)),
                const SizedBox(height: 12),
                Expanded(
                  child: _photo(file, fit: BoxFit.contain, version: version),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _photo(
  File file, {
  double? width,
  double? height,
  int? cacheWidth,
  DateTime? version,
  BoxFit fit = BoxFit.cover,
}) {
  return Image(
    image: ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      version == null ? FileImage(file) : _VersionedFileImage(file, version),
    ),
    width: width,
    height: height,
    fit: fit,
    errorBuilder: (context, error, stack) =>
        Container(width: width, height: height, color: HexColor('#1d2021')),
  );
}

class _VersionedFileImage extends FileImage {
  const _VersionedFileImage(super.file, this.version);

  final DateTime version;

  @override
  bool operator ==(Object other) =>
      other is _VersionedFileImage &&
      super == other &&
      version == other.version;

  @override
  int get hashCode => Object.hash(super.hashCode, version);
}
