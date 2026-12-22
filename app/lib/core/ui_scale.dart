import 'package:flutter/widgets.dart';

/// Draws the whole app smaller (or larger) by [scale], the way a higher-DPI screen would: every screen gets
/// 1 / [scale] times the room, and text, icons, padding and touch targets all shrink together, so layouts keep
/// their proportions. Images still decode at full sharpness (the device pixel ratio is adjusted to match).
///
/// The phone's own text-size setting is still honoured, but capped at 1.15 so very large system fonts cannot
/// push content off small screens.
class UiScale extends StatelessWidget {
  const UiScale({super.key, required this.scale, required this.child});

  final double scale;
  final Widget child;

  static const double _maxTextScale = 1.15;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final textScaler = mq.textScaler.clamp(maxScaleFactor: _maxTextScale);
    if (scale == 1.0) {
      return MediaQuery(data: mq.copyWith(textScaler: textScaler), child: child);
    }
    final size = mq.size / scale;
    return MediaQuery(
      data: mq.copyWith(
        size: size,
        devicePixelRatio: mq.devicePixelRatio * scale,
        padding: mq.padding / scale,
        viewPadding: mq.viewPadding / scale,
        viewInsets: mq.viewInsets / scale,
        systemGestureInsets: mq.systemGestureInsets / scale,
        textScaler: textScaler,
      ),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(width: size.width, height: size.height, child: child),
      ),
    );
  }
}
