import 'dart:ui' show ColorFilter;

/// The filter that takes [amount] of the colour out of a finished picture,
/// 0 to 1, weighing sRGB as shown: the same on every platform. Null when
/// there is none to take out.
ColorFilter? grayscaleFilter(double amount) {
  // Not a number is none, too.
  if (!(amount > 0)) return null;
  final taken = amount > 1 ? 1.0 : amount;
  final kept = 1 - taken;
  final r = 0.2126 * taken, g = 0.7152 * taken, b = 0.0722 * taken;
  return ColorFilter.matrix([
    r + kept, g, b, 0, 0, //
    r, g + kept, b, 0, 0, //
    r, g, b + kept, 0, 0, //
    0, 0, 0, 1, 0,
  ]);
}
