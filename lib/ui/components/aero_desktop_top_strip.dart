import 'package:material_symbols_icons/symbols.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/tokens/colors.dart';
import '../../core/theme/tokens/typography.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/platform_settings_provider.dart';

/// Redesigned Desktop Top Strip matching redesign spec 6.3:
/// - 48 px transparent window drag area.
/// - Left: Breadcrumb / Page Title (e.g. "AeroTube / Home").
/// - Right: Global StatusPill cluster (yt-dlp, ffmpeg, account/cookies) replacing floating stack.
class AeroDesktopTopStrip extends StatelessWidget {
  final int currentIndex;

  const AeroDesktopTopStrip({super.key, required this.currentIndex});

  String _getPageTitle() {
    switch (currentIndex) {
      case 0:
        return 'Home';
      case 1:
        return 'Search';
      case 2:
        return 'Library';
      case 3:
        return 'Settings';
      default:
        return 'Home';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.aero;
    final nav = context.read<NavigationProvider>();
    final titleFadeDuration = appMotionDuration(context, AppMotion.fast);

    final isNarrow = MediaQuery.sizeOf(context).width < 600;

    return Container(
      height: 56,
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 16 : 24),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border(bottom: BorderSide(color: colors.outline, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Breadcrumb / Page Title on left
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'AeroTube',
                  style: AeroText.caption.copyWith(
                    color: colors.onSurfaceFaint,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '/',
                    style: AeroText.caption.copyWith(
                      color: colors.onSurfaceFaint,
                      fontSize: 12,
                    ),
                  ),
                ),
                Flexible(
                  child: AnimatedSwitcher(
                    duration: titleFadeDuration,
                    switchInCurve: AppMotion.decelerate,
                    switchOutCurve: AppMotion.accelerate,
                    layoutBuilder: (current, _) => Align(
                      alignment: Alignment.centerLeft,
                      child: current ?? const SizedBox.shrink(),
                    ),
                    child: Text(
                      _getPageTitle(),
                      key: ValueKey(currentIndex),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AeroText.caption.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 12),
          _buildReadiness(context, nav),
        ],
      ),
    );
  }

  Widget _buildReadiness(
    BuildContext context,
    NavigationProvider navigation,
  ) {
    final colors = context.aero;
    final state = context.select<
        PlatformSettingsProvider,
        ({
          bool checking,
          bool ytdlpOk,
          bool ffmpegOk,
          String? ytdlpVersion,
          String? ffmpegVersion,
        })>((p) {
      final checking = !p.isInitialized || !p.hasCheckedTools;
      return (
        checking: checking,
        ytdlpOk: p.isYtdlpAvailable,
        ffmpegOk: p.isFfmpegAvailable,
        ytdlpVersion: p.ytdlpVersion,
        ffmpegVersion: p.ffmpegVersion,
      );
    });
    final missingDownloader = !state.checking && !state.ytdlpOk;
    final missingConverter = !state.checking && !state.ffmpegOk;
    final label = state.checking
        ? 'Checking tools'
        : missingDownloader
        ? 'Set up downloader'
        : missingConverter
        ? 'Set up converter'
        : 'Ready';
    final tone = state.checking
        ? colors.onSurfaceMuted
        : missingDownloader
        ? colors.danger
        : missingConverter
        ? colors.warning
        : colors.success;
    return Tooltip(
      message: state.checking
          ? 'Checking download tools'
          : 'Downloader: ${state.ytdlpVersion ?? "unavailable"}\nConverter: ${state.ffmpegVersion ?? "unavailable"}',
      child: Material(
        color: colors.surface2,
        shape: StadiumBorder(side: BorderSide(color: colors.outline)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: navigation.switchToSettings,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  state.checking
                      ? Symbols.more_horiz_rounded
                      : Symbols.circle_rounded,
                  size: state.checking ? 14 : 7,
                  color: tone,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: AeroText.caption.copyWith(
                    color: tone,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
