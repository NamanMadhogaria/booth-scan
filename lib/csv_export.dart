import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:share_plus/share_plus.dart';

Future<void> exportBadgeCsv(String csv, Rect? shareOrigin) =>
    SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(utf8.encode(csv), mimeType: 'text/csv')],
        fileNameOverrides: ['booth-scans.csv'],
        sharePositionOrigin: shareOrigin,
      ),
    );
