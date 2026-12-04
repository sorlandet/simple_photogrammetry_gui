import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

const wheelGeometryFileName = 'wheel_geometry.json';

/// Wheel specifications and optional outer-flange measurements for mask fitting.
class WheelGeometry {
  const WheelGeometry._({
    required this.outsideDiameter,
    required this.overallWidth,
    required this.pcd,
    required this.nominalDiameter,
    required this.nominalWidth,
    required this.offset,
    required this.boltCount,
    required this.source,
  });

  final double? outsideDiameter;
  final double? overallWidth;
  final double? pcd;
  final double? nominalDiameter;
  final double? nominalWidth;
  final double? offset;
  final int? boltCount;
  final String source;

  bool get hasMeasurements => outsideDiameter != null && overallWidth != null;

  String? get wheelSize => nominalDiameter == null || nominalWidth == null
      ? null
      : '${_compact(nominalDiameter!)}×$nominalWidth';

  String? get offsetLabel =>
      offset == null ? null : 'ET${offset! > 0 ? '+' : ''}${_compact(offset!)}';

  String? get boltPattern => pcd == null
      ? null
      : '${boltCount == null ? '' : '$boltCount×'}${_compact(pcd!)}';

  String get marking => [
    if (wheelSize case final size?) size,
    if (offsetLabel case final label?) '$label mm',
    if (boltPattern case final pattern?)
      boltCount == null ? 'PCD $pattern mm' : pattern,
  ].join(' · ');

  static String _compact(double value) =>
      value.toString().replaceFirst(RegExp(r'\.0$'), '');

  factory WheelGeometry.fromText(
    String diameter,
    String width,
    String pattern, {
    String size = '',
    String offset = '',
    String source = '',
  }) {
    double? number(String raw) =>
        double.tryParse(raw.trim().replaceAll(',', '.'));
    double positive(String raw, String name, String unit) {
      final value = number(raw);
      if (value == null || !value.isFinite || value <= 0) {
        throw FormatException('Enter a positive $name in $unit.');
      }
      return value;
    }

    final separator = RegExp(r'[×xXхХ]');
    final units = RegExp(r'\s*(mm|мм)$', caseSensitive: false);
    final sizeParts = size.trim().split(separator);
    if (size.trim().isNotEmpty && sizeParts.length != 2) {
      throw const FormatException('Enter the wheel size as 17×8.0.');
    }
    final offsetText = offset
        .trim()
        .replaceFirst(RegExp(r'^ET\s*', caseSensitive: false), '')
        .replaceFirst(units, '')
        .replaceAll('−', '-');
    final offsetMm = number(offsetText);
    if (offset.trim().isNotEmpty && (offsetMm == null || !offsetMm.isFinite)) {
      throw const FormatException(
        'Enter an offset in millimeters, such as ET+24.',
      );
    }

    final patternParts = pattern
        .trim()
        .replaceFirst(units, '')
        .split(separator);
    final count = patternParts.length == 2
        ? int.tryParse(patternParts.first.trim())
        : null;
    if (patternParts.length > 1 &&
        (patternParts.length != 2 || count == null || count <= 0)) {
      throw const FormatException('Enter the bolt pattern as 4×100.');
    }
    final boltCircle = pattern.trim().isEmpty
        ? null
        : positive(patternParts.last, 'PCD', 'millimeters');

    final hasMeasurement =
        diameter.trim().isNotEmpty || width.trim().isNotEmpty;
    final outside = hasMeasurement
        ? positive(diameter, 'outside diameter', 'millimeters')
        : null;
    final overall = hasMeasurement
        ? positive(width, 'overall width', 'millimeters')
        : null;
    if (boltCircle != null && outside != null && boltCircle >= outside) {
      throw const FormatException(
        'PCD must be smaller than the outside diameter.',
      );
    }
    return WheelGeometry._(
      outsideDiameter: outside,
      overallWidth: overall,
      pcd: boltCircle,
      nominalDiameter: sizeParts.length == 2
          ? positive(sizeParts.first, 'nominal diameter', 'inches')
          : null,
      nominalWidth: sizeParts.length == 2
          ? positive(sizeParts.last, 'nominal width', 'inches')
          : null,
      offset: offsetMm == 0 ? 0.0 : offsetMm,
      boltCount: count,
      source: source.trim(),
    );
  }

  static WheelGeometry? read(String project) {
    try {
      final map = jsonDecode(
        File(path.join(project, wheelGeometryFileName)).readAsStringSync(),
      );
      if (map is! Map<String, dynamic>) return null;
      final nominalDiameter = map['nominal_diameter_in'];
      final nominalWidth = map['nominal_width_in'];
      final count = map['bolt_count'];
      return WheelGeometry.fromText(
        map['outside_diameter_mm']?.toString() ?? '',
        map['overall_width_mm']?.toString() ?? '',
        count == null
            ? map['pcd_mm']?.toString() ?? ''
            : '$count×${map['pcd_mm']}',
        size: nominalDiameter == null && nominalWidth == null
            ? ''
            : '$nominalDiameter×$nominalWidth',
        offset: map['offset_mm']?.toString() ?? '',
        source: map['source']?.toString() ?? '',
      );
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> save(String project) async {
    final destination = path.join(project, wheelGeometryFileName);
    final partial = File('$destination.partial');
    await partial.writeAsString(
      jsonEncode({
        'outside_diameter_mm': outsideDiameter,
        'overall_width_mm': overallWidth,
        'pcd_mm': pcd,
        'nominal_diameter_in': nominalDiameter,
        'nominal_width_in': nominalWidth,
        'offset_mm': offset,
        'bolt_count': boltCount,
        'source': source,
      }),
      flush: true,
    );
    await partial.rename(destination);
  }

  String fitDirectory(String project) {
    final size = hasMeasurements ? '${outsideDiameter}x$overallWidth' : 'axial';
    return path.join(project, 'temp', 'wheel_fits', '$size-${pcd ?? 'no-pcd'}');
  }

  Map<String, dynamic>? fitReport(String project) {
    final fit = fitDirectory(project);
    if (!File(path.join(fit, 'preview.png')).existsSync()) return null;
    try {
      final decoded = jsonDecode(
        File(path.join(fit, 'report.json')).readAsStringSync(),
      );
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }
}
