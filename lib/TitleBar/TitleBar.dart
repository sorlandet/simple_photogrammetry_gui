import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

class TitleBar extends StatelessWidget {
  const TitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    const windowButtonWidth = 36.0;
    const gutter = 2 * windowButtonWidth + 8;
    return Container(
      height: 40,
      color: const Color(0xff24221f),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DragToMoveArea(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Center(
                child: Text(
                  'Simple Photogrammetry Gui',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xffebdbb2),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 8,
            top: 0,
            bottom: 0,
            child: Row(
              children: [
                SizedBox(
                  width: windowButtonWidth,
                  child: IconButton(
                    tooltip: 'Minimize window',
                    icon: const Icon(Icons.minimize, color: Color(0xffbdae93)),
                    onPressed: windowManager.minimize,
                  ),
                ),
                SizedBox(
                  width: windowButtonWidth,
                  child: IconButton(
                    tooltip: 'Close window',
                    icon: const Icon(Icons.close, color: Color(0xffbdae93)),
                    onPressed: windowManager.close,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
