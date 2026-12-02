import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:url_launcher/url_launcher.dart';

final _background = HexColor("#282828");
final _text = HexColor("#ebdbb2");
final _muted = HexColor("#a89984");
final _accent = HexColor("#83a598");

/// Opens the About window. [toolVersions] maps tool names to the versions the
/// installed programs report; [hardware] is the GPU line from describeHardware.
Future<void> showAppAboutDialog(
  BuildContext context, {
  required Future<Map<String, String>> toolVersions,
  required Future<String> hardware,
}) {
  return showDialog(
    context: context,
    builder: (_) => AppAboutDialog(toolVersions: toolVersions, hardware: hardware),
  );
}

class _Step {
  const _Step(this.number, this.title, this.tool, this.description);

  final String number;
  final String title;
  final String tool;
  final String description;
}

// Numbered like the status line the app shows while it runs.
const _photogrammetrySteps = [
  _Step("0", "Prepare photos", "fast_downscaler",
      "Copies the photos and shrinks them for the chosen quality: Low 2,000 px, Medium 3,000 px, High keeps the originals."),
  _Step("1", "Feature extraction", "COLMAP",
      "Finds thousands of distinctive points (SIFT features) in every photo."),
  _Step("2", "Feature matching", "COLMAP",
      "Finds the same points in pairs of photos and keeps the pairs whose geometry agrees."),
  _Step("3", "Camera alignment", "COLMAP global mapper",
      "Works out where each photo was taken from and builds a sparse point cloud."),
  _Step("4–6", "Undistort and convert", "COLMAP, OpenMVS InterfaceCOLMAP",
      "Removes lens distortion and hands the aligned scene to OpenMVS."),
  _Step("7", "Dense point cloud", "OpenMVS DensifyPointCloud",
      "Estimates depth for every pixel on the GPU and fuses the depth maps into a dense point cloud."),
  _Step("9", "Mesh", "PoissonRecon, SurfaceTrimmer, PyMeshLab",
      "Builds a surface from the points, trims weakly supported parts and reduces the triangle count."),
  _Step("10", "Texturing", "texrecon (mvs-texturing)",
      "Projects the photos onto the mesh. Result: textured.obj with its textures."),
];

const _splatSteps = [
  _Step("0–3", "Prepare and align photos", "fast_downscaler, COLMAP",
      "The same first steps as photogrammetry: resize, find and match features, align the cameras."),
  _Step("4", "Training", "Brush",
      "Fits hundreds of thousands of small coloured Gaussians on the GPU until they reproduce the photos. Result: export_<steps>.ply."),
];

class _Technology {
  const _Technology(this.name, this.role, this.license, this.url);

  final String name;
  final String role;
  final String license;
  final String url;
}

const _technologies = [
  _Technology("COLMAP", "Features, matching and camera alignment (structure from motion)", "BSD-3-Clause",
      "https://colmap.github.io/"),
  _Technology("OpenMVS", "Dense point cloud and, optionally, the mesh", "AGPL-3.0",
      "https://github.com/cdcseacave/openMVS"),
  _Technology("PoissonRecon", "Watertight mesh from the point cloud, and SurfaceTrimmer", "MIT",
      "https://github.com/mkazhdan/PoissonRecon"),
  _Technology("PyMeshLab", "Reduces the mesh to a manageable size", "GPL-3.0",
      "https://github.com/cnr-isti-vclab/PyMeshLab"),
  _Technology("mvs-texturing", "texrecon: textures from the photos", "BSD-3-Clause",
      "https://github.com/nmoehrle/mvs-texturing"),
  _Technology("Brush", "Gaussian splat training", "Apache-2.0", "https://github.com/ArthurBrussee/brush"),
  _Technology("Flutter", "This app's user interface", "BSD-3-Clause", "https://flutter.dev/"),
];

const _shootingTips = [
  "Take 40–80 photos while walking around one object. Each photo should overlap the previous one by about 70%.",
  "Keep the object still and move the camera. On a turntable, use a plain background without texture.",
  "Shoot from two or three heights: low, eye level and from above.",
  "Use soft, even light. Avoid flash and hard shadows.",
  "Shiny, transparent and plain single-colour surfaces are hard to reconstruct. A matte scanning spray helps.",
  "Keep the photos sharp and the zoom fixed. Do not crop, filter or edit them.",
  "Use photos of one object only: no screenshots, labels or other objects.",
  "From a video, extract evenly spaced frames and choose \"Video or sequence\" matching in Settings.",
];

class AppAboutDialog extends StatelessWidget {
  const AppAboutDialog({super.key, required this.toolVersions, required this.hardware});

  final Future<Map<String, String>> toolVersions;
  final Future<String> hardware;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _background,
      child: SizedBox(
        width: 680,
        height: 560,
        child: DefaultTabController(
          length: 4,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text("About", style: TextStyle(color: _text, fontSize: 20)),
                ),
              ),
              TabBar(
                labelColor: _text,
                unselectedLabelColor: _muted,
                indicatorColor: _accent,
                dividerColor: _muted.withValues(alpha: 0.3),
                tabs: const [
                  Tab(text: "Overview"),
                  Tab(text: "Pipeline"),
                  Tab(text: "Technologies"),
                  Tab(text: "Shooting tips"),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [_overview(), _pipeline(), _technologyList(), _tips()],
                ),
              ),
              Divider(height: 1, color: _muted.withValues(alpha: 0.3)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text("Close", style: TextStyle(color: _accent, fontSize: 16)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overview() {
    return _page([
      Text("Simple Photogrammetry GUI", style: TextStyle(color: _text, fontSize: 22, fontWeight: FontWeight.bold)),
      Text("Version $currentVersionTag", style: TextStyle(color: _muted)),
      const SizedBox(height: 16),
      Text(
        "Turns photos of one object into a textured 3D mesh (photogrammetry) or a Gaussian splat. "
        "Everything runs on this computer with open-source tools.",
        style: TextStyle(color: _text, height: 1.4),
      ),
      const SizedBox(height: 16),
      FutureBuilder<String>(
        future: hardware,
        builder: (context, snapshot) => Text(
          snapshot.data ?? "Checking the hardware…",
          style: TextStyle(color: _muted, fontSize: 13),
        ),
      ),
      const SizedBox(height: 24),
      _link("Project", "https://github.com/edin45/simple_photogrammetry_gui"),
      _link("macOS port", "https://github.com/sorlandet/simple_photogrammetry_gui"),
      const SizedBox(height: 8),
      Text("License: GNU General Public License v3.0", style: TextStyle(color: _muted, fontSize: 13)),
    ]);
  }

  Widget _pipeline() {
    return _page([
      _heading("Photogrammetry: photos → textured mesh"),
      for (final step in _photogrammetrySteps) _stepRow(step),
      const SizedBox(height: 16),
      _heading("Gaussian Splatting: photos → splat"),
      for (final step in _splatSteps) _stepRow(step),
    ]);
  }

  Widget _technologyList() {
    return FutureBuilder<Map<String, String>>(
      future: toolVersions,
      builder: (context, snapshot) {
        final versions = snapshot.data;
        return _page([
          for (final technology in _technologies)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(technology.name, style: TextStyle(color: _text, fontWeight: FontWeight.bold)),
                      if (versions?[technology.name] case final version?)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(version, style: TextStyle(color: _accent, fontSize: 13)),
                        ),
                      const Spacer(),
                      Text(technology.license, style: TextStyle(color: _muted, fontSize: 13)),
                    ],
                  ),
                  Text(technology.role, style: TextStyle(color: _text, fontSize: 13)),
                  _link(null, technology.url),
                ],
              ),
            ),
          Text(
            snapshot.connectionState == ConnectionState.done
                ? "Versions are read from the installed programs; tools that do not report one show none."
                : "Reading versions from the installed programs…",
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ]);
      },
    );
  }

  Widget _tips() {
    return _page([
      _heading("Getting photos that reconstruct well"),
      for (final tip in _shootingTips)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("•  ", style: TextStyle(color: _accent)),
              Expanded(child: Text(tip, style: TextStyle(color: _text, height: 1.35))),
            ],
          ),
        ),
    ]);
  }

  Widget _page(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
    children: children,
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(text, style: TextStyle(color: _text, fontSize: 16, fontWeight: FontWeight.bold)),
  );

  Widget _stepRow(_Step step) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 44, child: Text(step.number, style: TextStyle(color: _accent, fontWeight: FontWeight.bold))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("${step.title} · ${step.tool}", style: TextStyle(color: _text, fontWeight: FontWeight.w600)),
                Text(step.description, style: TextStyle(color: _muted, fontSize: 13, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _link(String? label, String url) {
    return InkWell(
      onTap: () => launchUrl(Uri.parse(url)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          label == null ? url : "$label: $url",
          style: TextStyle(color: _accent, fontSize: 13, decoration: TextDecoration.underline),
        ),
      ),
    );
  }
}
