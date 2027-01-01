import 'dart:io';
import 'dart:typed_data';

import 'package:arpege/models/annotation_document.dart';
import 'package:arpege/scan/raster.dart';
import 'package:arpege/services/paths.dart';
import 'package:arpege/services/pdf_export.dart';
import 'package:arpege/services/scan_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart';

void main() {
  late Directory dir;
  late FileScanRepository repository;
  final portrait = MonoImage(248, 351, Uint8List(31 * 351));
  final landscape = MonoImage(351, 248, Uint8List(44 * 248));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('arpege_scan');
    repository = FileScanRepository(locations: AppPaths.at(dir.path));
  });
  tearDown(() => dir.delete(recursive: true));

  test('writes an A4 PDF that the annotation export can read back', () async {
    final path = await repository.save('Étude', [portrait, landscape]);
    expect(p.basename(path), 'Étude.pdf');
    final copy = p.join(dir.path, 'copy.pdf');
    await PdfExporter.export(
        sourcePdfPath: path, destPath: copy, doc: AnnotationDocument());
    final pdf = PdfDocument(inputBytes: await File(copy).readAsBytes());
    addTearDown(pdf.dispose);
    expect(pdf.pages.count, 2);
    expect(pdf.pages[0].size.width, closeTo(595.3, 0.1));
    expect(pdf.pages[0].size.height, closeTo(841.9, 0.1));
    expect(pdf.pages[1].size.width, closeTo(841.9, 0.1));
  });

  test('never reuses the name of a scan or of annotations', () async {
    await repository.save('Valse', [portrait]);
    expect(p.basename(await repository.save('Valse', [portrait])),
        'Valse (2).pdf');

    final notes = File(
        p.join(dir.path, 'annotations', 'Gigue_annotations.json'));
    await notes.writeAsString('{}');
    expect(p.basename(await repository.save('Gigue', [portrait])),
        'Gigue (2).pdf');
  });

  test('turns any title into a valid file name', () async {
    expect(p.basename(await repository.save('a/b: "c"?..', [portrait])),
        'a b c.pdf');
    expect(p.basename(await repository.save('  ', [portrait])), 'Scan.pdf');
  });
}
