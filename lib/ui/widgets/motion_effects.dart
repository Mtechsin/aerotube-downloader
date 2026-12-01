import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';
import '../../models/download_item.dart';

/// One-shot linear scale (0.92 to 1) for a card
/// whose download just completed. Plays on a false->true [completed]
/// transition and, via [playOnMount], for cards that appear already
/// completed (history lists) when the completion is only seconds old —
/// the moment a finished download is actually seen. The ticker rests at
/// scale 1.0 and only runs for the pop itself.
class CompletionPop extends StatefulWidget {
  final bool completed;
  final bool playOnMount;
  final Widget child;

  const CompletionPop({
    super.key,
    required this.completed,
    this.playOnMount = false,
    required this.child,
  });

  /// Pop for a card in a history list whose download finished only seconds
  /// ago — the moment a finished download is actually seen. Older history
  /// items mount at rest.
  factory CompletionPop.recent(DownloadItem item, {required Widget child}) {
    final date = item.completedDate;
    final justFinished =
        item.status == DownloadStatus.completed &&
        date != null &&
        DateTime.now().difference(date) < const Duration(seconds: 5);
    return CompletionPop(
      completed: item.status == DownloadStatus.completed,
      playOnMount: justFinished,
      child: child,
    );
  }

  @override
  State<CompletionPop> createState() => _CompletionPopState();
}

class _CompletionPopState extends State<CompletionPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, value: 1.0);
    // easeOutBack overshoots past 1 and the card clips into its neighbors.
    _curved = CurvedAnimation(parent: _controller, curve: AppMotion.decelerate);
    _scale = Tween<double>(begin: 0.985, end: 1.0).animate(_curved);
    if (widget.playOnMount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (readAppMotionDuration(context, AppMotion.medium) == Duration.zero) {
          _controller.value = 1.0;
          return;
        }
        _controller.forward(from: 0);
      });
    }
  }

  @override
  void didUpdateWidget(covariant CompletionPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.completed && !oldWidget.completed) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = readAppMotionDuration(context, AppMotion.medium);
    _controller.duration = duration == Duration.zero ? AppMotion.medium : duration;
    if (duration == Duration.zero) {
      _controller.value = 1.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      alignment: Alignment.center,
      child: widget.child,
    );
  }
}
