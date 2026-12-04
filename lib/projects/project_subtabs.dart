import 'package:flutter/material.dart';

class ProjectSubtabs extends StatelessWidget {
  const ProjectSubtabs({
    super.key,
    this.initialIndex = 0,
    required this.labels,
    required this.children,
  });

  final int initialIndex;
  final List<String> labels;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: labels.length,
      initialIndex: initialIndex,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: const BoxDecoration(color: Color(0xff25241f)),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TabBar.secondary(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                labelColor: const Color(0xffebdbb2),
                unselectedLabelColor: const Color(0xffbdae93),
                indicatorColor: const Color(0xff83a598),
                dividerColor: const Color(0xff49453e),
                indicatorSize: TabBarIndicatorSize.label,
                tabs: [for (final label in labels) Tab(text: label)],
              ),
            ),
          ),
          Expanded(child: TabBarView(children: children)),
        ],
      ),
    );
  }
}
