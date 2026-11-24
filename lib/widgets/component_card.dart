import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:smart_home/widgets/actuator_toggle_action.dart';

class ComponentCard extends StatefulWidget {
  const new({
    super.key,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.image,
    required this.flag,
  });
  final String title;
  final String subtitle;
  final Function(bool flag) action;
  final String image;
  final bool flag;

  @override
  State<ComponentCard> createState() => _ComponentCardState();
}

class _ComponentCardState extends State<ComponentCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: MediaQuery.sizeOf(context).width,
      height: 100,
      child: Stack(
        alignment: AlignmentGeometry.centerLeft,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints.expand(),
            child: Image.asset("assets/${widget.image}"),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0),
              child: Container(
                width: MediaQuery.sizeOf(context).width,
                height: 100,
                decoration: BoxDecoration(
                  color: Colors.grey.shade200.withOpacity(0.5),
                ),
                child: ListTile(
                  title: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleLarge!
                        .copyWith(fontWeight: FontWeight.bold, fontSize: 36),
                  ),
                  subtitle: Text(widget.subtitle),
                  trailing: ActuatorToggle(
                    value: false,
                    onChanged: widget.action,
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
