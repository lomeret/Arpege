import 'dart:io';
import 'dart:typed_data';

import 'package:arpege/scan/page_cleaner.dart';
import 'package:arpege/scan/page_detector.dart';
import 'package:arpege/scan/page_quad.dart';
import 'package:arpege/scan/raster.dart';
import 'package:arpege/scan/scan_pdf_writer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_photo.dart';

/// Share of the real ink found on the page, and share of the page's ink that
/// is real, both within a tolerance of [slack] pixels (0.4 mm).
({double recall, double precision}) compare(MonoImage page, {int slack = 5}) {
  final w = page.width, h = page.height;
  const inset = 0.004;
  bool real(int x, int y) => FakePhoto.inkAt(
      inset + (1 - 2 * inset) * (x + 0.5) / w,
      inset + (1 - 2 * inset) * (y + 0.5) / h);
  bool near(bool Function(int, int) test, int x, int y) {
    for (var j = -slack; j <= slack; j++) {
      for (var i = -slack; i <= slack; i++) {
        final a = x + i, b = y + j;
        if (a >= 0 && b >= 0 && a < w && b < h && test(a, b)) return true;
      }
    }
    return false;
  }

  var ink = 0, found = 0, black = 0, right = 0;
  for (var y = 0; y < h; y += 3) {
    for (var x = 0; x < w; x += 3) {
      if (real(x, y)) {
        ink++;
        if (near(page.isBlack, x, y)) found++;
      }
      if (page.isBlack(x, y)) {
        black++;
        if (near(real, x, y)) right++;
      }
    }
  }
  return (recall: found / ink, precision: right / black);
}

void main() {
  final scenes = <String, FakePhoto Function()>{
    'flat on a dark table': () => FakePhoto.take(),
    'tilted on wood': () =>
        FakePhoto.take(tiltX: 22, turn: 6, table: Table.wood),
    'tilted both ways with a shadow': () =>
        FakePhoto.take(tiltX: -18, tiltY: 14, turn: -8, shadow: true),
    'shadow on wood, noisy': () => FakePhoto.take(
        tiltX: 12, turn: 4, table: Table.wood, shadow: true, noise: 12),
    'pale table': () =>
        FakePhoto.take(tiltX: 10, turn: -5, table: Table.pale),
  };

  scenes.forEach((name, take) {
    test('cleans a sheet: $name', () {
      final photo = take();
      final quad =
          PageDetector.detect(photo.rgba, photo.width, photo.height);
      expect(quad, isNotNull);
      final error = photo.cornerError(quad!);
      final watch = Stopwatch()..start();
      final page =
          PageCleaner.clean(photo.rgba, photo.width, photo.height, quad);
      watch.stop();
      final match = compare(page);
      final dump = Platform.environment['SCAN_DUMP'];
      if (dump != null) {
        final id = name.replaceAll(RegExp('[^a-z]+'), '_');
        File('$dump/$id.pdf').writeAsBytesSync(ScanPdfWriter.build([page]));
        File('$dump/$id.ppm').writeAsBytesSync([
          ...'P6 ${photo.width} ${photo.height} 255\n'.codeUnits,
          for (var i = 0; i < photo.rgba.length; i++)
            if (i % 4 != 3) photo.rgba[i],
        ]);
        // ignore: avoid_print
        print('$name: corners $error, $match, ${watch.elapsedMilliseconds} ms');
      }
      expect(error, lessThan(0.005));
      expect((page.width, page.height), (2480, 3508));
      expect(match.recall, greaterThan(0.99));
      expect(match.precision, greaterThan(0.99));
    });
  });

  test('a sheet that is not A4 keeps its proportions', () {
    final photo = FakePhoto.take(tiltX: 25, turn: 3, sheetRatio: 0.80);
    final quad = PageDetector.detect(photo.rgba, photo.width, photo.height)!;
    expect(quad.aspectRatio(photo.width, photo.height), closeTo(0.80, 0.02));
  });

  test('turning the page gives a landscape sheet, four turns change nothing',
      () {
    final photo = FakePhoto.take(width: 900, height: 1200);
    final turned = photo.corners.rotatedClockwise();
    final page =
        PageCleaner.clean(photo.rgba, photo.width, photo.height, turned);
    expect((page.width, page.height), (3508, 2480));
    final back =
        turned.rotatedClockwise().rotatedClockwise().rotatedClockwise();
    expect(back.corners, photo.corners.corners);
  });

  test('finds no sheet in a photo already cropped to the page', () {
    // So close that the edges of the sheet are out of the photo.
    final photo = FakePhoto.take(width: 1200, height: 1600, distance: 0.6);
    expect(
        PageDetector.detect(photo.rgba, photo.width, photo.height), isNull);
  });

  test('a black area 13 mm high stays solid', () {
    const w = 1240, h = 1754;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 230);
    for (var y = 400; y < 480; y++) {
      for (var x = 300; x < 900; x++) {
        rgba.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, 40);
      }
    }
    final page = PageCleaner.clean(rgba, w, h, PageQuad.full);
    for (final (x, y) in [(620, 820), (1200, 880), (1780, 940)]) {
      expect(page.isBlack(x, y), isTrue, reason: '($x, $y)');
    }
    expect(page.isBlack(1200, 1200), isFalse);
  });

  test('crossed corners are rejected', () {
    expect(PageQuad.full.isConvex, isTrue);
    expect(PageQuad.full.withCorner(0, const Pt(0.9, 0.9)).isConvex, isFalse);
  });
}
