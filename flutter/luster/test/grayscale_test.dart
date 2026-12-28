import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:luster/luster.dart';
import 'package:luster/src/grayscale.dart';

/// [color] as [amount] leaves it: its red, green, blue and alpha, 0 to 255.
Future<List<int>> filtered(ui.Color color, double amount) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..saveLayer(null, ui.Paint()..colorFilter = grayscaleFilter(amount))
    ..drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1), ui.Paint()..color = color)
    ..restore();
  final image = await recorder.endRecording().toImage(1, 1);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  return bytes!.buffer.asUint8List().toList();
}

void main() {
  test('none is taken out at 0, below it, or for no number', () {
    expect(grayscaleFilter(0), isNull);
    expect(grayscaleFilter(-1), isNull);
    expect(grayscaleFilter(double.nan), isNull);
    expect(grayscaleFilter(2), grayscaleFilter(1));
  });

  testWidgets('the colour goes by its luma, and the alpha stays', (tester) async {
    await tester.runAsync(() async {
      // 0.2126 * 200 + 0.7152 * 100 + 0.0722 * 50 = 117.65
      const color = ui.Color.fromARGB(255, 200, 100, 50);
      expect(await filtered(color, 1), [118, 118, 118, 255]);
      final half = await filtered(color, 0.5);
      for (final (i, want) in [158.8, 108.8, 83.8].indexed) {
        expect(half[i], closeTo(want, 1));
      }
      final clear = await filtered(color.withAlpha(128), 1);
      expect(clear[3], 128);
      expect(clear[0], closeTo(118, 1));
      expect(clear[1], clear[0]);
      expect(clear[2], clear[0]);
    });
  });

  test('an appearance is told apart by it', () {
    expect(const LusterAppearance().grayscale, 0);
    expect(const LusterAppearance(), isNot(const LusterAppearance(grayscale: 1)));
  });
}
