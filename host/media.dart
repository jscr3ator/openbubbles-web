import 'dart:convert';
import 'dart:io';
import 'server.dart' show WebProblem;

// Serve only recognized raster formats through the inline preview endpoint.
Future<(File, String)> imagePreview(File file) async {
  final handle = await file.open();
  late List<int> bytes;
  try {
    bytes = await handle.read(32);
  } finally {
    await handle.close();
  }
  final header = latin1.decode(bytes);
  if (header.startsWith('GIF87a') || header.startsWith('GIF89a'))
    return (file, 'image/gif');
  if (header.startsWith('\x89PNG\r\n\x1a\n')) return (file, 'image/png');
  if (header.startsWith('\xff\xd8\xff')) return (file, 'image/jpeg');
  if (header.startsWith('RIFF') && header.startsWith('WEBP', 8))
    return (file, 'image/webp');
  if (header.length >= 12 && header.substring(4, 8) == 'ftyp') {
    final brand = header.substring(8, 12);
    if (brand == 'avif' || brand == 'avis') return (file, 'image/avif');
    if (const {'heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1'}
        .contains(brand)) {
      return (
        await _conversions.putIfAbsent(
            file.path,
            () => _heifPreview(file).whenComplete(() {
                  _conversions.remove(file.path);
                })),
        'image/jpeg'
      );
    }
  }
  throw const WebProblem(415, 'Preview unavailable for this file.');
}

final _conversions = <String, Future<File>>{};
Future<File> _heifPreview(File original) async {
  final cached = File('${original.path}.preview.jpg');
  if (cached.existsSync()) return cached;
  final dir = await original.parent.createTemp('preview-');
  try {
    final output = File('${dir.path}/photo.jpg');
    final result =
        await Process.run('heif-dec', [original.absolute.path, output.path]);
    if (result.exitCode == 0) {
      // Multi-image containers may number the outputs.
      final first =
          output.existsSync() ? output : File('${dir.path}/photo-1.jpg');
      if (first.existsSync()) return await first.rename(cached.path);
    }
    throw const WebProblem(415, 'HEIF preview unavailable.');
  } on ProcessException {
    throw const WebProblem(
        415, 'Install heif-dec on the server for HEIF previews.');
  } finally {
    await dir.delete(recursive: true);
  }
}
