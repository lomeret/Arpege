import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../scan/page_quad.dart';
import '../scan/scan_processor.dart';
import '../services/logger.dart';
import '../services/scan_repository.dart';

/// One photo of the scan in progress.
class ScanItem {
  final int id;
  final String photoPath;

  /// Null until the sheet has been looked for.
  PageQuad? quad;
  double darkness = 0;
  ScannedPage? page;
  ui.Image? preview;
  Object? error;

  /// Runs still to come, this one included.
  int _pending = 0;
  bool get busy => _pending > 0;

  /// The whole photo was kept for want of anything better.
  bool get needsReview => page != null && !page!.sheetFound;

  ScanItem._(this.id, this.photoPath);
}

/// State of the scan screen: the photos, in page order, and their cleaning.
class ScanController extends ChangeNotifier {
  ScanController({
    required ScanRepository repository,
    ScanProcessor processor = processPhoto,
  })  : _repository = repository,
        _process = processor;

  final ScanRepository _repository;
  final ScanProcessor _process;
  final List<ScanItem> _items = [];
  int _nextId = 0;
  bool _disposed = false;

  /// Photos are cleaned one at a time: each takes about a hundred megabytes.
  Future<void> _queue = Future<void>.value();

  List<ScanItem> get items => List.unmodifiable(_items);

  bool _saving = false;
  bool get saving => _saving;

  bool get canSave =>
      !_saving &&
      _items.isNotEmpty &&
      _items.every((i) => !i.busy && i.page != null);

  void addPhotos(Iterable<String> paths) {
    for (final path in paths) {
      final item = ScanItem._(_nextId++, path);
      _items.add(item);
      _enqueue(item);
    }
    notifyListeners();
  }

  /// Cleans the page again with corners or a darkness chosen by hand.
  void adjust(ScanItem item, {required PageQuad quad, required double darkness}) {
    item
      ..quad = quad
      ..darkness = darkness;
    _enqueue(item);
    notifyListeners();
  }

  void remove(ScanItem item) {
    if (!_items.remove(item)) return;
    notifyListeners();
    _release(item.preview);
    item.preview = null;
  }

  /// [newIndex] is the position once the page has been taken out of the list.
  void move(int oldIndex, int newIndex) {
    _items.insert(newIndex, _items.removeAt(oldIndex));
    notifyListeners();
  }

  /// Writes the PDF and returns its path.
  Future<String> save(String title) async {
    _saving = true;
    notifyListeners();
    try {
      return await _repository
          .save(title, [for (final i in _items) i.page!.image]);
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _enqueue(ScanItem item) {
    item._pending++;
    _queue = _queue.then((_) => _run(item));
  }

  Future<void> _run(ScanItem item) async {
    bool gone() => _disposed || !_items.contains(item);
    if (gone()) return;
    try {
      final page =
          await _process(item.photoPath,
              quad: item.quad, darkness: item.darkness);
      final preview = await toUiImage(page.preview);
      if (gone()) {
        preview.dispose();
        return;
      }
      final old = item.preview;
      item
        ..page = page
        ..preview = preview
        ..error = null;
      // Corners set by hand in the meantime belong to the next run.
      item.quad ??= page.quad;
      _release(old);
    } catch (e, st) {
      logError('Could not scan ${item.photoPath}', e, st);
      if (gone()) return;
      item.error = e;
    }
    item._pending--;
    notifyListeners();
  }

  /// Disposes a picture after the next frame, once nothing paints it.
  void _release(ui.Image? image) {
    if (image == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  @override
  void dispose() {
    _disposed = true;
    for (final item in _items) {
      item.preview?.dispose();
    }
    super.dispose();
  }
}
