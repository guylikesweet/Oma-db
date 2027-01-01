import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Future<Directory>? _directoryFuture;

Future<Directory> _directory() {
  return _directoryFuture ??= () async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/product-thumbnails');
    await directory.create(recursive: true);
    return directory;
  }();
}

Future<File> _imageFile(int id) async =>
    File('${(await _directory()).path}/product-$id.jpg');

Future<File> _revisionFile(int id) async =>
    File('${(await _directory()).path}/product-$id.revision');

Future<Map<String, Object?>?> read(int productId) async {
  try {
    final image = await _imageFile(productId);
    final revision = await _revisionFile(productId);
    if (!await image.exists()) return null;
    return {
      'bytes': await image.readAsBytes(),
      'revision': await revision.exists() ? await revision.readAsString() : '',
    };
  } catch (_) {
    return null;
  }
}

Future<void> write(int productId, Uint8List bytes, String revision) async {
  final image = await _imageFile(productId);
  final revisionFile = await _revisionFile(productId);
  final temporary = File('${image.path}.tmp');
  await temporary.writeAsBytes(bytes, flush: true);
  // Rename atomically on Android/Linux so an interrupted update never leaves
  // a partially written thumbnail in place.
  await temporary.rename(image.path);
  if (revision.isNotEmpty) {
    await revisionFile.writeAsString(revision, flush: true);
  } else if (await revisionFile.exists()) {
    await revisionFile.delete();
  }
}

Future<void> delete(int productId) async {
  try {
    final image = await _imageFile(productId);
    final revision = await _revisionFile(productId);
    if (await image.exists()) await image.delete();
    if (await revision.exists()) await revision.delete();
  } catch (_) {
    // Cache cleanup must never affect the authoritative server image.
  }
}
