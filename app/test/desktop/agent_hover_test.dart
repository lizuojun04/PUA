import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/ui/common/list_page_row.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';

class _Count extends CustomPainter {
  int times = 0;
  @override
  void paint(Canvas c, Size s) {
    times++;
  }

  @override
  bool shouldRepaint(_Count old) => false;
}

void main() {
  testWidgets('Hover changes the ink without repainting agent row contents', (t) async {
    final previous = debugDesktop;
    debugDesktop = true;
    addTearDown(() async {
      debugDesktop = previous;
      await t.binding.setSurfaceSize(null);
    });
    await t.binding.setSurfaceSize(const Size(1200, 1500));
    final counts = List.generate(11, (_) => _Count());
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(instantPages: true),
        home: Scaffold(
          body: ListPageCard(
            children: [
              for (int i = 0; i < 11; i++)
                ListPageRow(
                  title: 'Agent $i',
                  subtitle: 'subtitle',
                  leading: CustomPaint(size: const Size(24, 24), painter: counts[i]),
                  onTap: () {},
                ),
            ],
          ),
        ),
      ),
    );
    final pointer = await t.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: const Offset(1, 1));
    await t.pumpAndSettle();
    for (final index in [0, 1]) {
      for (final c in counts) {
        c.times = 0;
      }
      await pointer.moveTo(t.getCenter(find.text('Agent $index')));
      await t.pump();
      for (int i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 4));
      }
      expect(counts.map((c) => c.times), everyElement(0));
    }
    await pointer.removePointer();
  });
}
