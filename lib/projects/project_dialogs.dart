import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';

/// The name and description entered for a new project.
class NewProjectRequest {
  const NewProjectRequest(this.name, this.description);

  final String name;
  final String description;
}

/// Asks for a project name and description. Returns null when dismissed.
Future<NewProjectRequest?> showNewProjectDialog(BuildContext context) {
  return showDialog<NewProjectRequest>(
    context: context,
    builder: (context) => const _NewProjectDialog(),
  );
}

class _NewProjectDialog extends StatefulWidget {
  const _NewProjectDialog();

  @override
  State<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<_NewProjectDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _description = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    InputDecoration field(String label) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: muted),
      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: muted)),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: HexColor('#458588')),
      ),
    );
    return AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('New project', style: TextStyle(color: text)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            style: TextStyle(color: text),
            decoration: field('Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            minLines: 2,
            maxLines: 4,
            style: TextStyle(color: text),
            decoration: field('Description'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: () {
            if (_name.text.trim().isEmpty) return;
            Navigator.pop(
              context,
              NewProjectRequest(_name.text, _description.text),
            );
          },
          child: Text('Create', style: TextStyle(color: text)),
        ),
      ],
    );
  }
}

/// Asks for a new project name. Returns null when the dialog is dismissed.
Future<String?> showRenameProjectDialog(
  BuildContext context,
  String currentName,
) {
  return showDialog<String>(
    context: context,
    builder: (context) => _RenameProjectDialog(currentName: currentName),
  );
}

class _RenameProjectDialog extends StatefulWidget {
  const _RenameProjectDialog({required this.currentName});

  final String currentName;

  @override
  State<_RenameProjectDialog> createState() => _RenameProjectDialogState();
}

class _RenameProjectDialogState extends State<_RenameProjectDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.currentName,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    return AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Rename this project?', style: TextStyle(color: text)),
      content: TextField(
        controller: _name,
        autofocus: true,
        style: TextStyle(color: text),
        decoration: InputDecoration(
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: muted),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: HexColor('#458588')),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _name.text),
          child: Text('Rename', style: TextStyle(color: text)),
        ),
      ],
    );
  }
}

/// Asks before the project folder is deleted. Photos imported into the
/// project are part of it. A photo folder outside the project is kept.
Future<bool> showDeleteProjectDialog(
  BuildContext context,
  String projectPath, {
  bool importedPhotos = false,
}) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  final note = importedPhotos
      ? 'This deletes the project and the photos imported into it.'
      : 'The photo folder is kept.';
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Delete this project?', style: TextStyle(color: text)),
      content: Text('$projectPath\n\n$note', style: TextStyle(color: text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text('Delete', style: TextStyle(color: text)),
        ),
      ],
    ),
  ).then((value) => value ?? false);
}
