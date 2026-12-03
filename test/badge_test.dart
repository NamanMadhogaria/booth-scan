import 'dart:ui';

import 'package:booth_scan/badge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'reads the gallery test badge without using the event header as a name',
    () {
      final fields = parseBadge(
        'FIELDWORKS TECH EXPO 2026\nMAYA CHEN\nCompany: Northstar Labs\n'
        'Job title: Product Manager\nEmail: maya.chen@example.com\n'
        'Phone: +1 (202) 555-0147\nAttendee ID: TEST-0042\nATTENDEE',
      );
      expect(fields['name'], 'MAYA CHEN');
      expect(fields['company'], 'Northstar Labs');
      expect(fields['attendeeId'], 'TEST-0042');
      expect(fields['additional'], isNull);
    },
  );

  test('joins split names and reads printed company and registration ID', () {
    final fields = parseBadge(
      'GLOBAL INNOVATION\nSUMMIT 2026\nMICHAEL T.\nREYNOLDS\n'
      'Senior Solutions Architect\nApex Vanguard Technologies\n'
      'm.reynolds@example.com\nLocation: Austin, TX • Booth: B-14\n'
      'REG ID: 26-8849-T\nSPEAKER',
    );
    expect(fields['name'], 'MICHAEL T. REYNOLDS');
    expect(fields['title'], 'Senior Solutions Architect');
    expect(fields['company'], 'Apex Vanguard Technologies');
    expect(fields['location'], 'Austin, TX');
    expect(fields['attendeeId'], '26-8849-T');
    expect(fields['additional'], 'Booth: B-14');
  });

  test('CSV escapes spreadsheet expressions and keeps quoted text', () {
    final csv = badgesCsv([
      const BadgeRecord(
        id: 'test-scan',
        capturedAt: '2026-11-30T08:00:00.000Z',
        fields: {
          'name': 'Mina "MJ" Roy',
          'company': '=2+2',
          'phone': '+91 98765 43210',
        },
        rawText: '',
      ),
    ]);
    expect(csv, contains('"Mina ""MJ"" Roy"'));
    expect(csv, contains('"\'=2+2"'));
    expect(csv, contains('"\'+91 98765 43210"'));
  });

  test('reads labels and keeps unmatched badge information', () {
    final fields = parseBadge(
      'Name: Mina Roy\nCompany: Fieldworks\nDesignation: Lead\n'
      'Email: mina@example.com\nAttendee ID: 0088\nHall B',
    );
    expect(fields, {
      'name': 'Mina Roy',
      'company': 'Fieldworks',
      'title': 'Lead',
      'email': 'mina@example.com',
      'attendeeId': '0088',
      'additional': 'Hall B',
    });
  });

  test('recognizes a title between name and company', () {
    expect(
      parseBadge('Mina Roy\nEngineering Manager\nFieldworks\n+91 98765 43210'),
      {
        'name': 'Mina Roy',
        'company': 'Fieldworks',
        'title': 'Engineering Manager',
        'phone': '+91 98765 43210',
      },
    );
  });

  test('keeps a two-line badge as name and company', () {
    expect(parseBadge('Mina Roy\nThe Consultant'), {
      'name': 'Mina Roy',
      'company': 'The Consultant',
    });
  });

  test(
    'scores 50 synthetic layouts and keeps the correct name and company',
    () {
      const examples = [
        ('Mina Roy', 'Fieldworks'),
        ('Davi Costa', 'Northstar Labs'),
        ('Amira Khan', 'Kite'),
        ('Sofia Alvarez', 'Redwood Systems'),
        ('Ayo Bello', 'Orbit'),
        ('Daniel Kim', 'Summitview Technologies'),
        ('Leila Haddad', 'White Oak Studio'),
        ('Pablo Gómez', 'Copperbridge'),
        ('Sara Byrne', 'Horizon Consulting'),
        ('Nina Gupta', 'Terrace Group'),
      ];
      for (final (name, company) in examples) {
        final first = name.split(' ').first;
        final last = name.split(' ').last;
        final fixtures = [
          [(name, 38.0), (company, 18.0)],
          [
            ('TECH EXPO 2026', 17.0),
            (name.toUpperCase(), 38.0),
            ('Senior Solutions Architect', 18.0),
            (company, 18.0),
            ('EXHIBITOR', 42.0),
          ],
          [
            ('GLOBAL INNOVATION', 16.0),
            ('SUMMIT 2026', 16.0),
            (first.toUpperCase(), 38.0),
            (last.toUpperCase(), 36.0),
            (company, 22.0),
          ],
          [
            ('Full name: $name', 18.0),
            ('Organization: $company', 18.0),
            ('Booth: C-14', 14.0),
          ],
          [
            (name, 31.0),
            (company, 22.0),
            ('Product Manager', 18.0),
            ('name@example.com', 16.0),
          ],
        ];
        for (final rows in fixtures) {
          final result = scoreBadge(
            '',
            layout: _layout(rows).reversed.toList(),
          );
          expect(
            result.fields['name']?.toLowerCase(),
            name.toLowerCase(),
            reason: '$rows',
          );
          expect(result.fields['company'], company, reason: '$rows');
          expect(result.suggestions['name'], isNull);
          expect(result.suggestions['company'], isNull);
        }
      }
    },
  );

  test('asks for review when printed company and contact code disagree', () {
    final result = scoreBadge(
      'Name: Mina Roy\nCompany: Fieldworks',
      contact: {'name': 'Mina Roy', 'company': 'Northstar Labs'},
    );
    expect(result.fields['name'], 'Mina Roy');
    expect(result.fields['company'], isNull);
    expect(result.suggestions['company'], ['Fieldworks', 'Northstar Labs']);
  });

  test('uses contact code fields when the printed badge has no text', () {
    final result = scoreBadge(
      '',
      contact: {
        'name': 'Mina Roy',
        'company': 'Fieldworks',
        'email': 'mina@fieldworks.example',
      },
    );
    expect(result.fields, {
      'name': 'Mina Roy',
      'company': 'Fieldworks',
      'email': 'mina@fieldworks.example',
    });
  });

  test('does not turn an email domain or booth note into a company', () {
    final result = scoreBadge(
      '',
      layout: _layout([
        ('Mina Roy', 38.0),
        ('Hall B', 18.0),
        ('mina@fieldworks.example', 16.0),
      ]),
    );
    expect(result.fields['name'], 'Mina Roy');
    expect(result.fields['company'], isNull);
    expect(result.fields['additional'], 'Hall B');
  });

  test('leaves equally prominent names for review', () {
    final result = scoreBadge(
      '',
      layout: _layout([
        ('Mina Roy', 36.0),
        ('Daniel Kim', 36.0),
        ('SPEAKER', 36.0),
      ]),
    );
    expect(result.fields['name'], isNull);
    expect(result.suggestions['name'], ['Mina Roy', 'Daniel Kim']);
  });

  test('does not treat the next unlabeled line as a company by default', () {
    final result = scoreBadge(
      '',
      layout: _layout([
        ('Mina Roy', 38.0),
        ('Digital Strategy', 18.0),
        ('Kestrel', 18.0),
      ]),
    );
    expect(result.fields['name'], 'Mina Roy');
    expect(result.fields['company'], isNull);
    expect(
      result.suggestions['company'],
      containsAll(['Digital Strategy', 'Kestrel']),
    );
  });

  test('can use a job title to distinguish the name from an event heading', () {
    final result = scoreBadge(
      '',
      layout: _layout([
        ('FIELDWORKS LIVE', 38.0),
        ('Mina Roy', 20.0),
        ('Product Lead', 16.0),
        ('Kestrel', 16.0),
      ]),
    );
    expect(result.fields['name'], 'Mina Roy');
    expect(result.fields['title'], 'Product Lead');
    expect(result.fields['company'], 'Kestrel');
  });

  test(
    'reads a name above its label on a student ID without inventing an employer',
    () {
      final rows = [
        ('SCREEN TOOLBAR', 30.0),
        ('COLLEGE OF ENGINEERING', 20.0),
        ('080-12345678', 17.0),
        ('Student ID TEST-0042', 15.0),
        ('ANIKA SHAH', 23.0),
        ('Name', 12.0),
        ('Course', 12.0),
        ('B.E. in Mechanical Engineering', 15.0),
        ('Valid Upto', 12.0),
      ];
      for (final result in [
        scoreBadge(rows.map((row) => row.$1).join('\n')),
        scoreBadge('', layout: _layout(rows)),
      ]) {
        expect(result.fields['name'], 'ANIKA SHAH');
        expect(result.fields['company'], isNull);
        expect(result.fields['title'], isNull);
        expect(result.fields['phone'], isNull);
      }
    },
  );
}

List<BadgeTextLine> _layout(List<(String, double)> rows) {
  var y = 0.0;
  return [
    for (final (text, size) in rows)
      (
        text: text,
        bounds: Rect.fromLTWH(
          100 - text.length * 3,
          (y += size + 7) - size,
          text.length * 6,
          size,
        ),
      ),
  ];
}
