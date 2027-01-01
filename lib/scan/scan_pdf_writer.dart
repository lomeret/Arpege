import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'raster.dart';

/// Writes scanned pages as an A4 PDF.
///
/// The PDF is written by hand because the 1-bit images can be stored as they
/// are: a page weighs some tens of kilobytes, without any JPEG blur.
class ScanPdfWriter {
  static const _a4Short = 595.276, _a4Long = 841.89;

  static Uint8List build(List<MonoImage> pages) {
    final out = BytesBuilder(copy: false);
    final offsets = <int>[];
    void text(String s) => out.add(latin1.encode(s));
    void object(String dict, [List<int>? stream]) {
      offsets.add(out.length);
      text('${offsets.length} 0 obj\n$dict\n');
      if (stream != null) {
        text('stream\n');
        out.add(stream);
        text('\nendstream\n');
      }
      text('endobj\n');
    }

    text('%PDF-1.4\n');
    out.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]); // marks it as binary
    object('<< /Type /Catalog /Pages 2 0 R >>');
    final kids = [
      for (var i = 0; i < pages.length; i++) '${3 + 3 * i} 0 R'
    ].join(' ');
    object('<< /Type /Pages /Count ${pages.length} /Kids [$kids] >>');
    for (final page in pages) {
      final landscape = page.width > page.height;
      final w = landscape ? _a4Long : _a4Short;
      final h = landscape ? _a4Short : _a4Long;
      final id = offsets.length + 1;
      object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] '
          '/Resources << /XObject << /Im0 ${id + 2} 0 R >> >> '
          '/Contents ${id + 1} 0 R >>');
      final content = latin1.encode('q $w 0 0 $h 0 0 cm /Im0 Do Q');
      object('<< /Length ${content.length} >>', content);
      final data = ZLibEncoder(level: 9).convert(page.bits);
      object(
          '<< /Type /XObject /Subtype /Image /Width ${page.width} '
          '/Height ${page.height} /ColorSpace /DeviceGray '
          '/BitsPerComponent 1 /Filter /FlateDecode '
          '/Length ${data.length} >>',
          data);
    }

    final xref = out.length;
    text('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
    for (final o in offsets) {
      text('${o.toString().padLeft(10, '0')} 00000 n \n');
    }
    text('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\n'
        'startxref\n$xref\n%%EOF\n');
    return out.takeBytes();
  }
}
