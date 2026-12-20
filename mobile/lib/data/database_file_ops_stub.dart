Future<bool> databaseFileExists(String path) async => false;

Future<void> renameDatabaseFile(String source, String destination) async {
  throw UnsupportedError('Database file renaming is unavailable on this platform.');
}

Future<void> deleteDatabaseFiles(String path) async {}
