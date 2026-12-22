import 'dart:io';

Future<bool> databaseFileExists(String path) => File(path).exists();

Future<void> renameDatabaseFile(String source, String destination) async {
  const suffixes = ['', '-wal', '-shm', '-journal'];
  final existing = <String>[];
  for (final suffix in suffixes) {
    if (await File('$source$suffix').exists()) {
      if (await File('$destination$suffix').exists()) {
        throw StateError(
          'Refusing to overwrite an existing database file or sidecar.',
        );
      }
      existing.add(suffix);
    }
  }

  final moved = <String>[];
  try {
    for (final suffix in existing) {
      await File('$source$suffix').rename('$destination$suffix');
      moved.add(suffix);
    }
  } catch (_) {
    // Roll back any partial move so a failed promotion/recovery leaves the
    // original database and its WAL/journal files together.
    for (final suffix in moved.reversed) {
      try {
        await File('$destination$suffix').rename('$source$suffix');
      } catch (_) {
        // Preserve the original failure; remaining files stay at their
        // explicit destination paths for manual recovery.
      }
    }
    rethrow;
  }
}

Future<void> deleteDatabaseFiles(String path) async {
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    final file = File('$path$suffix');
    if (await file.exists()) await file.delete();
  }
}
