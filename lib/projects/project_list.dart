import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;

/// The projects beside the detail. Choosing a row reports it. It does not
/// push a route.
class ProjectList extends StatelessWidget {
  const ProjectList({
    super.key,
    required this.folders,
    required this.selected,
    required this.subtitleFor,
    required this.onSelect,
    required this.onNew,
    required this.onOpen,
  });

  final List<String> folders;
  final String? selected;
  final String Function(String folder) subtitleFor;
  final ValueChanged<String> onSelect;
  final VoidCallback onNew;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final cream = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    return Material(
      color: HexColor('#1d2021'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Projects',
              style: TextStyle(color: cream, fontSize: 18),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextButton(
              onPressed: onNew,
              style: TextButton.styleFrom(backgroundColor: HexColor('#458588')),
              child: Text(
                'New project',
                style: TextStyle(color: HexColor('#282828')),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: TextButton(
              onPressed: onOpen,
              child: Text('Open folder', style: TextStyle(color: cream)),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: folders.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Choose photos to start a project, or open an existing folder.',
                      style: TextStyle(color: muted),
                    ),
                  )
                : ListView.builder(
                    itemCount: folders.length,
                    itemBuilder: (context, index) {
                      final folder = folders[index];
                      final isSelected = folder == selected;
                      return ListTile(
                        selected: isSelected,
                        selectedTileColor: HexColor('#3c3836'),
                        title: Text(
                          path.basename(folder),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: cream),
                        ),
                        subtitle: Text(
                          subtitleFor(folder),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                        onTap: () => onSelect(folder),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
