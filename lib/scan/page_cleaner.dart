import 'dart:math' as math;
import 'dart:typed_data';

import 'page_quad.dart';
import 'raster.dart';

/// Turns the photographed sheet into a clean page: straightened, resized to
/// A4 and reduced to pure black on pure white.
class PageCleaner {
  /// A4 at 300 dpi.
  static const shortSide = 2480, longSide = 3508;

  /// Sheets this close to the A4 proportions are stretched to fill the page.
  /// Others (US Letter, 9×12 in parts…) keep their shape, between margins.
  static const _a4Tolerance = 0.05;

  /// Trimmed off each side, so that no sliver of table remains.
  static const _inset = 0.004;

  /// [darkness] goes from -1 (light) to 1 (dark, recovers faint print).
  static MonoImage clean(Uint8List rgba, int width, int height, PageQuad quad,
      {double darkness = 0}) {
    final page = _straighten(rgba, width, height, quad);
    _flattenLighting(page);
    final ink = _threshold(page, darkness);
    _removeSpecks(ink, page.width, page.height);
    return _pack(ink, page.width, page.height);
  }

  static GrayImage _straighten(
      Uint8List rgba, int width, int height, PageQuad quad) {
    final ratio = quad.aspectRatio(width, height);
    final landscape = ratio > 1;
    final w = landscape ? longSide : shortSide;
    final h = landscape ? shortSide : longSide;
    final target = w / h;
    var cw = w, ch = h;
    if ((ratio / target - 1).abs() > _a4Tolerance) {
      if (ratio > target) {
        ch = (w / ratio).round();
      } else {
        cw = (h * ratio).round();
      }
    }
    final left = (w - cw) ~/ 2, top = (h - ch) ~/ 2;

    final gray = Uint8List(width * height);
    for (var i = 0, p = 0; i < gray.length; i++, p += 4) {
      gray[i] =
          (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8;
    }

    final m = unitSquareToQuad(quad.scaled(width - 1, height - 1));
    final out = Uint8List(w * h)..fillRange(0, w * h, 255);
    final maxX = width - 1.001, maxY = height - 1.001;
    for (var y = 0; y < ch; y++) {
      final v = _inset + (1 - 2 * _inset) * (y + 0.5) / ch;
      final row = (top + y) * w + left;
      for (var x = 0; x < cw; x++) {
        final u = _inset + (1 - 2 * _inset) * (x + 0.5) / cw;
        final d = m[6] * u + m[7] * v + 1;
        var sx = (m[0] * u + m[1] * v + m[2]) / d;
        var sy = (m[3] * u + m[4] * v + m[5]) / d;
        sx = sx < 0 ? 0 : (sx > maxX ? maxX : sx);
        sy = sy < 0 ? 0 : (sy > maxY ? maxY : sy);
        final ix = sx.toInt(), iy = sy.toInt();
        final fx = sx - ix, fy = sy - iy;
        final i = iy * width + ix;
        out[row + x] = ((gray[i] * (1 - fx) + gray[i + 1] * fx) * (1 - fy) +
                (gray[i + width] * (1 - fx) + gray[i + width + 1] * fx) * fy)
            .round();
      }
    }
    return GrayImage(w, h, out);
  }

  /// Divides the page by the brightness of the bare paper around each point:
  /// shadows, lamp gradients and yellowed paper all become white.
  ///
  /// The fine estimate follows the edge of a shadow closely, but takes an ink
  /// area wider than its window for dark paper. The coarse one is not fooled,
  /// and sets how dark paper can possibly be.
  static void _flattenLighting(GrayImage page) {
    const cell = 4, fineRadius = 6, coarseRadius = 30;
    const darkestShadow = 0.45;
    final w = page.width, h = page.height, px = page.pixels;
    final cw = w ~/ cell, ch = h ~/ cell;
    final cells = Uint8List(cw * ch);
    for (var y = 0; y < ch; y++) {
      for (var x = 0; x < cw; x++) {
        var sum = 0;
        for (var j = 0; j < cell; j++) {
          final row = (y * cell + j) * w + x * cell;
          for (var i = 0; i < cell; i++) {
            sum += px[row + i];
          }
        }
        cells[y * cw + x] = sum ~/ (cell * cell);
      }
    }
    final paper = close(cells, cw, ch, fineRadius);
    final coarse = close(cells, cw, ch, coarseRadius);
    for (var i = 0; i < paper.length; i++) {
      paper[i] = math.max(
          20, math.max(paper[i], (coarse[i] * darkestShadow).round()));
    }

    // Bilinear interpolation between the centres of the cells.
    final line = Float64List(cw);
    for (var y = 0; y < h; y++) {
      final gy = ((y + 0.5) / cell - 0.5).clamp(0.0, ch - 1.0);
      final y0 = gy.toInt(), y1 = math.min(ch - 1, y0 + 1);
      final fy = gy - y0;
      for (var i = 0; i < cw; i++) {
        line[i] = paper[y0 * cw + i] * (1 - fy) + paper[y1 * cw + i] * fy;
      }
      for (var x = 0; x < w; x++) {
        final gx = ((x + 0.5) / cell - 0.5).clamp(0.0, cw - 1.0);
        final x0 = gx.toInt(), x1 = math.min(cw - 1, x0 + 1);
        final fx = gx - x0;
        final v = 255 * px[y * w + x] / (line[x0] * (1 - fx) + line[x1] * fx);
        px[y * w + x] = v >= 255 ? 255 : v.toInt();
      }
    }
  }

  /// Ink is what is clearly dark, or what is darker than its surroundings:
  /// the second test keeps staff lines that the photo blurred to light gray.
  static Uint8List _threshold(GrayImage page, double darkness) {
    const radius = 14; // about the space between two staff lines
    final w = page.width, h = page.height, px = page.pixels;
    final solid = 145 + 40 * darkness;
    final faint = 212 + 22 * darkness;
    final contrast = 24 - 12 * darkness;
    final ink = Uint8List(w * h);
    final columns = Int32List(w);
    var rows = 0;
    void addRow(int y, int sign) {
      if (y < 0 || y >= h) return;
      rows += sign;
      for (var x = 0, i = y * w; x < w; x++, i++) {
        columns[x] += sign * px[i];
      }
    }

    for (var y = 0; y < radius; y++) {
      addRow(y, 1);
    }
    for (var y = 0; y < h; y++) {
      addRow(y + radius, 1);
      addRow(y - radius - 1, -1);
      var sum = 0, cols = 0;
      for (var x = 0; x < radius; x++) {
        sum += columns[x];
        cols++;
      }
      for (var x = 0; x < w; x++) {
        if (x + radius < w) {
          sum += columns[x + radius];
          cols++;
        }
        if (x - radius - 1 >= 0) {
          sum -= columns[x - radius - 1];
          cols--;
        }
        final v = px[y * w + x];
        if (v < solid || (v < faint && v < sum / (rows * cols) - contrast)) {
          ink[y * w + x] = 1;
        }
      }
    }
    return ink;
  }

  /// Erases dust (a few isolated pixels, far smaller than a staccato dot) and
  /// the dark slivers left along the cut when the sheet is slightly curled.
  static void _removeSpecks(Uint8List ink, int w, int h) {
    const minPixels = 12;
    final margin = w * 0.025;
    // Every pixel enters the list once, so the list doubles as the contents
    // of the blob being followed.
    final total = ink.fold<int>(0, (n, v) => n + v);
    final blob = Int32List(total);
    for (var start = 0; start < ink.length; start++) {
      if (ink[start] != 1) continue;
      var size = 0;
      blob[size++] = start;
      ink[start] = 2;
      var x0 = w, x1 = 0, y0 = h, y1 = 0;
      for (var k = 0; k < size; k++) {
        final i = blob[k];
        final x = i % w, y = i ~/ w;
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (y < y0) y0 = y;
        if (y > y1) y1 = y;
        for (var j = y > 0 ? y - 1 : 0; j <= y + 1 && j < h; j++) {
          for (var n = x > 0 ? x - 1 : 0; n <= x + 1 && n < w; n++) {
            final p = j * w + n;
            if (ink[p] == 1) {
              ink[p] = 2;
              blob[size++] = p;
            }
          }
        }
      }
      final sliver = (x0 <= 1 && x1 < margin) ||
          (y0 <= 1 && y1 < margin) ||
          (x1 >= w - 2 && x0 > w - margin) ||
          (y1 >= h - 2 && y0 > h - margin);
      if (size < minPixels || sliver) {
        for (var k = 0; k < size; k++) {
          ink[blob[k]] = 0;
        }
      }
    }
  }

  static MonoImage _pack(Uint8List ink, int w, int h) {
    final stride = (w + 7) >> 3;
    final bits = Uint8List(stride * h)..fillRange(0, stride * h, 255);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (ink[y * w + x] != 0) {
          bits[y * stride + (x >> 3)] &= ~(0x80 >> (x & 7));
        }
      }
    }
    return MonoImage(w, h, bits);
  }
}
