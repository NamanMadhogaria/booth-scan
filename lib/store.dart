import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'badge.dart';
import 'database_factory.dart'
    if (dart.library.js_interop) 'database_factory_web.dart';

typedef BadgeChange = ({
  String id,
  String sheetId,
  String editKey,
  int revision,
  bool deleted,
  Map<String, Object> scan,
});

class BadgeStore {
  BadgeStore(this._db);

  final Database _db;

  static Future<BadgeStore> open() async {
    final factory = badgeDatabaseFactory();
    final db = await factory.openDatabase(
      path.join(await factory.getDatabasesPath(), 'booth_scan.db'),
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute('ALTER TABLE badges ADD COLUMN sync_sheet TEXT');
            await db.execute('ALTER TABLE badges ADD COLUMN edit_key TEXT');
            await db.execute(
              'ALTER TABLE badges ADD COLUMN revision INTEGER NOT NULL DEFAULT 0',
            );
            await db.execute(
              'ALTER TABLE badges ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
            );
          }
        },
        onCreate: (db, _) => db.execute('''
        CREATE TABLE badges(
          id TEXT PRIMARY KEY,
          captured_at TEXT NOT NULL,
          fields TEXT NOT NULL,
          raw_text TEXT NOT NULL,
          synced INTEGER NOT NULL DEFAULT 0,
          sync_sheet TEXT,
          edit_key TEXT,
          revision INTEGER NOT NULL DEFAULT 0,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      '''),
      ),
    );
    return BadgeStore(db);
  }

  Future<void> add(BadgeRecord badge) async {
    await _db.insert('badges', {
      'id': badge.id,
      'captured_at': badge.capturedAt,
      'fields': jsonEncode(badge.fields),
      'raw_text': badge.rawText,
    });
  }

  Future<void> updateFields(String id, Map<String, String> fields) async {
    final updated = await _db.rawUpdate(
      'UPDATE badges SET fields = ?, revision = revision + 1, '
      'synced = CASE WHEN edit_key IS NULL THEN synced ELSE 0 END '
      'WHERE id = ? AND deleted = 0',
      [jsonEncode(fields), id],
    );
    if (updated != 1) throw StateError('Saved badge is unavailable');
  }

  Future<void> delete(String id) async {
    await _db.transaction((tx) async {
      await tx.delete(
        'badges',
        where: 'id = ? AND edit_key IS NULL',
        whereArgs: [id],
      );
      await tx.rawUpdate(
        "UPDATE badges SET deleted = 1, synced = 0, revision = revision + 1, "
        "fields = '{}', raw_text = '' WHERE id = ? AND deleted = 0",
        [id],
      );
    });
  }

  Future<BadgeChange?> nextBadgeChange(String? selectedSheet) =>
      _db.transaction((tx) async {
        final rows = await tx.query(
          'badges',
          where: selectedSheet == null
              ? 'synced = 0 AND sync_sheet IS NOT NULL'
              : 'synced = 0',
          orderBy: 'captured_at, id',
          limit: 1,
        );
        if (rows.isEmpty) return null;
        final row = rows.single;
        final id = row['id'] as String;
        var key = row['edit_key'] as String?;
        final sheetId = row['sync_sheet'] as String? ?? selectedSheet!;
        if (key == null) {
          final random = Random.secure();
          key = base64UrlEncode(
            List<int>.generate(32, (_) => random.nextInt(256)),
          ).replaceAll('=', '');
          await tx.update(
            'badges',
            {'sync_sheet': sheetId, 'edit_key': key},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        return (
          id: id,
          editKey: key,
          sheetId: sheetId,
          revision: row['revision'] as int,
          deleted: row['deleted'] == 1,
          scan: {
            'id': id,
            'capturedAt': row['captured_at'] as String,
            'fields':
                jsonDecode(row['fields'] as String) as Map<String, Object?>,
          },
        );
      });

  Future<void> confirmBadgeChange(BadgeChange change) async {
    final args = [change.id, change.revision];
    if (change.deleted) {
      await _db.delete(
        'badges',
        where: 'id = ? AND revision = ? AND deleted = 1',
        whereArgs: args,
      );
    } else {
      await _db.update(
        'badges',
        {'synced': 1},
        where: 'id = ? AND revision = ?',
        whereArgs: args,
      );
    }
  }

  Future<int> pendingCount() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery('SELECT COUNT(*) FROM badges WHERE synced = 0'),
      ) ??
      0;

  Future<List<BadgeRecord>> list({bool pendingOnly = false, int? limit}) async {
    final rows = await _db.query(
      'badges',
      where: pendingOnly ? 'deleted = 0 AND synced = 0' : 'deleted = 0',
      orderBy: pendingOnly
          ? 'captured_at ASC, id ASC'
          : 'captured_at DESC, id DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => BadgeRecord(
            id: row['id'] as String,
            capturedAt: row['captured_at'] as String,
            fields: Map<String, String>.from(
              jsonDecode(row['fields'] as String) as Map,
            ),
            rawText: row['raw_text'] as String,
            synced: row['synced'] == 1,
            editsSync: row['edit_key'] != null,
          ),
        )
        .toList();
  }

  Future<void> markSynced(Iterable<String> ids) async {
    final batch = _db.batch();
    for (final id in ids) {
      batch.update('badges', {'synced': 1}, where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }
}
