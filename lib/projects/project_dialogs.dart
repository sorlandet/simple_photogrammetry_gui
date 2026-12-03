import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';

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

/// Asks before the project folder is deleted. The photo folder is kept.
Future<bool> showDeleteProjectDialog(BuildContext context, String projectPath) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Delete this project?', style: TextStyle(color: text)),
      content: Text(
        '$projectPath\n\nThe photo folder is kept.',
        style: TextStyle(color: text),
      ),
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
