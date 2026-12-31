import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite.dart'
    show ConflictAlgorithm, getDatabasesPath;
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:oma_mobile/data/local_database.dart';
import 'package:oma_mobile/main.dart' show OmaMobileAppRoot, SessionGate;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android cold startup opens and verifies the encrypted store',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: OmaMobileAppRoot()),
    );

    // Exercise the same core initialization path as the installed app. Do
    // not wait for session restoration or any network request to finish.
    for (var attempt = 0;
        attempt < 80 && find.byType(SessionGate).evaluate().isEmpty;
        attempt++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(find.text('Unable to start OmaSales.'), findsNothing);
    expect(find.byType(SessionGate), findsOneWidget);

    final database = await LocalDatabase.instance.db;
    final cipher = await database.rawQuery('PRAGMA cipher_version');
    expect(cipher, isNotEmpty);
    expect(cipher.first.values.first.toString().trim(), isNotEmpty);

    final journal = await database.rawQuery('PRAGMA journal_mode');
    expect(journal.first.values.first.toString().toLowerCase(), 'wal');

    final integrity = await database.rawQuery('PRAGMA integrity_check');
    expect(integrity, isNotEmpty);
    expect(integrity.first.values.first.toString().toLowerCase(), 'ok');

    final version = await database.rawQuery('PRAGMA user_version');
    expect((version.first.values.first as num).toInt(), 19);

    final productColumns = await database.rawQuery('PRAGMA table_info(products)');
    expect(
      productColumns.map((column) => column['name']),
      contains('barcode'),
    );

    // Verify that the opened database is writable, not merely readable.
    await database.execute(
      "INSERT OR REPLACE INTO sync_meta (key, value) "
      "VALUES ('android_startup_smoke', 'passed')",
    );
    final marker = await database.query(
      'sync_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['android_startup_smoke'],
    );
    expect(marker.single['value'], 'passed');

    // A WorkManager callback runs in a separate isolate and therefore opens
    // its own native connection to this same encrypted file. Exercise two
    // independent SQLCipher connections concurrently, as a foreground app
    // and background worker can do during startup/resume.
    const keyName = 'oma_local_database_key_v2';
    final key = await const FlutterSecureStorage().read(key: keyName);
    expect(key, isNotNull);
    expect(key, isNotEmpty);

    final secondConnection = await sqlcipher.openDatabase(
      p.join(await getDatabasesPath(), 'oma_mobile_v2.db'),
      password: key!,
      singleInstance: false,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA busy_timeout = 15000');
        await db.rawQuery('PRAGMA foreign_keys = ON');
      },
    );

    try {
      await Future.wait(List.generate(30, (index) async {
        final target = index.isEven ? database : secondConnection;
        await target.insert(
          'sync_meta',
          {'key': 'concurrent_startup_$index', 'value': 'ok'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }));

      final concurrentRows = await database.query(
        'sync_meta',
        columns: ['key'],
        where: "key LIKE 'concurrent_startup_%'",
      );
      expect(concurrentRows, hasLength(30));
      final secondIntegrity =
          await secondConnection.rawQuery('PRAGMA integrity_check');
      expect(
        secondIntegrity.first.values.first.toString().toLowerCase(),
        'ok',
      );
    } finally {
      await secondConnection.close();
    }
  });
}
