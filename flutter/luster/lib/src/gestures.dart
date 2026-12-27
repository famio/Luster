import 'package:flutter/gestures.dart';

/// A scale gesture that can leave one finger to others: with [oneFinger]
/// false it claims a touch only once a second finger, or a trackpad, is on
/// it, so a drag goes to what is round the view.
class BadgeGestureRecognizer extends ScaleGestureRecognizer {
  BadgeGestureRecognizer({super.debugOwner});

  bool oneFinger = true;

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && !oneFinger && pointerCount < 2) return;
    super.resolve(disposition);
  }
}
