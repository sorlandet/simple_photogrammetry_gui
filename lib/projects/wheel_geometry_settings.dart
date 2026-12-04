import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/wheel_geometry.dart';

class WheelGeometrySettings extends StatefulWidget {
  const WheelGeometrySettings({
    super.key,
    required this.projectPath,
    required this.enabled,
    this.onFit,
    this.onReconstruct,
    this.fitting = false,
    this.showDimensions = true,
  });

  final String projectPath;
  final bool enabled;
  final bool fitting;
  final bool showDimensions;
  final ValueChanged<WheelGeometry>? onFit;
  final void Function(WheelGeometry geometry, bool useFittedPoses)?
  onReconstruct;

  @override
  State<WheelGeometrySettings> createState() => _WheelGeometrySettingsState();
}

class _WheelGeometrySettingsState extends State<WheelGeometrySettings> {
  late WheelGeometry _saved;
  late final TextEditingController _size;
  late final TextEditingController _offset;
  late final TextEditingController _boltPattern;
  late final TextEditingController _source;
  late final TextEditingController _diameter;
  late final TextEditingController _width;
  bool _dirty = false;
  bool _saving = false;
  bool _useFittedPoses = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _saved =
        WheelGeometry.read(widget.projectPath) ??
        WheelGeometry.fromText('', '', '');
    _size = TextEditingController(text: _saved.wheelSize);
    _offset = TextEditingController(text: _saved.offsetLabel);
    _boltPattern = TextEditingController(text: _saved.boltPattern);
    _source = TextEditingController(text: _saved.source);
    _diameter = TextEditingController(text: _saved.outsideDiameter?.toString());
    _width = TextEditingController(text: _saved.overallWidth?.toString());
  }

  @override
  void dispose() {
    for (final controller in [
      _size,
      _offset,
      _boltPattern,
      _source,
      _diameter,
      _width,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
      _useFittedPoses = false;
    });
    try {
      final value = WheelGeometry.fromText(
        _diameter.text,
        _width.text,
        _boltPattern.text,
        size: _size.text,
        offset: _offset.text,
        source: _source.text,
      );
      await value.save(widget.projectPath);
      if (mounted)
        setState(() {
          _saved = value;
          _dirty = false;
        });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FileSystemException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _preview(
    WheelGeometry geometry,
    Map<String, dynamic> report,
  ) async {
    final image = FileImage(
      File(path.join(geometry.fitDirectory(widget.projectPath), 'preview.png')),
    );
    await image.evict();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Fitted rim and mask preview'),
        content: SizedBox(
          width: 900,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image(image: image, fit: BoxFit.contain),
                const SizedBox(height: 8),
                Text(
                  '${report['preview_frame']} · Cyan marks the fitted front lip. Pink marks removed foreground.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = _dirty ? null : _saved;
    final report = saved?.fitReport(widget.projectPath);
    final marking = saved?.marking ?? '';
    const cream = Color(0xffebdbb2);
    const muted = Color(0xffbdae93);
    final editable = widget.enabled && !_saving;
    Widget field(
      TextEditingController controller,
      String label, {
      String? hint,
      double width = 174,
      TextInputType keyboardType = TextInputType.text,
    }) => SizedBox(
      width: width,
      child: TextFormField(
        controller: controller,
        enabled: editable,
        keyboardType: keyboardType,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onChanged: (_) => setState(() => _dirty = true),
      ),
    );
    const measurementKeyboard = TextInputType.numberWithOptions(decimal: true);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.showDimensions ? 'Rim dimensions' : 'Rim mask refinement',
          style: const TextStyle(color: cream, fontSize: 17),
        ),
        if (marking.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(marking, style: const TextStyle(color: muted)),
          ),
        if (widget.showDimensions) ...[
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              field(_size, 'Wheel size (in)', hint: '17×8.0'),
              field(_offset, 'Offset (ET, mm)', hint: 'ET+24'),
              field(_boltPattern, 'Bolt pattern', hint: '4×100'),
              field(_source, 'Source', hint: 'Factory sticker', width: 236),
            ],
          ),
          const SizedBox(height: 14),
        ],
        Text(
          _saved.hasMeasurements
              ? 'Mask fitting uses the measured outer flange dimensions.'
              : 'Without outer measurements, mask fitting uses the visible front lip and rotation axis.',
          style: const TextStyle(color: muted),
        ),
        if (widget.showDimensions)
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              field(
                _diameter,
                'Outside diameter (mm)',
                keyboardType: measurementKeyboard,
              ),
              field(
                _width,
                'Overall width (mm)',
                keyboardType: measurementKeyboard,
              ),
            ],
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.showDimensions)
              OutlinedButton(
                onPressed: editable && _dirty ? _save : null,
                child: const Text('Save rim dimensions'),
              ),
            OutlinedButton(
              onPressed: saved != null && editable && widget.onFit != null
                  ? () => widget.onFit!(saved)
                  : null,
              child: Text(
                widget.fitting
                    ? 'Fitting rim…'
                    : report == null
                    ? 'Fit rim and refine masks'
                    : 'Refit rim and refine masks',
              ),
            ),
            if (saved != null && report != null) ...[
              OutlinedButton(
                onPressed: widget.fitting
                    ? null
                    : () => _preview(saved, report),
                child: const Text('Preview fitted masks'),
              ),
              FilledButton(
                onPressed: editable && widget.onReconstruct != null
                    ? () => widget.onReconstruct!(saved, _useFittedPoses)
                    : null,
                child: const Text('Reconstruct with rim geometry'),
              ),
            ],
          ],
        ),
        if (saved != null && report != null)
          Row(
            children: [
              Checkbox(
                value: _useFittedPoses,
                onChanged: editable
                    ? (value) => setState(() => _useFittedPoses = value == true)
                    : null,
              ),
              const Flexible(
                child: Text(
                  'Use fitted camera poses',
                  style: TextStyle(color: cream),
                ),
              ),
            ],
          ),
        if (saved != null &&
            report == null &&
            !widget.fitting &&
            widget.onFit == null)
          const Text(
            'A turntable camera model and foreground masks are required for the fit.',
            style: TextStyle(color: muted),
          ),
        if (report case {
          'tilt_degrees': final num tilt,
          'removed_foreground_fraction': final num removed,
        })
          Text(
            'Fitted tilt ${tilt.toStringAsFixed(1)}° · foreground removed ${(100 * removed).toStringAsFixed(2)}%',
            style: const TextStyle(color: muted),
          ),
      ],
    );
  }
}
