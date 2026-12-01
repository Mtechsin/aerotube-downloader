import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_motion.dart';
import '../../providers/platform_settings_provider.dart';

class AppLogo extends StatelessWidget {
  final double size;
  final bool useAnimations;
  final bool showGlow;

  const AppLogo({
    super.key,
    this.size = 120,
    this.useAnimations = true,
    this.showGlow = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enableAnimations = context.select<PlatformSettingsProvider?, bool>(
      (p) => p?.enableAnimations ?? true,
    );
    final animationsActive =
        useAnimations &&
        enableAnimations &&
        !MediaQuery.disableAnimationsOf(context);

    Widget logoBody = Image.asset(
      'assets/images/logo.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
    );

    if (animationsActive) {
      final d = appMotionDuration(context, 260.ms);
      logoBody = logoBody
          .animate()
          .fadeIn(duration: d)
          .scale(
            begin: const Offset(0.96, 0.96),
            end: const Offset(1, 1),
            duration: d,
            curve: AppMotion.decelerate,
          );
    }

    Widget? glowWidget;
    if (showGlow) {
      glowWidget = Container(
        width: size * 1.0,
        height: size * 1.0,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: theme.colorScheme.primary.withValues(alpha: 0.18),
              blurRadius: size * 0.6,
              spreadRadius: size * 0.05,
            ),
            BoxShadow(
              color: theme.colorScheme.primary.withValues(alpha: 0.08),
              blurRadius: size * 1.2,
              spreadRadius: size * 0.15,
            ),
          ],
        ),
      );
      if (animationsActive) {
        glowWidget = glowWidget.animate().fadeIn(duration: 300.ms);
      }
    }

    return Center(
      child: Stack(
        alignment: Alignment.center,
        children: [if (glowWidget != null) glowWidget, logoBody],
      ),
    );
  }
}
