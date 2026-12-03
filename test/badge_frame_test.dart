import 'dart:typed_data';
import 'dart:ui';

import 'package:booth_scan/badge_frame.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('portrait guide is tall and leaves room for scanner controls', () {
    const screen = Size(390, 844);
    final guide = badgeGuideRect(screen, 24, 24);
    expect(guide.width, greaterThan(350));
    expect(guide.height, greaterThan(guide.width));
    expect(guide.top, greaterThanOrEqualTo(92));
    expect(guide.bottom, lessThanOrEqualTo(676));
  });

  test('visible guide maps through a center-cropped camera preview', () {
    const screen = Size(400, 800);
    const preview = Size(600, 800);
    const guide = Rect.fromLTRB(20, 100, 380, 650);
    final previewRegion = mapBadgeFrame(guide, screen, preview);
    expect(previewRegion, const Rect.fromLTRB(120, 100, 480, 650));
    expect(
      mapBadgeFrame(previewRegion, preview, const Size(1200, 1600)),
      const Rect.fromLTRB(240, 200, 960, 1300),
    );
  });

  test('sensor rotation maps the same area in both portrait directions', () {
    const buffer = Size(800, 600);
    const region = Rect.fromLTRB(120, 100, 480, 650);
    expect(
      rotateBadgeFrameToBuffer(region, buffer, 90),
      const Rect.fromLTRB(100, 120, 650, 480),
    );
    expect(
      rotateBadgeFrameToBuffer(region, buffer, 270),
      const Rect.fromLTRB(150, 120, 700, 480),
    );
    expect(
      rotateBadgeFrameToBuffer(
        const Rect.fromLTRB(80, 60, 700, 500),
        buffer,
        180,
      ),
      const Rect.fromLTRB(100, 100, 720, 540),
    );
  });

  test('NV21 crop copies only guide luma and matching interleaved chroma', () {
    final bytes = Uint8List.fromList(List.generate(48, (index) => index));
    final region = pixelBadgeFrame(
      const Rect.fromLTRB(1.9, 1.2, 6.3, 4),
      alignment: 2,
    );
    final crop = cropBadgePixels(
      bytes,
      const Size(8, 4),
      region,
      stride: 8,
      nv21: true,
    );
    expect(crop, [18, 19, 20, 21, 26, 27, 28, 29, 42, 43, 44, 45]);
  });

  test('BGRA crop skips row padding and pixels outside the guide', () {
    final bytes = Uint8List.fromList(List.generate(32, (index) => index));
    final crop = cropBadgePixels(
      bytes,
      const Size(3, 2),
      const Rect.fromLTRB(1, 0, 2, 2),
      stride: 16,
      nv21: false,
    );
    expect(crop, [4, 5, 6, 7, 20, 21, 22, 23]);
  });
}
