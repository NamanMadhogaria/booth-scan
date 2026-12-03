import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart' show applyBoxFit, BoxFit;

Rect badgeGuideRect(Size window, double topInset, double bottomInset) {
  final top = topInset + 68;
  final bottom = math.max(top, window.height - bottomInset - 144);
  final width = math.min(window.width * .93, 560.0);
  return Rect.fromCenter(
    center: Offset(window.width / 2, (top + bottom) / 2),
    width: width,
    height: math.min(bottom - top, width * 1.38),
  );
}

// Map a viewfinder rectangle through the same centered BoxFit.cover as the
// camera preview. The result is expressed in the source image's pixels.
Rect mapBadgeFrame(Rect frame, Size from, Size to) {
  final visible = applyBoxFit(BoxFit.cover, to, from).source;
  final origin = Offset(
    (to.width - visible.width) / 2,
    (to.height - visible.height) / 2,
  );
  return Rect.fromLTRB(
    origin.dx + frame.left / from.width * visible.width,
    origin.dy + frame.top / from.height * visible.height,
    origin.dx + frame.right / from.width * visible.width,
    origin.dy + frame.bottom / from.height * visible.height,
  ).intersect(Offset.zero & to);
}

Rect rotateBadgeFrameToBuffer(Rect upright, Size buffer, int rotation) =>
    switch (rotation) {
      90 => Rect.fromLTRB(
        upright.top,
        buffer.height - upright.right,
        upright.bottom,
        buffer.height - upright.left,
      ),
      180 => Rect.fromLTRB(
        buffer.width - upright.right,
        buffer.height - upright.bottom,
        buffer.width - upright.left,
        buffer.height - upright.top,
      ),
      270 => Rect.fromLTRB(
        buffer.width - upright.bottom,
        upright.left,
        buffer.width - upright.top,
        upright.right,
      ),
      _ => upright,
    };

Rect pixelBadgeFrame(Rect rect, {required int alignment}) => Rect.fromLTRB(
  (rect.left / alignment).ceilToDouble() * alignment,
  (rect.top / alignment).ceilToDouble() * alignment,
  (rect.right / alignment).floorToDouble() * alignment,
  (rect.bottom / alignment).floorToDouble() * alignment,
);

Uint8List cropBadgePixels(
  Uint8List bytes,
  Size source,
  Rect region, {
  required int stride,
  required bool nv21,
}) {
  final left = region.left.toInt();
  final top = region.top.toInt();
  final width = region.width.toInt();
  final height = region.height.toInt();
  final bytesPerPixel = nv21 ? 1 : 4;
  final rowSize = width * bytesPerPixel;
  final cropped = Uint8List(nv21 ? width * height * 3 ~/ 2 : rowSize * height);
  for (var row = 0; row < height; row++) {
    final sourceOffset = (top + row) * stride + left * bytesPerPixel;
    cropped.setRange(row * rowSize, (row + 1) * rowSize, bytes, sourceOffset);
  }
  if (nv21) {
    final sourceChroma = stride * source.height.toInt();
    final croppedChroma = width * height;
    for (var row = 0; row < height ~/ 2; row++) {
      final sourceOffset = sourceChroma + (top ~/ 2 + row) * stride + left;
      final destination = croppedChroma + row * width;
      cropped.setRange(destination, destination + width, bytes, sourceOffset);
    }
  }
  return cropped;
}
