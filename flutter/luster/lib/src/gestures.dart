import 'package:flutter/gestures.dart';

/// A scale gesture that shares its touches with what is round the view. With
/// [oneFinger] false a drag of one is left to others; with [twoFingers] a
/// pinch is its own as the second finger lands, before a list round the view
/// can scroll with it.
class BadgeGestureRecognizer extends ScaleGestureRecognizer {
  BadgeGestureRecognizer({super.debugOwner});

  bool oneFinger = true;
  bool twoFingers = true;

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    // Fingers only: a trackpad counts as two, and its slide scrolls the page.
    if (twoFingers && event is PointerDownEvent && pointerCount >= 2) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && !oneFinger && pointerCount < 2) return;
    super.resolve(disposition);
  }
}
