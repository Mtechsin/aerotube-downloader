import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:youtube_downloader/core/theme/app_motion.dart';
import 'package:youtube_downloader/core/theme/app_theme.dart';
import 'package:youtube_downloader/core/utils/error_helper.dart';
import 'package:youtube_downloader/ui/components/aero_dialog.dart';
import 'package:youtube_downloader/ui/components/aero_tab_stack.dart';
import 'package:youtube_downloader/ui/components/section_header.dart';
import 'package:youtube_downloader/ui/components/url_composer.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    home: Scaffold(body: child),
  );
}

void main() {
  group('AeroTabTransitionStack', () {
    testWidgets('preserves tab state and switches cleanly with animation', (
      tester,
    ) async {
      var tabIndex = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return _wrapApp(
              Column(
                children: [
                  TextButton(
                    onPressed: () => setState(() => tabIndex = 1),
                    child: const Text('Go to tab 1'),
                  ),
                  Expanded(
                    child: AeroTabTransitionStack(
                      index: tabIndex,
                      duration: AppMotion.medium,
                      children: const [
                        _CounterTab(key: ValueKey('tab0'), label: 'Tab 0'),
                        _CounterTab(key: ValueKey('tab1'), label: 'Tab 1'),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );

      await tester.tap(find.text('Increment Tab 0'));
      await tester.pump();
      expect(find.text('Tab 0: 1'), findsOneWidget);

      await tester.tap(find.text('Go to tab 1'));
      await tester.pumpAndSettle();

      expect(find.text('Tab 1: 0'), findsOneWidget);
      expect(find.text('Tab 0: 1'), findsNothing);
      expect(find.text('Increment Tab 0'), findsNothing);
    });

    testWidgets('hides inactive tab after switch so pages cannot overlap', (
      tester,
    ) async {
      var tabIndex = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return _wrapApp(
              Column(
                children: [
                  TextButton(
                    onPressed: () => setState(() => tabIndex = 1),
                    child: const Text('Show settings'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => tabIndex = 0),
                    child: const Text('Show home'),
                  ),
                  Expanded(
                    child: AeroTabTransitionStack(
                      index: tabIndex,
                      duration: AppMotion.medium,
                      children: const [
                        ColoredBox(
                          key: ValueKey('home'),
                          color: Colors.black,
                          child: Text('New download'),
                        ),
                        ColoredBox(
                          key: ValueKey('settings'),
                          color: Colors.transparent,
                          child: Text('Settings'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );

      expect(find.text('New download'), findsOneWidget);
      expect(find.text('Settings'), findsNothing);

      await tester.tap(find.text('Show settings'));
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('New download'), findsNothing);
    });

    testWidgets('restores counter after leaving and returning to a tab', (
      tester,
    ) async {
      var tabIndex = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return _wrapApp(
              Column(
                children: [
                  TextButton(
                    onPressed: () => setState(() => tabIndex = tabIndex == 0 ? 1 : 0),
                    child: const Text('Toggle tab'),
                  ),
                  Expanded(
                    child: AeroTabTransitionStack(
                      index: tabIndex,
                      duration: Duration.zero,
                      children: const [
                        _CounterTab(key: ValueKey('tab0'), label: 'Tab 0'),
                        _CounterTab(key: ValueKey('tab1'), label: 'Tab 1'),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );

      await tester.tap(find.text('Increment Tab 0'));
      await tester.pump();
      await tester.tap(find.text('Toggle tab'));
      await tester.pumpAndSettle();
      expect(find.text('Tab 0: 1'), findsNothing);
      await tester.tap(find.text('Toggle tab'));
      await tester.pumpAndSettle();
      expect(find.text('Tab 0: 1'), findsOneWidget);
    });
  });

  group('SectionHeader', () {
    testWidgets('renders sentence case without uppercasing', (tester) async {
      await tester.pumpWidget(
        _wrapApp(const SectionHeader(title: 'Format & codec')),
      );

      expect(find.text('Format & codec'), findsOneWidget);
      expect(find.text('FORMAT & CODEC'), findsNothing);
    });
  });

  group('showAeroDialog', () {
    testWidgets('opens and closes cleanly with fade/scale transition', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showAeroDialog<void>(
                context: context,
                builder: (dialogContext) => AeroDialog(
                  titleText: 'Confirm action',
                  content: const Text('Dialog body'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('Open dialog'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm action'), findsOneWidget);
      expect(find.text('Dialog body'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm action'), findsNothing);
    });
  });

  group('UrlComposer', () {
    testWidgets('renders valid and error states without throwing', (
      tester,
    ) async {
      final controller = TextEditingController(
        text: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapApp(
          Padding(
            padding: const EdgeInsets.all(16),
            child: UrlComposer(
              controller: controller,
              onFetch: () {},
              errorMessage: 'Network error',
            ),
          ),
        ),
      );

      final parsed = ErrorHelper.parse('Network error');
      expect(
        find.text(parsed.suggestion ?? parsed.friendlyMessage),
        findsOneWidget,
      );
      expect(find.byIcon(Symbols.error_rounded), findsOneWidget);
    });
  });
}

class _CounterTab extends StatefulWidget {
  final String label;
  const _CounterTab({super.key, required this.label});

  @override
  State<_CounterTab> createState() => _CounterTabState();
}

class _CounterTabState extends State<_CounterTab> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('${widget.label}: $_count'),
        TextButton(
          onPressed: () => setState(() => _count++),
          child: Text('Increment ${widget.label}'),
        ),
      ],
    );
  }
}
