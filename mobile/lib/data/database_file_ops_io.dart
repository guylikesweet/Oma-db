import 'dart:io';

Future<bool> databaseFileExists(String path) => File(path).exists();

Future<void> renameDatabaseFile(String source, String destination) async {
  final destinationFile = File(destination);
  if (await destinationFile.exists()) {
    throw StateError('Refusing to overwrite an existing database file.');
  }
  await File(source).rename(destination);
}

Future<void> deleteDatabaseFiles(String path) async {
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    final file = File('$path$suffix');
    if (await file.exists()) await file.delete();
  }
}
