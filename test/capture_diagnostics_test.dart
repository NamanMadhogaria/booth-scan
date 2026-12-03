import 'package:booth_scan/badge_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps the platform error and redacts the photo path', () {
    final detail = reportCaptureFailure(
      'text reader',
      PlatformException(
        code: 'InputImageConverterError',
        message: 'Unable to read /data/user/0/com.boothscan/cache/badge.png',
      ),
    );
    expect(detail, contains('text reader: InputImageConverterError'));
    expect(detail, contains('Unable to read [path]'));
    expect(detail, isNot(contains('badge.png')));
  });
}
