import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/settings/app_settings.dart';
import 'package:simple_photogrammetry_gui/utils/feature_matching.dart';

final _background = HexColor("#282828");
final _text = HexColor("#ebdbb2");
final _muted = HexColor("#a89984");
final _accent = HexColor("#83a598");

const _previewSteps = "5000";
const _standardSteps = "30000";

/// Opens the Settings window. [onRedownload] re-downloads the helper programs;
/// only Windows passes one, because only there does the app install them itself.
Future<void> showSettingsDialog(
  BuildContext context, {
  VoidCallback? onRedownload,
}) {
  return showDialog(
    context: context,
    builder: (_) => SettingsDialog(onRedownload: onRedownload),
  );
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({super.key, this.onRedownload});

  final VoidCallback? onRedownload;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  final _threads = TextEditingController();
  final _overlap = TextEditingController();
  final _steps = TextEditingController();
  final _meshingFlags = TextEditingController();
  final _poissonFlags = TextEditingController();
  final _trimmerFlags = TextEditingController();

  bool _limitThreads = false;
  bool _customSteps = false;

  @override
  void initState() {
    super.initState();
    _readSettings();
  }

  @override
  void dispose() {
    for (final controller in [
      _threads,
      _overlap,
      _steps,
      _meshingFlags,
      _poissonFlags,
      _trimmerFlags,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _readSettings() {
    _limitThreads = global_max_cpu_threads != "-1";
    _threads.text = _limitThreads
        ? global_max_cpu_threads
        : "${Platform.numberOfProcessors ~/ 2}";
    _overlap.text = sequential_matcher_overlap;
    _customSteps =
        splat_training_steps != _previewSteps &&
        splat_training_steps != _standardSteps;
    _steps.text = splat_training_steps;
    _meshingFlags.text = meshingExtraFlags;
    _poissonFlags.text = poissonExtraFlags;
    _trimmerFlags.text = surfaceTrimmerExtraFlags;
  }

  void _change(void Function() update) {
    setState(update);
    saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _background,
      child: SizedBox(
        width: 620,
        height: 520,
        child: DefaultTabController(
          length: 4,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    "Settings",
                    style: TextStyle(color: _text, fontSize: 20),
                  ),
                ),
              ),
              TabBar(
                labelColor: _text,
                unselectedLabelColor: _muted,
                indicatorColor: _accent,
                dividerColor: _muted.withValues(alpha: 0.3),
                tabs: const [
                  Tab(text: "General"),
                  Tab(text: "Photogrammetry"),
                  Tab(text: "Gaussian Splatting"),
                  Tab(text: "Advanced"),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _page(_general()),
                    _page(_photogrammetry()),
                    _page(_splatting()),
                    _page(_advanced()),
                  ],
                ),
              ),
              Divider(height: 1, color: _muted.withValues(alpha: 0.3)),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () async {
                        await resetSettings();
                        setState(_readSettings);
                      },
                      child: Text(
                        "Reset to defaults",
                        style: TextStyle(color: _muted),
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                        "Done",
                        style: TextStyle(color: _accent, fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _general() => [
    _setting(
      "CPU threads",
      _choice(_limitThreads, {false: "All cores", true: "Limit"}, (limit) {
        _change(() {
          _limitThreads = limit;
          global_max_cpu_threads = limit ? _threads.text : "-1";
        });
      }),
      _limitThreads
          ? "Fewer threads use less memory during feature extraction."
          : "COLMAP uses every CPU core. Limit it if the app runs out of memory.",
      extra: _limitThreads
          ? _numberField(
              _threads,
              "Threads",
              (value) => global_max_cpu_threads = value,
            )
          : null,
    ),
  ];

  List<Widget> _photogrammetry() => [
    _setting(
      "Photo matching",
      _choice(feature_matching_type, {
        "exhaustive_matcher": "Any order",
        "sequential_matcher": "Video or sequence",
        learnedMatchingType: "Learned features",
      }, (type) => _change(() => feature_matching_type = type)),
      feature_matching_type == "sequential_matcher"
          ? "Compares each photo only with the next ones. Faster for frames taken from a video, in order."
          : isLearnedMatching(feature_matching_type)
          ? "Slower on the CPU, but more robust. ALIKED and LightGlue replace SIFT."
          : "Compares every photo with every other one. Best for photos taken around an object; slower with many photos.",
      extra: feature_matching_type == "sequential_matcher"
          ? _numberField(
              _overlap,
              "Photos to compare each one with",
              (value) => sequential_matcher_overlap = value,
            )
          : null,
    ),
    _setting(
      "Mesh method",
      _choice(meshing_type, {
        "poissonrecon": "PoissonRecon",
        "openmvs": "OpenMVS",
      }, (type) => _change(() => meshing_type = type)),
      meshing_type == "openmvs"
          ? "Keeps open surfaces. Better for scenes such as rooms or buildings."
          : "Builds a closed, watertight surface. Best for a single object.",
    ),
  ];

  List<Widget> _splatting() => [
    _setting(
      "Training steps",
      _choice(
        _customSteps ? "custom" : splat_training_steps,
        {
          _previewSteps: "Preview · 5,000",
          _standardSteps: "Standard · 30,000",
          "custom": "Custom",
        },
        (choice) => _change(() {
          _customSteps = choice == "custom";
          if (!_customSteps) {
            splat_training_steps = choice;
            _steps.text = choice;
          }
        }),
      ),
      "More steps give a sharper splat but train longer. Progress and time left are shown while training.",
      extra: _customSteps
          ? _numberField(
              _steps,
              "Steps",
              (value) => splat_training_steps = value,
            )
          : null,
    ),
  ];

  List<Widget> _advanced() => [
    Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(
        "Passed unchanged to each tool. Only change these if you know the tool's options.",
        style: TextStyle(color: _muted, fontSize: 13),
      ),
    ),
    _flagsField(
      _meshingFlags,
      "OpenMVS ReconstructMesh (used when Mesh method is OpenMVS)",
      (value) => meshingExtraFlags = value,
    ),
    _flagsField(
      _poissonFlags,
      "PoissonRecon",
      (value) => poissonExtraFlags = value,
    ),
    _flagsField(
      _trimmerFlags,
      "SurfaceTrimmer",
      (value) => surfaceTrimmerExtraFlags = value,
    ),
    if (widget.onRedownload != null)
      _setting(
        "Helper programs",
        OutlinedButton(
          onPressed: widget.onRedownload,
          child: Text(
            "Re-download helper programs",
            style: TextStyle(color: _text),
          ),
        ),
        "Downloads COLMAP, OpenMVS and the other tools again.",
      ),
    if (Platform.isMacOS)
      _setting(
        "Helper programs",
        SelectableText(
          "bash macos_compilation_scripts/build_tools.sh",
          style: TextStyle(color: _text, fontFamily: "Menlo"),
        ),
        "Run this in the project folder to build or update COLMAP, OpenMVS, Brush and the other tools.",
      ),
  ];

  Widget _page(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
    children: children,
  );

  Widget _setting(String title, Widget control, String help, {Widget? extra}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(color: _text, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          control,
          const SizedBox(height: 6),
          Text(help, style: TextStyle(color: _muted, fontSize: 13)),
          if (extra != null) ...[const SizedBox(height: 12), extra],
        ],
      ),
    );
  }

  Widget _choice<T>(
    T selected,
    Map<T, String> options,
    void Function(T) onSelected,
  ) {
    return SegmentedButton<T>(
      segments: [
        for (final option in options.entries)
          ButtonSegment(value: option.key, label: Text(option.value)),
      ],
      selected: {selected},
      showSelectedIcon: false,
      onSelectionChanged: (selection) => onSelected(selection.first),
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? _background : _text,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? _accent
              : Colors.transparent,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: _muted)),
      ),
    );
  }

  // Only a whole number above 0 is saved; anything else keeps the previous value.
  Widget _numberField(
    TextEditingController controller,
    String label,
    void Function(String) save,
  ) {
    final valid = (int.tryParse(controller.text) ?? 0) > 0;
    return SizedBox(
      width: 260,
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: TextStyle(color: _text),
        decoration: _decoration(
          label,
          errorText: valid ? null : "Enter a number above 0",
        ),
        onChanged: (value) => _change(() {
          if ((int.tryParse(value) ?? 0) > 0) save(value);
        }),
      ),
    );
  }

  Widget _flagsField(
    TextEditingController controller,
    String label,
    void Function(String) save,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        style: TextStyle(color: _text, fontFamily: "Menlo", fontSize: 13),
        decoration: _decoration(label),
        onChanged: (value) => _change(() => save(value)),
      ),
    );
  }

  InputDecoration _decoration(
    String label, {
    String? errorText,
  }) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: _muted),
    errorText: errorText,
    isDense: true,
    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: _muted)),
    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: _accent)),
    border: const OutlineInputBorder(),
  );
}
