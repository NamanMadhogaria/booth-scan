import 'dart:async';
import 'dart:js_interop';

// Keep the same Material widgets on mobile and web.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

import 'badge.dart';
import 'badge_frame.dart';
import 'booth_theme.dart';
import 'capture_result.dart';
import 'capture_view.dart';
import 'qr_contact.dart';

@JS('boothScanner.start')
external JSPromise<JSBoolean> _startCamera(web.HTMLVideoElement video);
@JS('boothScanner.stop')
external void _stopCamera(web.HTMLVideoElement video);
@JS('boothScanner.torch')
external JSPromise<JSAny?> _setTorch(web.HTMLVideoElement video, bool enabled);
@JS('boothScanner.focus')
external JSPromise<JSAny?> _focusCamera(web.HTMLVideoElement video);
@JS('boothScanner.read')
external JSPromise<JSObject> _readImage(
  JSAny source,
  int left,
  int top,
  int width,
  int height,
  int maxSize,
);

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
  web.HTMLVideoElement? _video;
  Timer? _timer;
  Future<BadgeRead?>? _frame;
  bool _active = true;
  bool _ready = false;
  bool _cameraFailed = false;
  bool _liveFailed = false;
  bool _torchAvailable = false;
  bool _flash = false;
  bool _busy = false;
  int _cameraRun = 0;
  int _emptyFrames = 0;
  String? _message;
  String? _diagnostic;
  String? _savedName;
  String? _candidate;
  String? _lastScan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final photo = widget.recoveredPhoto;
    if (photo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_choosePhoto(photo));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Opening camera permission dialogs can make the page inactive briefly.
    if (state == AppLifecycleState.inactive) return;
    final active = state == AppLifecycleState.resumed;
    if (_active == active) return;
    _active = active;
    if (active) {
      unawaited(_openCamera());
    } else {
      _closeCamera();
      if (mounted) setState(() {});
    }
  }

  Future<void> _openCamera() async {
    final video = _video;
    if (video == null || !_active) return;
    final run = ++_cameraRun;
    try {
      final torch = (await _startCamera(video).toDart).toDart;
      if (!mounted || run != _cameraRun) return;
      setState(() {
        _ready = true;
        _cameraFailed = false;
        _liveFailed = false;
        _torchAvailable = torch;
        _message = null;
      });
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(milliseconds: 650),
        (_) => unawaited(_readFrame()),
      );
    } catch (error) {
      if (!mounted || run != _cameraRun) return;
      setState(() {
        _ready = false;
        _cameraFailed = true;
        _diagnostic = reportCaptureFailure('camera', error);
        _message = 'Camera unavailable. Check access or choose a photo.';
      });
    }
  }

  void _closeCamera() {
    ++_cameraRun;
    _timer?.cancel();
    _ready = false;
    _flash = false;
    final video = _video;
    if (video != null) _stopCamera(video);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closeCamera();
    super.dispose();
  }

  Rect? _region(web.HTMLVideoElement video) {
    final box = _viewfinder.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || video.videoWidth == 0) return null;
    final padding = MediaQuery.paddingOf(context);
    final frame = badgeGuideRect(box.size, padding.top, padding.bottom);
    final pixels = mapBadgeFrame(
      frame,
      box.size,
      Size(video.videoWidth.toDouble(), video.videoHeight.toDouble()),
    );
    return pixelBadgeFrame(pixels, alignment: 1);
  }

  Future<BadgeRead?> _readCamera(int maxSize) async {
    final video = _video;
    if (video == null || !_ready) return null;
    final region = _region(video);
    if (region == null || region.isEmpty) return null;
    return _read(video, region, maxSize);
  }

  Future<BadgeRead> _read(JSAny source, Rect region, int maxSize) async {
    try {
      final payload = await _readImage(
        source,
        region.left.toInt(),
        region.top.toInt(),
        region.width.toInt(),
        region.height.toInt(),
        maxSize,
      ).toDart;
      final data = payload.dartify()! as Map;
      final text = data['text'] as String;
      final layout = [
        for (final row in data['lines'] as List)
          (
            text: row['text'] as String,
            bounds: Rect.fromLTRB(
              (row['left'] as num).toDouble(),
              (row['top'] as num).toDouble(),
              (row['right'] as num).toDouble(),
              (row['bottom'] as num).toDouble(),
            ),
          ),
      ];
      final code = data['code'] as String?;
      final contact = readQrContact(code);
      final result = scoreBadge(text, layout: layout, contact: contact);
      if (contact.isEmpty &&
          code != null &&
          !result.suggestions.containsKey('attendeeId') &&
          RegExp(r'^[A-Za-z0-9_-]{4,32}$').hasMatch(code) &&
          RegExp(r'\d').hasMatch(code)) {
        result.fields.putIfAbsent('attendeeId', () => code);
      }
      return (
        text: text,
        fields: result.fields,
        suggestions: result.suggestions,
        textError: data['textError'] == true
            ? reportCaptureFailure('text reader', StateError('OCR failed'))
            : null,
      );
    } catch (error) {
      return (
        text: '',
        fields: <String, String>{},
        suggestions: <String, List<String>>{},
        textError: reportCaptureFailure('text reader', error),
      );
    }
  }

  Future<void> _readFrame() async {
    if (!_ready || !_active || _busy || _liveFailed || _frame != null) return;
    final run = _cameraRun;
    final pending = _readCamera(900);
    _frame = pending;
    final result = await pending;
    _frame = null;
    if (!mounted || run != _cameraRun || _busy || result == null) return;
    if (result.textError != null && result.fields.isEmpty) {
      setState(() {
        _liveFailed = true;
        _diagnostic = result.textError;
        _message = 'Live reading failed. Use capture or choose a photo.';
      });
      return;
    }
    final name = result.fields['name'];
    final hasDetails =
        result.suggestions.containsKey('company') ||
        result.fields.keys.any((key) => key != 'name' && key != 'additional');
    if (name == null || !hasDetails) {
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
      return;
    }
    if (_lastScan == key) return;
    _lastScan = key;
    _candidate = null;
    await _runCapture(() => _showReview(result));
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

  Future<void> _showReview(BadgeRead? result) async {
    if (!mounted) return;
    if (result != null && result.fields.isEmpty && result.suggestions.isEmpty) {
      setState(() {
        _diagnostic = result.textError;
        _message = result.textError != null
            ? 'Text reader could not process this image. Try a different photo.'
            : 'No badge details found. Move closer or choose a sharper photo.';
      });
      return;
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
    XFile? file;
    try {
      file =
          recovered ??
          await ImagePicker().pickImage(
            source: ImageSource.gallery,
            requestFullMetadata: false,
            maxWidth: 2400,
            maxHeight: 2400,
          );
    } catch (error) {
      if (mounted) {
        setState(() {
          _diagnostic = reportCaptureFailure('photo picker', error);
          _message =
              'Could not open that photo. Choose an image stored on this phone.';
        });
      }
      return;
    }
    if (!mounted) return;
    if (file == null) {
      if (widget.galleryOnly) Navigator.of(context).pop();
      return;
    }
    await _frame;
    final bytes = await file.readAsBytes();
    if (mounted) await _showReview(await _read(bytes.toJS, Rect.zero, 1800));
  });

  Future<void> _takePhoto() => _runCapture(() async {
    await _frame;
    if (!mounted) return;
    final result = await _readCamera(1600);
    if (!mounted) return;
    if (result == null) {
      setState(() {
        _message = 'Camera couldn’t take a photo. Try again or choose a photo.';
      });
      return;
    }
    await _showReview(result);
  });

  Future<void> _toggleFlash() async {
    final video = _video;
    if (video == null) return;
    try {
      await _setTorch(video, !_flash).toDart;
      if (mounted) setState(() => _flash = !_flash);
    } catch (error) {
      reportCaptureFailure('flashlight', error);
    }
  }

  Future<void> _focus() async {
    final video = _video;
    if (video == null) return;
    try {
      await _focusCamera(video).toDart;
    } catch (_) {
      // Some browsers expose no manual focus control.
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

  @override
  Widget build(BuildContext context) {
    final canCapture = _ready && _active && !_busy;
    return CaptureView(
      viewfinder: _viewfinder,
      galleryOnly: widget.galleryOnly,
      busy: _busy,
      flash: _flash,
      message: _message,
      diagnostic: _diagnostic,
      savedName: _savedName,
      preview: widget.galleryOnly
          ? null
          : Stack(
              fit: StackFit.expand,
              children: [
                HtmlElementView.fromTagName(
                  tagName: 'video',
                  onElementCreated: (element) {
                    final video = element as web.HTMLVideoElement;
                    video.style
                      ..width = '100%'
                      ..height = '100%'
                      ..objectFit = 'cover'
                      ..pointerEvents = 'none';
                    _video = video;
                    unawaited(_openCamera());
                  },
                ),
                if (_cameraFailed)
                  const Center(
                    child: Icon(
                      Icons.badge_outlined,
                      size: 74,
                      color: BoothTheme.softRose,
                    ),
                  ),
              ],
            ),
      focus: _ready ? _focus : null,
      toggleFlash: canCapture && _torchAvailable ? _toggleFlash : null,
      copyDiagnostic: _copyDiagnostic,
      choosePhoto: _choosePhoto,
      takePhoto: canCapture ? _takePhoto : null,
      manual: () => _runCapture(() => _showReview(null)),
    );
  }
}
