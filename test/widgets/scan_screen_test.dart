import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arpege/scan/page_quad.dart';
import 'package:arpege/scan/raster.dart';
import 'package:arpege/scan/scan_processor.dart';
import 'package:arpege/services/scan_repository.dart';
import 'package:arpege/theme.dart';
import 'package:arpege/widgets/scan_page_editor.dart';
import 'package:arpege/widgets/scan_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_photo.dart' as fake;
import '../support/fake_photo.dart' show FakePhoto;

class _MemoryScans implements ScanRepository {
  String? title;
  List<MonoImage> pages = [];

  @override
  Future<String> save(String title, List<MonoImage> pages) async {
    this.title = title;
    this.pages = pages;
    return '/scans/$title.pdf';
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('arpege_scan'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Lets the real decoding and the background isolate get on with it.
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  Future<void> snapshot(WidgetTester tester, String name) async {
    final dump = Platform.environment['SCAN_DUMP'];
    if (dump == null) return;
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('$dump/$name.png'));
  }

  testWidgets('from photos to a PDF, through a manual correction',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late String sheet, blank;
    await tester.runAsync(() async {
      final photo = FakePhoto.take(
          width: 1200, height: 1600, tiltX: 15, turn: 5, table: fake.Table.wood);
      Future<String> write(String name, GrayImage? gray) async {
        final image = gray != null
            ? await toUiImage(gray)
            : await _image(photo);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${dir.path}/$name');
        await file.writeAsBytes(png!.buffer.asUint8List());
        return file.path;
      }

      sheet = await write('sheet.png', null);
      blank = await write(
          'blank.png',
          GrayImage(
              300, 400, Uint8List(300 * 400)..fillRange(0, 300 * 400, 240)));
    });

    final scans = _MemoryScans();
    String? saved;
    await tester.pumpWidget(MaterialApp(
      theme: buildArpegeTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => saved = await Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => ScanScreen(repository: scans))),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    final button = find.ancestor(
        of: find.text('Create PDF'), matching: find.bySubtype<FilledButton>());
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    final controller =
        tester.state<ScanScreenState>(find.byType(ScanScreen)).controller;
    controller.addPhotos([blank, sheet, '${dir.path}/missing.jpg']);
    await tester.pump();
    await waitFor(tester, () => controller.items.every((i) => !i.busy));
    await tester.pumpAndSettle();

    expect(find.text('Edges not found: tap to adjust'), findsOneWidget);
    expect(find.text('Unreadable image'), findsOneWidget);
    expect(controller.items[1].needsReview, isFalse);
    await snapshot(tester, 'ui_pages');
    // An unreadable photo must not silently go missing from the PDF.
    expect(controller.canSave, isFalse);
    await tester.tap(find.byTooltip('Remove page').last);
    await tester.pumpAndSettle();
    expect(controller.canSave, isTrue);

    // Put the sheet first, then drag one of its corners and turn it.
    await tester.tap(find.byTooltip('Move earlier').last);
    await tester.pumpAndSettle();
    expect(controller.items.first.photoPath, sheet);
    final before = controller.items.first.quad!;
    await tester.tap(find.byType(RawImage).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await waitFor(tester,
        () => find.byKey(const ValueKey('corner-0')).evaluate().isNotEmpty);
    await snapshot(tester, 'ui_corners');
    await tester.drag(
        find.byKey(const ValueKey('corner-0')), const Offset(30, 30));
    await tester.pump();
    await tester.tap(find.byTooltip('Turn the page'));
    await tester.pump();
    await waitFor(
        tester,
        () => find
            .descendant(
                of: find.byType(ScanPageEditor),
                matching: find.byType(InteractiveViewer))
            .evaluate()
            .isNotEmpty);
    await waitFor(
        tester,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    await snapshot(tester, 'ui_result');
    await tester.tap(find.text('Apply'));
    await tester.pump();
    await waitFor(tester, () => controller.items.every((i) => !i.busy));
    await tester.pumpAndSettle();

    final after = controller.items.first;
    // Turned clockwise: the old top-left corner is now the top-right one.
    expect(after.quad!.topRight.x, greaterThan(before.topLeft.x));
    expect(after.page!.image.width, greaterThan(after.page!.image.height));

    await tester.tap(find.text('Create PDF'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sonate');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(saved, '/scans/Sonate.pdf');
    expect(scans.pages, hasLength(2));
    expect(scans.pages.first, same(after.page!.image));
  });

  test('corners are kept as fractions of the photo', () {
    expect(PageQuad.full.scaled(200, 100)[2], const Pt(200, 100));
  });
}

Future<ui.Image> _image(FakePhoto photo) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(photo.rgba);
  final descriptor = ui.ImageDescriptor.raw(buffer,
      width: photo.width,
      height: photo.height,
      pixelFormat: ui.PixelFormat.rgba8888);
  return (await (await descriptor.instantiateCodec()).getNextFrame()).image;
}
