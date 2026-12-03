import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'badge.dart';
import 'badge_frame.dart';

import 'capture_result.dart';

export 'capture_result.dart';

class BadgeReader {
  final _text = TextRecognizer(script: TextRecognitionScript.latin);
  final _codes = BarcodeScanner(
    formats: [
      BarcodeFormat.qrCode,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.pdf417,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.aztec,
    ],
  );

  Future<BadgeRead> read(InputImage image) async {
    var printed = '';
    var layout = <BadgeTextLine>[];
    String? textError;
    var codes = <Barcode>[];
    await Future.wait([
      () async {
        try {
          final result = await _recognize(image);
          printed = result.text.trim();
          layout = [
            for (final block in result.blocks)
              for (final line in block.lines)
                (text: line.text, bounds: line.boundingBox),
          ];
        } catch (error) {
          textError = reportCaptureFailure('text reader', error);
        }
      }(),
      () async {
        try {
          codes = await _codes.processImage(image);
        } catch (error) {
          reportCaptureFailure('barcode reader', error);
        }
      }(),
    ]);

    final decodedContact = <String, String>{};
    final contacts = codes
        .map((code) => code.value)
        .whereType<BarcodeContactInfo>()
        .toList();
    if (contacts.length == 1) {
      final contact = contacts.single;
      final name = [
        contact.firstName,
        contact.middleName,
        contact.lastName,
      ].whereType<String>().where((part) => part.trim().isNotEmpty).join(' ');
      final fromCode = <String, String?>{
        'name': contact.formattedName ?? name,
        'company': contact.organizationName,
        'title': contact.jobTitle,
        'email': contact.emails.firstOrNull?.address,
        'phone': contact.phoneNumbers.firstOrNull?.number,
        'website': contact.urls.firstOrNull,
      };
      for (final field in fromCode.entries) {
        final value = field.value?.trim();
        if (value != null && value.isNotEmpty) {
          decodedContact[field.key] = value;
        }
      }
    }
    final scored = scoreBadge(printed, layout: layout, contact: decodedContact);
    final fields = scored.fields;
    if (contacts.isEmpty &&
        codes.length == 1 &&
        !scored.suggestions.containsKey('attendeeId')) {
      final code = codes.single.rawValue?.trim();
      // A single short, numeric-bearing token can serve as a badge lookup key.
      if (code != null &&
          RegExp(r'^[A-Za-z0-9_-]{4,32}$').hasMatch(code) &&
          RegExp(r'\d').hasMatch(code)) {
        fields.putIfAbsent('attendeeId', () => code);
      }
    }
    return (
      text: printed,
      fields: fields,
      suggestions: scored.suggestions,
      textError: textError,
    );
  }

  Future<RecognizedText> _recognize(InputImage input) async {
    try {
      return await _text.processImage(input);
    } on PlatformException catch (error) {
      final path = input.filePath;
      if (!Platform.isAndroid || path == null) rethrow;
      reportCaptureFailure('photo OCR first attempt', error);
      // Re-decode the still on Android to bypass ML Kit's file/URI decoder.
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      ui.ImageDescriptor? descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final codec = await descriptor.instantiateCodec(
          targetWidth:
              descriptor.width >= descriptor.height && descriptor.width > 2000
              ? 2000
              : null,
          targetHeight:
              descriptor.height > descriptor.width && descriptor.height > 2000
              ? 2000
              : null,
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            final rgba = await frame.image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            );
            if (rgba == null) rethrow;
            return await _text.processImage(
              InputImage.fromBitmap(
                bitmap: rgba.buffer.asUint8List(
                  rgba.offsetInBytes,
                  rgba.lengthInBytes,
                ),
                width: frame.image.width,
                height: frame.image.height,
              ),
            );
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor?.dispose();
        buffer.dispose();
      }
    }
  }

  Future<void> close() async {
    await Future.wait([_text.close(), _codes.close()]);
  }
}

InputImage? badgeCameraFrame(
  CameraController camera,
  CameraImage frame,
  Rect guide,
  Size previewSize,
) {
  if (frame.planes.length != 1) return null;
  final plane = frame.planes.single;
  final sensor = camera.description.sensorOrientation;
  var rotation = sensor;
  final InputImageFormat format;
  if (Platform.isAndroid) {
    if (frame.format.group != ImageFormatGroup.nv21 &&
        frame.format.group != ImageFormatGroup.yuv420) {
      return null;
    }
    if (plane.bytes.length != frame.width * frame.height * 3 ~/ 2) return null;
    final orientation = switch (camera.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final isFront =
        camera.description.lensDirection == CameraLensDirection.front;
    rotation = (sensor + (isFront ? orientation : -orientation) + 360) % 360;
    format = InputImageFormat.nv21;
  } else {
    if (frame.format.group != ImageFormatGroup.bgra8888) return null;
    format = InputImageFormat.bgra8888;
  }
  final angle = InputImageRotationValue.fromRawValue(rotation);
  if (angle == null) return null;
  final buffer = Size(frame.width.toDouble(), frame.height.toDouble());
  // On iOS the camera stream is already oriented by the capture connection.
  final bufferRotation = Platform.isAndroid ? rotation : 0;
  final uprightSize = bufferRotation == 90 || bufferRotation == 270
      ? buffer.flipped
      : buffer;
  var region = mapBadgeFrame(guide, previewSize, uprightSize);
  if (camera.description.lensDirection == CameraLensDirection.front) {
    region = Rect.fromLTRB(
      uprightSize.width - region.right,
      region.top,
      uprightSize.width - region.left,
      region.bottom,
    );
  }
  final nv21 = format == InputImageFormat.nv21;
  region = pixelBadgeFrame(
    rotateBadgeFrameToBuffer(region, buffer, bufferRotation),
    alignment: nv21 ? 2 : 1,
  );
  if (region.width < 32 || region.height < 32) return null;
  final stride = nv21 ? frame.width : plane.bytesPerRow;
  if (!nv21 &&
      (stride < frame.width * 4 ||
          plane.bytes.length < stride * (frame.height - 1) + frame.width * 4)) {
    return null;
  }
  return InputImage.fromBytes(
    bytes: cropBadgePixels(
      plane.bytes,
      buffer,
      region,
      stride: stride,
      nv21: nv21,
    ),
    metadata: InputImageMetadata(
      size: region.size,
      rotation: angle,
      format: format,
      bytesPerRow: region.width.toInt() * (nv21 ? 1 : 4),
    ),
  );
}
