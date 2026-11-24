import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:smart_home/widgets/actuator_toggle_action.dart';

/// Actuator card. [flag] must be the device-CONFIRMED state; the toggle never
/// moves on its own. While [pending] a progress indicator is shown, and when
/// not [enabled] taps go to [onDisabledTap] instead of [action].
class ComponentCard extends StatelessWidget {
  const ComponentCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.image,
    required this.flag,
    this.offImage,
    this.enabled = true,
    this.pending = false,
    this.onDisabledTap,
    this.activeColor = const Color(0xFFD68D54),
  });

  final String title;
  final String subtitle;
  final ValueChanged<bool> action;
  final String image;

  /// Optional asset shown when [flag] is false.
  final String? offImage;
  final bool flag;
  final bool enabled;
  final bool pending;
  final VoidCallback? onDisabledTap;

  /// Thumb colour when ON (e.g. blue = cooling, orange-red = heating).
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final asset = !flag && offImage != null ? offImage! : image;
    return SizedBox(
      width: MediaQuery.sizeOf(context).width,
      height: 100,
      child: Stack(
        alignment: AlignmentGeometry.centerLeft,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints.expand(),
            child: Image.asset("assets/$asset"),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0),
              child: Container(
                width: MediaQuery.sizeOf(context).width,
                height: 100,
                decoration: BoxDecoration(
                  color: Colors.grey.shade200.withValues(alpha: 0.5),
                ),
                child: ListTile(
                  title: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge!
                        .copyWith(fontWeight: FontWeight.bold, fontSize: 36),
                  ),
                  subtitle: Row(
                    children: [
                      if (pending) ...[
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(subtitle, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                  trailing: Semantics(
                    label: '$title toggle',
                    toggled: flag,
                    enabled: enabled && !pending,
                    child: Opacity(
                      opacity: enabled && !pending ? 1.0 : 0.45,
                      child: ActuatorToggle(
                        value: flag,
                        activeThumbColor: activeColor,
                        onChanged: (next) {
                          if (pending) return;
                          if (!enabled) {
                            onDisabledTap?.call();
                            return;
                          }
                          action(next);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
