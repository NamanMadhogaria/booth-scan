import 'package:booth_scan/badge.dart';
import 'package:booth_scan/booth_theme.dart';
import 'package:booth_scan/main.dart';
import 'package:booth_scan/sheet_destinations.dart';
import 'package:booth_scan/sheet_settings.dart';
import 'package:booth_scan/store.dart';
import 'package:booth_scan/sync.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements BadgeStore {
  final records = <BadgeRecord>[];

  @override
  Future<void> add(BadgeRecord badge) async => records.add(badge);

  @override
  Future<void> updateFields(String id, Map<String, String> fields) async {
    final index = records.indexWhere((badge) => badge.id == id);
    final existing = records[index];
    records[index] = BadgeRecord(
      id: id,
      capturedAt: existing.capturedAt,
      fields: fields,
      rawText: existing.rawText,
      synced: existing.synced,
    );
  }

  @override
  Future<void> delete(String id) async =>
      records.removeWhere((badge) => badge.id == id);

  @override
  Future<List<BadgeRecord>> list({
    bool pendingOnly = false,
    int? limit,
  }) async => records;

  @override
  Future<void> markSynced(Iterable<String> ids) async {}

  @override
  Future<int> pendingCount() async =>
      records.where((badge) => !badge.synced).length;

  @override
  Future<BadgeChange?> nextBadgeChange(String? selectedSheet) async => null;

  @override
  Future<void> confirmBadgeChange(BadgeChange change) async {}
}

class _UnavailableSync extends BadgeSync {
  _UnavailableSync(super.store);

  @override
  Future<GoogleConnectionStatus> googleStatus() async =>
      (admin: false, ready: true, connected: false);

  @override
  Future<String> sync() async => throw Exception('Connection interrupted');
}

class _PublicSheetSync extends _UnavailableSync {
  _PublicSheetSync(super.store);

  @override
  bool get publicUploads => true;

  @override
  SheetDestination? get defaultPublicSheet =>
      const SheetDestination('synthetic_spreadsheet_id', 'Shared booth sheet');

  @override
  Future<SheetDestination> approveSheetLink(SheetDestination sheet) async =>
      SheetDestination(sheet.id, 'Approved event leads');
}

class _PreparedPhoneSync extends BadgeSync {
  _PreparedPhoneSync(super.store);

  int organizerStatusRequests = 0;
  int uploads = 0;

  @override
  Future<SheetDestination?> assignedSheet() async =>
      const SheetDestination('synthetic_spreadsheet_id', 'Shared booth sheet');

  @override
  Future<GoogleConnectionStatus> googleStatus() async {
    organizerStatusRequests++;
    throw StateError('Prepared phones do not need an organizer session');
  }

  @override
  Future<String> sync() async {
    uploads++;
    return 'All scans synced.';
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('public sync shows the shared sheet without sign-in or setup', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SheetSettingsPage(
          configured: true,
          pending: 1,
          sync: _PublicSheetSync(_MemoryStore()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shared booth sheet'), findsOneWidget);
    expect(find.text('Organizer sign-in'), findsNothing);
    await tester.tap(find.text('Add Google Sheet'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'https://docs.google.com/spreadsheets/d/second_test_spreadsheet/edit',
    );
    await tester.tap(find.text('Add sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approved event leads'));
    await tester.pumpAndSettle();
    expect(find.text('Selected · dsheet'), findsOneWidget);
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Unsynced scans are still saved'),
      findsOneWidget,
    );
  });

  testWidgets('a prepared staff phone syncs without an organizer sign-in', (
    tester,
  ) async {
    final sync = _PreparedPhoneSync(_MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: SheetSettingsPage(configured: true, pending: 1, sync: sync),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shared booth sheet'), findsOneWidget);
    expect(find.text('Add Google Sheet'), findsNothing);
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.text('All scans synced.'), findsOneWidget);
    expect(sync.organizerStatusRequests, 0);
    expect(sync.uploads, 1);
  });

  testWidgets('sync failure stays visible on the Google Sheets screen', (
    tester,
  ) async {
    final sync = _UnavailableSync(_MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SheetSettingsPage(
                    configured: true,
                    pending: 0,
                    sync: sync,
                  ),
                ),
              ),
              child: const Text('Open settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.text('Google Sheets sync'), findsOneWidget);
    expect(
      find.textContaining('Unsynced scans are still saved'),
      findsOneWidget,
    );
    expect(find.text('Open settings'), findsNothing);
  });

  testWidgets('shared booth sign-in does not offer a setup code', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: SheetSettingsPage(configured: true, pending: 0)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Organizer sign-in'), findsOneWidget);
    expect(find.text('Set up booth owner'), findsNothing);
    expect(find.text('Booth setup code'), findsNothing);
  });

  Future<void> openSheets(WidgetTester tester) async {
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.text('CSV'), findsOneWidget);
    await tester.tap(find.text('Google Sheets'));
    await tester.pumpAndSettle();
  }

  testWidgets('adds two sheets, selects one, and removes it from the phone', (
    tester,
  ) async {
    final store = _MemoryStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: BoothTheme.build(),
        home: BoothHome(openStore: () async => store),
      ),
    );
    await tester.pumpAndSettle();
    await openSheets(tester);
    expect(find.text('Create Google Sheet'), findsOneWidget);
    const first = 'FirstTrainingSheetID01';
    const second = 'SecondTrainingSheetID02';

    Future<void> add(String id, String name) async {
      await tester.tap(find.text('Add Google Sheet'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Google Sheets link'),
        'https://docs.google.com/spreadsheets/d/$id/edit#gid=0',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name (optional)'),
        name,
      );
      await tester.tap(find.text('Add sheet'));
      await tester.pumpAndSettle();
    }

    await add(first, 'Event leads');
    await add(second, 'Test leads');
    expect(find.text('Selected · etID01'), findsOneWidget);
    await tester.tap(find.text('Test leads'));
    await tester.pumpAndSettle();
    expect(find.text('Selected · etID02'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove Test leads'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Test leads'), findsNothing);
    expect(find.textContaining('Selected ·'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openSheets(tester);
    expect(find.text('Event leads'), findsOneWidget);
    expect(find.text('Test leads'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Gallery and Export stay aligned on a compact screen with large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _MemoryStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: BoothTheme.build(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: BoothHome(openStore: () async => store),
        ),
      );
      await tester.pumpAndSettle();
      final gallery = find.text('Gallery');
      final export = find.text('Export');
      expect(tester.widget<Text>(gallery).softWrap, isFalse);
      expect(tester.widget<Text>(export).softWrap, isFalse);
      expect(
        tester.getCenter(gallery).dy,
        closeTo(tester.getCenter(export).dy, .1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('edits and deletes a saved badge from the home list', (
    tester,
  ) async {
    final store = _MemoryStore();
    await store.add(
      const BadgeRecord(
        id: 'badge-1',
        capturedAt: '2026-11-30T10:00:00Z',
        fields: {'name': 'Mina Roy', 'company': 'Fieldwork'},
        rawText: 'Mina Roy\nFieldwork',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: BoothTheme.build(),
        home: BoothHome(openStore: () async => store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Scan'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Booth Scan'), findsOneWidget);
    await openSheets(tester);
    expect(find.text('Google Sheets sync'), findsOneWidget);
    expect(find.text('Setup required'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mina Roy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Company'),
      'Fieldworks',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = store.records.single;
    expect(saved.id, 'badge-1');
    expect(saved.capturedAt, '2026-11-30T10:00:00Z');
    expect(saved.rawText, 'Mina Roy\nFieldwork');
    expect(saved.fields['company'], 'Fieldworks');

    await tester.tap(find.text('Mina Roy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.records, hasLength(1));

    await tester.tap(find.text('Mina Roy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(store.records, isEmpty);
    expect(find.text('No badges scanned yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('lets staff choose an ambiguous company before saving', (
    tester,
  ) async {
    final store = _MemoryStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<BadgeRecord>(
                MaterialPageRoute(
                  builder: (_) => ReviewPage(
                    rawText: 'Mina Roy\nFieldworks',
                    initialFields: const {'name': 'Mina Roy'},
                    suggestions: const {
                      'company': ['Fieldworks', 'Northstar Labs'],
                    },
                    store: store,
                  ),
                ),
              ),
              child: const Text('Open review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    expect(find.text('Check this'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose captured text for company'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fieldworks'));
    await tester.pumpAndSettle();
    expect(find.text('Check this'), findsNothing);
    await tester.tap(find.text('Save on phone'));
    await tester.pumpAndSettle();
    expect(store.records.single.fields['company'], 'Fieldworks');
  });

  testWidgets(
    'shows OCR values before saving and persists the corrected preview',
    (tester) async {
      final store = _MemoryStore();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<BadgeRecord>(
                  MaterialPageRoute(
                    builder: (_) => ReviewPage(
                      rawText:
                          'Name: Mina Roy\nCompany: Fieldwork\nEmail: mina@example.com',
                      store: store,
                    ),
                  ),
                ),
                child: const Text('Open review'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open review'));
      await tester.pumpAndSettle();

      expect(find.text('Mina Roy'), findsOneWidget);
      expect(find.text('Fieldwork'), findsOneWidget);
      expect(store.records, isEmpty);

      final company = find.widgetWithText(TextField, 'Company');
      await tester.enterText(company, 'Fieldworks');
      await tester.tap(find.text('Save on phone'));
      await tester.pumpAndSettle();

      expect(store.records.single.fields, {
        'name': 'Mina Roy',
        'company': 'Fieldworks',
        'email': 'mina@example.com',
      });
      expect(find.text('Open review'), findsOneWidget);
    },
  );
}
