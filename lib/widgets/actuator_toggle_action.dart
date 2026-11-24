import 'package:flutter/material.dart';

class ActuatorToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final double width;
  final double height;
  final Color activeThumbColor;
  final Color inactiveThumbColor;
  final Color trackColor;
  final String onText;
  final String offText;

  const ActuatorToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.width = 110.0,
    this.height = 54.0,
    this.activeThumbColor = const Color(0xFFD68D54),
    this.inactiveThumbColor = const Color(0xFF4A4D52),
    this.trackColor = const Color(0xFF131417),
    this.onText = 'ON',
    this.offText = 'OFF',
  });

  @override
  Widget build(BuildContext context) {
    const double padding = 6.0;
    final double thumbSize = height - (padding * 2);

    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.all(padding),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(height / 2),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Animated sliding thumb
            AnimatedAlign(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              // Note: In your image, "ON" is on the left and "OFF" is on the right.
              alignment: value ? Alignment.centerLeft : Alignment.centerRight,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeInOut,
                width: thumbSize,
                height: thumbSize,
                decoration: BoxDecoration(
                  color: value ? activeThumbColor : inactiveThumbColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            // Fixed ON / OFF labels sitting on top
            Row(
              children: [
                Expanded(
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 220),
                      style: TextStyle(
                        color: value
                            ? const Color(0xFFF3EFEA)
                            : const Color(0xFF8E9196),
                        fontSize: height * 0.28,
                        fontWeight: FontWeight.w400,
                        letterSpacing: 0.5,
                      ),
                      child: Text(onText),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 220),
                      style: TextStyle(
                        color: !value
                            ? const Color(0xFFF3EFEA)
                            : const Color(0xFFD5D7DB),
                        fontSize: height * 0.28,
                        fontWeight: FontWeight.w400,
                        letterSpacing: 0.5,
                      ),
                      child: Text(offText),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}