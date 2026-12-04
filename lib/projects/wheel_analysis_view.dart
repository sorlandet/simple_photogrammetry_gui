import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/scene_view.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_analysis.dart';
import 'package:url_launcher/url_launcher.dart';

class WheelAnalysisView extends StatelessWidget {
  const WheelAnalysisView({
    super.key,
    required this.project,
    this.onAnalyze,
    this.running,
  });

  final String project;
  final ValueChanged<WheelAnalysis>? onAnalyze;
  final WheelAnalysis? running;

  static const _cream = Color(0xffebdbb2);
  static const _muted = Color(0xffbdae93);

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      _section(context, WheelAnalysis.rim),
      const Divider(height: 32),
      _section(context, WheelAnalysis.spokes),
    ],
  );

  Widget _section(BuildContext context, WheelAnalysis mode) {
    final directory = mode.directory(project);
    final report = directory == null ? null : mode.report(directory);
    final rim = mode == WheelAnalysis.rim;
    final title = rim ? 'Rim profile' : 'Five-spoke symmetry';
    final preview = directory == null
        ? null
        : File(path.join(directory, mode.preview));
    final surface = directory == null
        ? null
        : File(path.join(directory, 'rim.ply'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: _cream, fontSize: 17)),
        const SizedBox(height: 4),
        Text(
          rim
              ? 'Fit the front flange with geomdl and check it on reserved azimuths.'
              : 'For wheels with five identical spokes. Check each spoke against the other four.',
          style: const TextStyle(color: _muted),
        ),
        const SizedBox(height: 8),
        if (report == null)
          OutlinedButton.icon(
            onPressed: directory == null || onAnalyze == null || running != null
                ? null
                : () => onAnalyze!(mode),
            icon: Icon(rim ? Icons.circle_outlined : Icons.rotate_right),
            label: Text(
              running == mode
                  ? 'Analyzing…'
                  : rim
                  ? 'Analyze rim profile'
                  : 'Check five-spoke symmetry',
            ),
          )
        else ...[
          ..._metrics(rim, report),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (preview?.existsSync() ?? false)
                OutlinedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      child: SizedBox(
                        width: 900,
                        height: 700,
                        child: InteractiveViewer(child: Image.file(preview!)),
                      ),
                    ),
                  ),
                  child: Text(
                    rim ? 'View deviation map' : 'View spoke comparison',
                  ),
                ),
              if (rim && (surface?.existsSync() ?? false))
                OutlinedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      child: SizedBox(
                        width: 900,
                        height: 650,
                        child: SceneView.rimProfile(
                          outputPath: project,
                          mesh: surface!,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Preview rim surface'),
                ),
              OutlinedButton(
                onPressed: () async {
                  if (await launchUrl(
                    Uri.directory(directory!),
                    mode: LaunchMode.externalApplication,
                  ))
                    return;
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not open the analysis folder.'),
                      ),
                    );
                  }
                },
                child: const Text('Open analysis files'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _metrics(bool rim, Map<String, dynamic> report) {
    String value(Object? score) =>
        score is num ? score.toStringAsFixed(4) : '—';
    final rows = <String>[];
    if (rim) {
      rows.add('Axial error P90 in scene units · geomdl / linear baseline');
      if (report['holdouts'] case final List holdouts) {
        for (final row in holdouts) {
          if (row case {
            'azimuth_degrees': [final start, final end],
            'geomdl': {'abs_axial_p90': final profile},
            'linear': {'abs_axial_p90': final linear},
          }) {
            rows.add('$start–$end° · ${value(profile)} / ${value(linear)}');
          }
        }
      }
    } else {
      rows.add(
        'Simulated gaps · predicted / tested cells · axial P90 (scene units)',
      );
      if (report['folds'] case final List folds) {
        for (final row in folds) {
          if (row case {
            'center_azimuth_degrees': final num angle,
            'patch_restored_cells': final predicted,
            'patch_observed_cells_with_depth': final tested,
            'patch_axial_abs_p90': final p90,
          }) {
            rows.add(
              '${angle.toStringAsFixed(1)}° · $predicted / $tested · ${value(p90)}',
            );
          }
        }
      }
      if (report case {
        'new_points': final proposed,
        'points_after_rgb_veto': final remaining,
      }) {
        rows.add(
          'Candidate points for review · $remaining of $proposed after RGB checks',
        );
      }
      if (report['rgb_check_error'] is String) {
        rows.add('RGB check unavailable for this Dense workspace.');
      }
    }
    return [
      for (final row in rows) Text(row, style: const TextStyle(color: _muted)),
    ];
  }
}
