import 'package:flutter/material.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';

class ProjectStageTabs extends StatelessWidget {
  const ProjectStageTabs({
    super.key,
    required this.controller,
    required this.stages,
    required this.meshing,
    this.turntable = false,
  });

  final TabController controller;
  final List<ProjectStage> stages;
  final String meshing;
  final bool turntable;

  String _subtitle(ProjectStage stage) => switch (stage) {
    ProjectStage.settings => 'Mode & quality',
    ProjectStage.sources => turntable ? 'Video · frames' : 'Inputs',
    ProjectStage.masks => 'BRIA RMBG',
    ProjectStage.cameras =>
      turntable && !stages.contains(ProjectStage.splat)
          ? 'OpenCV · SciPy'
          : 'COLMAP',
    ProjectStage.dense => 'OpenMVS',
    ProjectStage.tsdf => 'PCL · Experiment',
    ProjectStage.mesh => meshing == 'poissonrecon' ? 'PoissonRecon' : 'OpenMVS',
    ProjectStage.texture => 'mvs-texturing',
    ProjectStage.splat => 'Brush',
    ProjectStage.status => 'Job log',
  };

  @override
  Widget build(BuildContext context) {
    const titleSize = 13.0;
    const subtitleSize = 10.0;
    final scaler = MediaQuery.textScalerOf(context);
    final tabHeight =
        20 + 1.2 * (scaler.scale(titleSize) + scaler.scale(subtitleSize));

    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xff2d2b27),
        border: Border(bottom: BorderSide(color: Color(0xff49453e))),
      ),
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        labelPadding: const EdgeInsets.symmetric(horizontal: 3),
        labelColor: const Color(0xfff6ecd4),
        unselectedLabelColor: const Color(0xffbdae93),
        labelStyle: const TextStyle(
          fontSize: titleSize,
          fontWeight: FontWeight.w600,
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        indicatorPadding: const EdgeInsets.symmetric(horizontal: 2),
        indicator: BoxDecoration(
          color: const Color(0xff34453d),
          border: Border.all(color: const Color(0xff668675)),
          borderRadius: BorderRadius.circular(9),
        ),
        dividerHeight: 0,
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused))
            return const Color(0x2678a899);
          if (states.contains(WidgetState.hovered))
            return const Color(0x12fff1cf);
          return null;
        }),
        splashBorderRadius: BorderRadius.circular(9),
        tabs: [
          for (final stage in stages)
            Tab(
              height: tabHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(stageLabel(stage)),
                    const SizedBox(height: 3),
                    Text(
                      _subtitle(stage),
                      style: const TextStyle(
                        fontSize: subtitleSize,
                        fontWeight: FontWeight.w400,
                        letterSpacing: .15,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
