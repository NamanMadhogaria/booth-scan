Map<String, String> readQrContact(String? code) {
  if (code == null) return {};
  final vcard = code.trimLeft().toUpperCase().startsWith('BEGIN:VCARD');
  final mecard = code.toUpperCase().startsWith('MECARD:');
  if (!vcard && !mecard) return {};

  final values = <String, String>{};
  final entries = vcard
      ? code.replaceAll(RegExp(r'\r?\n[ \t]'), '').split(RegExp(r'\r?\n'))
      : _splitQrValue(code.substring(7), ';');
  for (final entry in entries) {
    final colon = entry.indexOf(':');
    if (colon == -1) continue;
    final key = entry.substring(0, colon).split(';').first.split('.').last;
    final value = entry.substring(colon + 1).trim();
    if (value.isNotEmpty) values.putIfAbsent(key.toUpperCase(), () => value);
  }
  final nameParts = _splitQrValue(values['N'] ?? '', vcard ? ';' : ',');
  final fullName = [
    if (vcard && nameParts.length > 3) _unescapeQrValue(nameParts[3]),
    if (nameParts.length > 1) _unescapeQrValue(nameParts[1]),
    if (vcard && nameParts.length > 2) _unescapeQrValue(nameParts[2]),
    _unescapeQrValue(nameParts.first),
    if (vcard && nameParts.length > 4) _unescapeQrValue(nameParts[4]),
  ].where((part) => part.isNotEmpty).join(' ');
  final formattedName = _unescapeQrValue(values['FN'] ?? '');
  final fields = {
    'name': formattedName.isEmpty ? fullName : formattedName,
    'company': _unescapeQrValue(_splitQrValue(values['ORG'] ?? '', ';').first),
    'title': _unescapeQrValue(values['TITLE'] ?? ''),
    'email': _unescapeQrValue(values['EMAIL'] ?? ''),
    'phone': _unescapeQrValue(
      values['TEL'] ?? '',
    ).replaceFirst(RegExp(r'^tel:', caseSensitive: false), ''),
    'website': _unescapeQrValue(values['URL'] ?? ''),
  };
  fields.removeWhere((_, value) => value.isEmpty);
  return fields;
}

List<String> _splitQrValue(String value, String separator) {
  final parts = <String>[];
  var start = 0;
  for (var index = 0; index < value.length; index++) {
    if (value[index] == r'\') {
      index++;
    } else if (value[index] == separator) {
      parts.add(value.substring(start, index));
      start = index + 1;
    }
  }
  parts.add(value.substring(start));
  return parts;
}

String _unescapeQrValue(String value) => value
    .replaceAllMapped(
      RegExp(r'\\([nN,;:\\])'),
      (match) => match[1]!.toLowerCase() == 'n' ? ' ' : match[1]!,
    )
    .trim();
