import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luster/src/gestures.dart';

/// The badge's gestures, as the view sets them up, on a box in a list.
class _Box {
  final scroll = ScrollController(initialScrollOffset: 200);
  double scale = 1;
  int starts = 0, taps = 0;

  Future<Offset> show(WidgetTester tester, {bool one = true, bool two = true}) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(
          controller: scroll,
          children: [
            const SizedBox(height: 350),
            RawGestureDetector(
              gestures: {
                DoubleTapGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                      DoubleTapGestureRecognizer.new,
                      (recognizer) => recognizer.onDoubleTap = () => taps++,
                    ),
                BadgeGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<BadgeGestureRecognizer>(
                      BadgeGestureRecognizer.new,
                      (recognizer) => recognizer
                        ..oneFinger = one
                        ..twoFingers = two
                        ..dragStartBehavior = DragStartBehavior.start
                        ..onStart = ((_) => starts++)
                        ..onUpdate = (details) => scale = details.scale,
                    ),
              },
              child: Container(key: const Key('box'), height: 300, color: const Color(0xff000000)),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    return tester.getCenter(find.byKey(const Key('box')));
  }
}

/// Two fingers down at [a] and [b], each moved by its step ten times.
Future<void> _pinch(WidgetTester tester, Offset a, Offset b, Offset stepA, Offset stepB) async {
  final first = await tester.startGesture(a, pointer: 11);
  final second = await tester.startGesture(b, pointer: 12);
  for (var i = 0; i < 10; i++) {
    if (stepA != Offset.zero) await first.moveBy(stepA);
    if (stepB != Offset.zero) await second.moveBy(stepB);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await first.up();
  await second.up();
  await tester.pumpAndSettle();
}

void main() {
  for (final one in [true, false]) {
    group('one finger ${one ? 'turns' : 'does not turn'} the badge:', () {
      final pinches = {
        'spreading': (const Offset(-5, 0), const Offset(5, 0)),
        'one finger moving down': (Offset.zero, const Offset(0, 14)),
        'both moving down': (const Offset(0, 4), const Offset(0, 14)),
      };
      for (final MapEntry(key: name, value: (stepA, stepB)) in pinches.entries) {
        for (final tapped in [false, true]) {
          testWidgets('a pinch, $name${tapped ? ', after a tap' : ''}', (tester) async {
            final box = _Box();
            final at = await box.show(tester, one: one);
            if (tapped) {
              await tester.tapAt(at);
              await tester.pump(const Duration(milliseconds: 60));
            }
            await _pinch(tester, at - const Offset(50, 0), at + const Offset(40, 0), stepA, stepB);
            expect(box.scale, greaterThan(1.2));
            expect(box.scroll.offset, 200);
          });
        }
      }

      testWidgets('a drag down scrolls the list', (tester) async {
        final box = _Box();
        await tester.dragFrom(await box.show(tester, one: one), const Offset(0, -100));
        await tester.pumpAndSettle();
        expect(box.scroll.offset, greaterThan(250));
        expect(box.starts, 0);
      });

      testWidgets('a drag across', (tester) async {
        final box = _Box();
        final finger = await tester.startGesture(await box.show(tester, one: one));
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(10, 0));
        }
        expect(box.starts, one ? 1 : 0);
        await finger.up();
        await tester.pumpAndSettle(kDoubleTapTimeout);
      });

      testWidgets('a double tap', (tester) async {
        final box = _Box();
        final at = await box.show(tester, one: one);
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(box.taps, 1);
      });

      testWidgets('a trackpad slide scrolls the list', (tester) async {
        final box = _Box();
        final at = await box.show(tester, one: one);
        final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
        await pad.panZoomStart(at);
        for (var i = 1; i <= 10; i++) {
          await pad.panZoomUpdate(at, pan: Offset(0, -10.0 * i));
        }
        await pad.panZoomEnd();
        await tester.pumpAndSettle();
        expect(box.scroll.offset, greaterThan(250));
      });
    });
  }

  testWidgets('two fingers that do nothing leave the list to scroll', (tester) async {
    final box = _Box();
    final at = await box.show(tester, two: false);
    await _pinch(
      tester,
      at - const Offset(50, 0),
      at + const Offset(40, 0),
      const Offset(0, -10),
      const Offset(0, -10),
    );
    expect(box.scroll.offset, greaterThan(250));
  });

  testWidgets('a finger added once the list scrolls leaves it scrolling', (tester) async {
    final box = _Box();
    final at = await box.show(tester, one: false);
    final first = await tester.startGesture(at, pointer: 11);
    for (var i = 0; i < 5; i++) {
      await first.moveBy(const Offset(0, -10));
    }
    final second = await tester.startGesture(at + const Offset(60, 0), pointer: 12);
    for (var i = 0; i < 5; i++) {
      await first.moveBy(const Offset(0, -10));
      await second.moveBy(const Offset(0, -10));
    }
    expect(box.scroll.offset, greaterThan(250));
    await first.up();
    await second.up();
    await tester.pumpAndSettle(kDoubleTapTimeout);
  });
}
