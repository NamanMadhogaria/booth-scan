import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef BadgeRead = ({
  String text,
  Map<String, String> fields,
  Map<String, List<String>> suggestions,
  String? textError,
});

String reportCaptureFailure(String stage, Object error) {
  final (code, message) = switch (error) {
    PlatformException(:final code, :final message) => (code, message),
    CameraException(:final code, :final description) => (code, description),
    _ => (error.runtimeType.toString(), null),
  };
  final safe = message
      ?.replaceAll(
        RegExp(r'(?:file:|content:|[A-Za-z]:[\\/]|/)[^\s,)]+'),
        '[path]',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final summary = safe == null || safe.isEmpty
      ? '$stage: $code'
      : '$stage: $code — ${safe.length > 240 ? safe.substring(0, 240) : safe}';
  final stack = error is PlatformException ? error.stacktrace : null;
  final frames = stack
      ?.split('\n')
      .map((line) => line.trim())
      .where((line) => RegExp(r'^at [\w.$]+\([\w.$:\s]+\)$').hasMatch(line))
      .take(4)
      .join('\n');
  final detail = frames == null || frames.isEmpty
      ? summary
      : '$summary\n$frames';
  debugPrint('Booth Scan $detail');
  return detail;
}
