import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

final _sheetId = RegExp(r'^[A-Za-z0-9_-]{20,100}$');
final _sheetPath = RegExp(
  r'^/spreadsheets/(?:u/\d+/)?d/([A-Za-z0-9_-]{20,100})(?:/|$)',
);

class SheetDestination {
  const SheetDestination(this.id, this.name);

  final String id;
  final String name;

  static bool isValidId(String id) => _sheetId.hasMatch(id);

  static String? idFromUrl(String input) {
    final url = Uri.tryParse(input.trim());
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'docs.google.com' ||
        url.userInfo.isNotEmpty ||
        url.port != 443) {
      return null;
    }
    return _sheetPath.firstMatch(url.path)?.group(1);
  }

  String get shortId => id.substring(id.length - 6);
  Uri get url => Uri.https('docs.google.com', '/spreadsheets/d/$id/edit');
}

class SheetDestinations {
  const SheetDestinations({this.sheets = const [], this.selectedId});

  final List<SheetDestination> sheets;
  final String? selectedId;

  SheetDestination? get selected =>
      sheets.where((sheet) => sheet.id == selectedId).firstOrNull;
}

class SheetDestinationStore {
  const SheetDestinationStore();

  static const _storage = FlutterSecureStorage();
  static const _key = 'booth-scan-sheet-destinations';
  static const _creationKey = 'booth-scan-sheet-creation';

  Future<String> creationId(String name) async {
    final saved = await _storage.read(key: _creationKey);
    if (saved != null) {
      if (jsonDecode(saved) case {
        'name': final String savedName,
        'id': final String id,
      } when savedName == name) {
        return id;
      }
    }
    final id = const Uuid().v4();
    await _storage.write(
      key: _creationKey,
      value: jsonEncode({'name': name, 'id': id}),
    );
    return id;
  }

  Future<void> finishCreation() => _storage.delete(key: _creationKey);

  Future<SheetDestinations> load({SheetDestination? defaultSheet}) async {
    final saved = await _storage.read(key: _key);
    if (saved == null) {
      return SheetDestinations(
        sheets: [?defaultSheet],
        selectedId: defaultSheet?.id,
      );
    }
    final decoded = jsonDecode(saved) as Map<String, dynamic>;
    final sheets = [
      for (final item in decoded['sheets'] as List)
        if (item case {
          'id': final String id,
          'name': final String name,
        } when _sheetId.hasMatch(id))
          SheetDestination(id, name),
    ];
    return SheetDestinations(
      sheets: sheets,
      selectedId: decoded['selectedId'] as String?,
    );
  }

  Future<void> save(SheetDestinations destinations) => _storage.write(
    key: _key,
    value: jsonEncode({
      'selectedId': destinations.selectedId,
      'sheets': [
        for (final sheet in destinations.sheets)
          {'id': sheet.id, 'name': sheet.name},
      ],
    }),
  );
}
