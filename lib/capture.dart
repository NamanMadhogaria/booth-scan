import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;

import 'badge.dart';
import 'badge_frame.dart';
import 'badge_reader.dart';
import 'capture_view.dart';

class CapturePage extends StatefulWidget {
  const CapturePage({
    super.key,
    required this.review,
    this.galleryOnly = false,
    this.recoveredPhoto,
  });

  final Future<BadgeRecord?> Function(BuildContext, BadgeRead?) review;
  final bool galleryOnly;
  final XFile? recoveredPhoto;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  final _viewfinder = GlobalKey();
  final _reader = BadgeReader();
  final _clock = Stopwatch()..start();
  CameraController? _camera;
  Future<void> _cameraQueue = Future.value();
  Future<void>? _frame;
  Future<BadgeRead>? _fileRead;
  int _nextFrame = 0;
  int _emptyFrames = 0;
  bool _active = true;
  bool _busy = false;
  bool _flash = false;
  bool _streamAvailable = true;
  String? _message;
  String? _diagnostic;
  String? _candidate;
  int _candidateStartedAt = 0;
  String? _lastScan;
  String? _savedName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.galleryOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_choosePhoto(widget.recoveredPhoto));
      });
    } else {
      _updateCamera();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (!widget.galleryOnly) _updateCamera();
  }

  void _updateCamera() {
    _cameraQueue = _cameraQueue.then((_) async {
      if (!mounted || !_active) {
        final previous = _camera;
        if (mounted) {
          setState(() {
            _camera = null;
            _flash = false;
          });
        } else {
          _camera = null;
        }
        try {
          await previous?.dispose();
        } catch (error) {
          reportCaptureFailure('camera close', error);
        }
        return;
      }
      if (_camera != null) return;
      CameraController? controller;
      try {
        final available = await availableCameras();
        if (available.isEmpty) throw StateError('No camera');
        final back = available.firstWhere(
          (camera) => camera.lensDirection == CameraLensDirection.back,
          orElse: () => available.first,
        );
        controller = CameraController(
          back,
          ResolutionPreset.high,
          enableAudio: false,
          imageFormatGroup: Platform.isAndroid
              ? ImageFormatGroup.nv21
              : ImageFormatGroup.bgra8888,
        );
        await controller.initialize();
        if (!mounted || !_active) {
          await controller.dispose();
          return;
        }
        setState(() {
          _camera = controller;
          _message = null;
          _streamAvailable = true;
        });
        await _startStream(controller);
      } catch (error) {
        try {
          await controller?.dispose();
        } catch (closeError) {
          reportCaptureFailure('camera close', closeError);
        }
        final diagnostic = reportCaptureFailure('camera setup', error);
        if (mounted && _active) {
          setState(() {
            _camera = null;
            _diagnostic = diagnostic;
            _message = 'Camera unavailable. Check access or choose a photo.';
          });
        }
      }
    });
  }

  Future<void> _startStream(CameraController camera) async {
    if (!mounted ||
        !_active ||
        _camera != camera ||
        !_streamAvailable ||
        camera.value.isStreamingImages) {
      return;
    }
    try {
      await camera.startImageStream(_onFrame);
    } catch (error) {
      final diagnostic = reportCaptureFailure('live camera', error);
      if (mounted && _camera == camera) {
        setState(() {
          _streamAvailable = false;
          _diagnostic = diagnostic;
          _message = 'Live reading unavailable. Use the capture button.';
        });
      }
    }
  }

  void _onFrame(CameraImage frame) {
    final camera = _camera;
    if (!mounted ||
        !_active ||
        _busy ||
        !_streamAvailable ||
        camera == null ||
        _frame != null ||
        _clock.elapsedMilliseconds < _nextFrame) {
      return;
    }
    _nextFrame = _clock.elapsedMilliseconds + 300;
    final guide = _visibleGuide(camera);
    if (guide == null) return;
    final input = badgeCameraFrame(camera, frame, guide.region, guide.preview);
    if (input == null) {
      setState(() {
        _streamAvailable = false;
        _message = 'Live reading unavailable. Use the capture button.';
      });
      return;
    }
    final startedAt = _clock.elapsedMilliseconds;
    _frame = _readFrame(input, startedAt).whenComplete(() => _frame = null);
  }

  Future<void> _readFrame(InputImage input, int startedAt) async {
    final result = await _reader.read(input);
    if (!mounted || !_active || _busy) return;
    if (result.textError != null &&
        result.fields.isEmpty &&
        result.suggestions.isEmpty) {
      setState(() {
        _streamAvailable = false;
        _diagnostic = result.textError;
        _message = 'Live reading failed. Use capture or choose a photo.';
      });
      return;
    }
    final name = result.fields['name'];
    final hasSupportingDetails =
        result.suggestions.containsKey('company') ||
        result.fields.keys.any((key) => key != 'name' && key != 'additional');
    if (name == null || !hasSupportingDetails) {
      _candidate = null;
      if (++_emptyFrames >= 3 && result.fields.isEmpty) _lastScan = null;
      return;
    }
    _emptyFrames = 0;
    final key = [
      name,
      result.fields['company'],
      result.fields['attendeeId'],
    ].whereType<String>().join('|').toLowerCase().trim();
    if (_candidate != key) {
      _candidate = key;
      _candidateStartedAt = startedAt;
      return;
    }
    if (key == _lastScan) return;
    _lastScan = key;
    _candidate = null;
    await _runCapture(
      () => _showReview(result, source: 'live', startedAt: _candidateStartedAt),
    );
  }

  Future<void> _runCapture(Future<void> Function() action) async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _diagnostic = null;
      _savedName = null;
    });
    try {
      await action();
    } catch (error) {
      final diagnostic = reportCaptureFailure('badge review', error);
      if (mounted) {
        setState(() {
          _diagnostic = diagnostic;
          _message = 'Could not open the badge review. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showReview(
    BadgeRead? result, {
    String? source,
    int? startedAt,
  }) async {
    if (result != null && result.fields.isEmpty && result.suggestions.isEmpty) {
      setState(() {
        _diagnostic = result.textError;
        _message = result.textError != null
            ? 'Text reader could not process this image. Try a different photo.'
            : 'No badge details found. Move closer or choose a sharper photo.';
      });
      return;
    }
    if (startedAt != null) {
      final elapsed = _clock.elapsedMilliseconds - startedAt;
      debugPrint('Booth Scan $source capture to review: $elapsed ms');
    }
    final record = await widget.review(context, result);
    if (!mounted || record == null) return;
    if (widget.galleryOnly) {
      Navigator.of(context).pop();
    } else {
      setState(() => _savedName = record.fields['name'] ?? '');
    }
  }

  Future<void> _choosePhoto([XFile? recovered]) => _runCapture(() async {
    XFile? selected;
    try {
      selected =
          recovered ??
          await ImagePicker().pickImage(
            source: ImageSource.gallery,
            requestFullMetadata: false,
            maxWidth: 2400,
            maxHeight: 2400,
          );
    } catch (error) {
      final diagnostic = reportCaptureFailure('photo picker', error);
      if (mounted) {
        setState(() {
          _diagnostic = diagnostic;
          _message =
              'Could not open that photo. Choose an image stored on this phone.';
        });
      }
      return;
    }
    if (!mounted) return;
    if (selected == null) {
      if (widget.galleryOnly) Navigator.of(context).pop();
      return;
    }
    final startedAt = _clock.elapsedMilliseconds;
    await _frame;
    if (!mounted) return;
    final result = await _readPhoto(selected);
    if (mounted) {
      await _showReview(result, source: 'gallery', startedAt: startedAt);
    }
  });

  Future<void> _takePhoto() => _runCapture(() async {
    final camera = _camera;
    if (camera == null) return;
    final guide = _visibleGuide(camera);
    if (guide == null) return;
    final startedAt = _clock.elapsedMilliseconds;
    XFile? photo;
    try {
      if (camera.value.isStreamingImages) await camera.stopImageStream();
      photo = await camera.takePicture();
    } catch (error) {
      final diagnostic = reportCaptureFailure('photo capture', error);
      if (mounted) {
        setState(() {
          _diagnostic = diagnostic;
          _message =
              'Camera couldn’t take a photo. Try again or choose a photo.';
        });
      }
    } finally {
      await _startStream(camera);
    }
    if (photo == null) return;
    final cropped = File('${photo.path}.frame.png');
    try {
      await _frame;
      if (!mounted) return;
      try {
        await _cropPhoto(photo, cropped, guide);
      } catch (error) {
        final diagnostic = reportCaptureFailure('badge frame crop', error);
        if (mounted) {
          setState(() {
            _diagnostic = diagnostic;
            _message = 'Could not read inside the frame. Try capturing again.';
          });
        }
        return;
      }
      if (!mounted) return;
      final result = await _readPhoto(XFile(cropped.path));
      if (mounted) {
        await _showReview(result, source: 'camera', startedAt: startedAt);
      }
    } finally {
      for (final file in [cropped, File(photo.path)]) {
        try {
          await file.delete();
        } on FileSystemException {
          // The platform can clear the temporary files.
        }
      }
    }
  });

  Future<void> _cropPhoto(
    XFile photo,
    File output,
    ({Rect region, Size preview}) guide,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(photo.path);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        if (math.max(width, height) <= 2400) return const ui.TargetImageSize();
        return width >= height
            ? const ui.TargetImageSize(width: 2400)
            : const ui.TargetImageSize(height: 2400);
      },
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final source = Size(image.width.toDouble(), image.height.toDouble());
        final crop = pixelBadgeFrame(
          mapBadgeFrame(guide.region, guide.preview, source),
          alignment: 1,
        );
        if (crop.isEmpty) throw StateError('Empty badge frame');
        final recorder = ui.PictureRecorder();
        Canvas(
          recorder,
        ).drawImageRect(image, crop, Offset.zero & crop.size, Paint());
        final picture = recorder.endRecording();
        try {
          final cropped = await picture.toImage(
            crop.width.toInt(),
            crop.height.toInt(),
          );
          try {
            final png = await cropped.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (png == null) throw StateError('Could not encode badge frame');
            await output.writeAsBytes(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            cropped.dispose();
          }
        } finally {
          picture.dispose();
        }
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<BadgeRead> _readPhoto(XFile photo) async {
    final pending = _reader.read(InputImage.fromFilePath(photo.path));
    _fileRead = pending;
    try {
      return await pending;
    } finally {
      _fileRead = null;
    }
  }

  Future<void> _toggleFlash() async {
    final camera = _camera;
    if (camera == null) return;
    try {
      final on = !_flash;
      await camera.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      if (mounted && _camera == camera) setState(() => _flash = on);
    } catch (error) {
      reportCaptureFailure('flashlight', error);
      if (mounted) {
        setState(() => _message = 'This camera’s flashlight is unavailable.');
      }
    }
  }

  Future<void> _copyDiagnostic() async {
    final diagnostic = _diagnostic;
    if (diagnostic == null) return;
    await Clipboard.setData(ClipboardData(text: diagnostic));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Scanner error copied.')));
    }
  }

  Future<void> _focus() async {
    try {
      await _camera?.setFocusPoint(const Offset(.5, .5));
    } on CameraException {
      // Some lenses only support automatic focus.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _active = false;
    _updateCamera();
    unawaited(
      Future.wait<void>([
        _cameraQueue,
        ?_frame,
        if (_fileRead != null) _fileRead!.then<void>((_) {}),
      ]).whenComplete(_reader.close),
    );
    super.dispose();
  }

  Size _previewSize(CameraController camera) {
    final size = camera.value.previewSize!;
    final landscape = camera.value.deviceOrientation.name.startsWith(
      'landscape',
    );
    final shortSide = math.min(size.width, size.height);
    final longSide = math.max(size.width, size.height);
    return landscape ? Size(longSide, shortSide) : Size(shortSide, longSide);
  }

  Rect _guideRect(Size window) {
    final padding = MediaQuery.paddingOf(context);
    return badgeGuideRect(window, padding.top, padding.bottom);
  }

  ({Rect region, Size preview})? _visibleGuide(CameraController camera) {
    final box = _viewfinder.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) return null;
    final frame = _guideRect(box.size);
    if (frame.isEmpty) return null;
    final preview = _previewSize(camera);
    return (region: mapBadgeFrame(frame, box.size, preview), preview: preview);
  }

  Widget _preview(CameraController camera) {
    final size = _previewSize(camera);
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: CameraPreview(camera),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final canCapture = camera != null && _active && !_busy;
    return CaptureView(
      viewfinder: _viewfinder,
      galleryOnly: widget.galleryOnly,
      busy: _busy,
      flash: _flash,
      message: _message,
      diagnostic: _diagnostic,
      savedName: _savedName,
      preview: camera == null ? null : _preview(camera),
      focus: _focus,
      toggleFlash: canCapture ? _toggleFlash : null,
      copyDiagnostic: _copyDiagnostic,
      choosePhoto: _choosePhoto,
      takePhoto: canCapture ? _takePhoto : null,
      manual: () => _runCapture(() => _showReview(null)),
    );
  }
}
