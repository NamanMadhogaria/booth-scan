import 'dart:math' as math;

// Keep the same Material widgets on mobile and web.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'badge_frame.dart';
import 'booth_theme.dart';

class CaptureView extends StatelessWidget {
  const CaptureView({
    super.key,
    required this.viewfinder,
    required this.galleryOnly,
    required this.busy,
    required this.flash,
    required this.message,
    required this.diagnostic,
    required this.savedName,
    required this.preview,
    required this.focus,
    required this.toggleFlash,
    required this.copyDiagnostic,
    required this.choosePhoto,
    required this.takePhoto,
    required this.manual,
  });

  final GlobalKey viewfinder;
  final bool galleryOnly, busy, flash;
  final String? message, diagnostic, savedName;
  final Widget? preview;
  final VoidCallback? focus, toggleFlash, takePhoto;
  final VoidCallback copyDiagnostic, choosePhoto, manual;

  Widget _control(IconData icon, String label, VoidCallback? action) {
    return IconButton.filledTonal(
      onPressed: action,
      tooltip: label,
      style: IconButton.styleFrom(
        backgroundColor: BoothTheme.raised,
        foregroundColor: BoothTheme.ink,
        disabledBackgroundColor: BoothTheme.surface,
        disabledForegroundColor: BoothTheme.muted,
        minimumSize: const Size(48, 48),
      ),
      icon: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label =
        message ??
        (busy
            ? 'Reading badge…'
            : savedName != null
            ? (savedName!.isEmpty
                  ? 'Saved. Ready for the next badge.'
                  : 'Saved $savedName. Ready for the next badge.')
            : galleryOnly
            ? 'Choose a clear photo of one badge.'
            : 'Fit the entire badge inside the frame');
    return Scaffold(
      backgroundColor: BoothTheme.canvas,
      body: LayoutBuilder(
        builder: (context, bounds) {
          final window = Size(bounds.maxWidth, bounds.maxHeight);
          final padding = MediaQuery.paddingOf(context);
          final guide = badgeGuideRect(window, padding.top, padding.bottom);
          return Stack(
            key: viewfinder,
            fit: StackFit.expand,
            children: [
              ?preview,
              if (!galleryOnly && preview != null && focus != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: focus,
                  child: CustomPaint(
                    painter: _ScanGuide(guide, BoothTheme.accent),
                  ),
                ),
              if (preview == null)
                Center(
                  child: Icon(
                    galleryOnly ? Icons.image_outlined : Icons.badge_outlined,
                    size: 74,
                    color: BoothTheme.softRose,
                  ),
                ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _control(
                            Icons.close,
                            'Close scanner',
                            () => Navigator.of(context).maybePop(),
                          ),
                          Expanded(
                            child: Text(
                              galleryOnly ? 'Badge photo' : 'Scan badge',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: BoothTheme.ink,
                                fontSize: 20,
                                fontVariations: BoothTheme.medium,
                              ),
                            ),
                          ),
                          if (galleryOnly)
                            const SizedBox(width: 48)
                          else
                            _control(
                              flash ? Icons.flash_on : Icons.flash_off,
                              flash
                                  ? 'Turn flashlight off'
                                  : 'Turn flashlight on',
                              toggleFlash,
                            ),
                        ],
                      ),
                      const Spacer(),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 380),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: BoothTheme.surface,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: BoothTheme.ink,
                              fontVariations: BoothTheme.medium,
                            ),
                          ),
                        ),
                      ),
                      if (diagnostic != null)
                        TextButton(
                          onPressed: copyDiagnostic,
                          style: TextButton.styleFrom(
                            foregroundColor: BoothTheme.softRose,
                            backgroundColor: BoothTheme.surface,
                          ),
                          child: const Text('Copy scanner error'),
                        ),
                      const SizedBox(height: 16),
                      if (galleryOnly)
                        FilledButton.icon(
                          onPressed: busy ? null : choosePhoto,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Choose photo'),
                        )
                      else
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _control(
                              Icons.photo_library_outlined,
                              'Choose photo',
                              busy ? null : choosePhoto,
                            ),
                            FilledButton(
                              onPressed: takePhoto,
                              style: FilledButton.styleFrom(
                                shape: const CircleBorder(),
                                minimumSize: const Size(68, 68),
                                padding: EdgeInsets.zero,
                                backgroundColor: BoothTheme.rose,
                                foregroundColor: BoothTheme.onRose,
                                disabledBackgroundColor: BoothTheme.raised,
                                disabledForegroundColor: BoothTheme.muted,
                              ),
                              child: busy
                                  ? const SizedBox.square(
                                      dimension: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.camera_alt_outlined,
                                      semanticLabel: 'Capture badge',
                                    ),
                            ),
                            _control(
                              Icons.edit_outlined,
                              'Enter details manually',
                              busy ? null : manual,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ScanGuide extends CustomPainter {
  const _ScanGuide(this.rect, this.color);

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (rect.isEmpty) return;
    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(rect);
    canvas.drawPath(
      overlay,
      Paint()..color = BoothTheme.canvas.withValues(alpha: .70),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = color.withValues(alpha: .66)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final length = math.min(22.0, math.min(rect.width, rect.height) / 4);
    final corners = Path()
      ..moveTo(rect.left, rect.top + length)
      ..lineTo(rect.left, rect.top)
      ..lineTo(rect.left + length, rect.top)
      ..moveTo(rect.right - length, rect.top)
      ..lineTo(rect.right, rect.top)
      ..lineTo(rect.right, rect.top + length)
      ..moveTo(rect.right, rect.bottom - length)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.right - length, rect.bottom)
      ..moveTo(rect.left + length, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.bottom - length);
    canvas.drawPath(
      corners,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_ScanGuide oldDelegate) =>
      rect != oldDelegate.rect || color != oldDelegate.color;
}
