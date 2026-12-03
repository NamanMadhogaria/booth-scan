import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' show Rect;

import 'package:web/web.dart' as web;

Future<void> exportBadgeCsv(String csv, Rect? shareOrigin) async {
  final blob = web.Blob(
    [utf8.encode(csv).toJS].toJS,
    web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
  anchor
    ..href = url
    ..download = 'booth-scans.csv';
  try {
    web.document.body!.append(anchor);
    anchor.click();
  } finally {
    anchor.remove();
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
  }
}
