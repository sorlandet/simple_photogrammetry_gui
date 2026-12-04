import 'package:flutter/material.dart';

class PipelineToolbar extends StatelessWidget {
  const PipelineToolbar({
    super.key,
    required this.onSettings,
    required this.onAbout,
    required this.actions,
  });

  final VoidCallback onSettings;
  final VoidCallback onAbout;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xff2d2b27),
        border: Border(bottom: BorderSide(color: Color(0xff49453e))),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          spacing: 12,
          children: [
            _iconButton(Icons.settings_outlined, 'Settings', onSettings),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: actions,
                  ),
                ),
              ),
            ),
            _iconButton(Icons.info_outline, 'About', onAbout),
          ],
        ),
      ),
    );
  }

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton.outlined(
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
      style: PipelineButtonTone.standard.style.copyWith(
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      ),
    );
  }
}

enum PipelineButtonTone {
  standard(Color(0xff38352e), Color(0xff565044), Color(0xffe3d5b4)),
  primary(Color(0xff34453d), Color(0xff668675), Color(0xffecf3e8)),
  danger(Color(0xff512f2a), Color(0xffa86659), Color(0xffffded3));

  const PipelineButtonTone(this.fill, this.border, this.foreground);

  final Color fill;
  final Color border;
  final Color foreground;

  ButtonStyle get style => OutlinedButton.styleFrom(
    foregroundColor: foreground,
    backgroundColor: fill,
    disabledForegroundColor: const Color(0xffa89984),
    disabledBackgroundColor: const Color(0xff312f29),
    side: BorderSide(color: border),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    minimumSize: const Size(36, 36),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    iconSize: 17,
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );
}

class PipelineButton extends StatelessWidget {
  const PipelineButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tone = PipelineButtonTone.standard,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final PipelineButtonTone tone;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: tone.style,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
