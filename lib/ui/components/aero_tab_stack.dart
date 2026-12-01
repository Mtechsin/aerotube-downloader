import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';

/// Keeps every tab subtree mounted for state, but only paints the active page
/// (and, while switching, the page that is leaving).
///
/// Inactive pages are [Offstage] so they cannot show through a transparent
/// screen such as Settings. Each painted page sits on an opaque
/// [ColoredBox] matching the scaffold background.
class AeroTabTransitionStack extends StatefulWidget {
  final int index;
  final Duration duration;
  final List<Widget> children;

  const AeroTabTransitionStack({
    super.key,
    required this.index,
    required this.duration,
    required this.children,
  });

  @override
  State<AeroTabTransitionStack> createState() => _AeroTabTransitionStackState();
}

class _AeroTabTransitionStackState extends State<AeroTabTransitionStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _inCurve;
  int? _outgoingIndex;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    _inCurve = CurvedAnimation(
      parent: _controller,
      curve: AppMotion.decelerate,
      reverseCurve: AppMotion.accelerate,
    );
  }

  @override
  void didUpdateWidget(covariant AeroTabTransitionStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (oldWidget.index == widget.index) return;

    if (widget.duration == Duration.zero) {
      _outgoingIndex = null;
      _controller.value = 1.0;
      return;
    }

    _outgoingIndex = oldWidget.index;
    final gen = ++_generation;
    _controller.forward(from: 0.0).whenComplete(() {
      if (!mounted || gen != _generation) return;
      setState(() => _outgoingIndex = null);
    });
  }

  @override
  void dispose() {
    _inCurve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final animate = widget.duration > Duration.zero;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _layer(
            index: i,
            background: bg,
            animate: animate,
          ),
      ],
    );
  }

  Widget _layer({
    required int index,
    required Color background,
    required bool animate,
  }) {
    final active = index == widget.index;
    final outgoing = index == _outgoingIndex;
    final onstage = active || outgoing;

    final Animation<double> opacity;
    if (!animate) {
      opacity = active
          ? kAlwaysCompleteAnimation
          : kAlwaysDismissedAnimation;
    } else if (active) {
      opacity = _inCurve;
    } else if (outgoing) {
      opacity = ReverseAnimation(_inCurve);
    } else {
      opacity = kAlwaysDismissedAnimation;
    }

    return Offstage(
      offstage: !onstage,
      child: TickerMode(
        enabled: active,
        child: IgnorePointer(
          ignoring: !active,
          child: ExcludeSemantics(
            excluding: !active,
            child: FadeTransition(
              opacity: opacity,
              child: ColoredBox(
                color: background,
                child: widget.children[index],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
