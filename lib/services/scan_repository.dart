import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../scan/raster.dart';
import '../scan/scan_pdf_writer.dart';
import 'paths.dart';

/// Where the scanned scores are kept.
abstract class ScanRepository {
  /// Writes [pages] as a PDF named after [title] and returns its path.
  Future<String> save(String title, List<MonoImage> pages);
}

class FileScanRepository implements ScanRepository {
  FileScanRepository({required AppPaths locations}) : _locations = locations;

  final AppPaths _locations;

  @override
  Future<String> save(String title, List<MonoImage> pages) async {
    if (pages.isEmpty) throw ArgumentError('No page to save');
    final file = await _freeFile(_fileName(title));
    final bytes = await Isolate.run(() => ScanPdfWriter.build(pages));
    // Written aside first: a full disk must not leave half a score behind.
    final partial = File('${file.path}.part');
    try {
      await partial.writeAsBytes(bytes, flush: true);
      await partial.rename(file.path);
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
    return file.path;
  }

  /// Never overwrites a score. Annotations are filed under the name of the
  /// PDF alone, so a name that already has some is taken as well: the scan
  /// would otherwise open covered with the notes of another score.
  Future<File> _freeFile(String name) async {
    final dir = await _locations.scansDir();
    for (var n = 1;; n++) {
      final file = File(p.join(dir.path, n == 1 ? '$name.pdf' : '$name ($n).pdf'));
      final annotations = await _locations.annotationsFileFor(file.path);
      if (!await file.exists() && !await annotations.exists()) return file;
    }
  }

  static String _fileName(String title) {
    var name = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.length > 100) name = name.substring(0, 100);
    // Windows refuses names ending with a dot.
    name = name.replaceAll(RegExp(r'[. ]+$'), '');
    return name.isEmpty ? 'Scan' : name;
  }
}
