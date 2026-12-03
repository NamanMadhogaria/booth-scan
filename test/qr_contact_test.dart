import 'package:booth_scan/qr_contact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the Booth Scan sample vCard fields', () {
    expect(
      readQrContact(
        [
          'BEGIN:VCARD',
          'VERSION:3.0',
          'N:Iqbal;Sana;;;',
          'FN:Sana Iqbal',
          'ORG:Cobalt Harbor',
          'TITLE:Product Manager',
          'EMAIL:sana.iqbal@example.com',
          'TEL:+12025550118',
          'END:VCARD',
        ].join('\r\n'),
      ),
      {
        'name': 'Sana Iqbal',
        'company': 'Cobalt Harbor',
        'title': 'Product Manager',
        'email': 'sana.iqbal@example.com',
        'phone': '+12025550118',
      },
    );
  });

  test('handles escaped characters and unstructured payloads', () {
    expect(readQrContact(r'MECARD:N:Iqbal,Sana;ORG:Cobalt\; Harbor;'), {
      'name': 'Sana Iqbal',
      'company': 'Cobalt; Harbor',
    });
    expect(readQrContact('EXPO-57392'), isEmpty);
    expect(readQrContact('https://example.com/attendee/57392'), isEmpty);
  });
}
