import 'dart:math' as math;
import 'dart:typed_data';

import 'page_quad.dart';
import 'raster.dart';

/// Finds the sheet of paper in a photo.
///
/// Several segmentations are tried (brightness levels, then areas enclosed by
/// edges, which cope with uneven lighting). Each proposes a quadrilateral, and
/// the one whose sides best follow real edges of the photo wins.
class PageDetector {
  static const _workSize = 640;
  static const _minArea = 0.15;
  static const _minScore = 0.45;

  /// Returns null when no sheet stands out, e.g. for an image that is already
  /// cropped to the page.
  static PageQuad? detect(Uint8List rgba, int width, int height) {
    final (small, neutrality) = _shrink(rgba, width, height);
    final w = small.width, h = small.height;
    if (w < 40 || h < 40) return null;
    final radius = math.max(w, h) ~/ 70;
    final flat = close(small.pixels, w, h, radius);
    final grad = _gradient(flat, w, h);

    List<Pt>? best;
    var bestScore = _minScore;
    void consider(Uint8List mask) {
      final region = _largestRegion(mask, w, h);
      if (region == null) return;
      final quad = _quadFromHull(_convexHull(region.outline));
      if (quad == null) return;
      final score = _score(quad, region.area, flat, w, h);
      if (score > bestScore) {
        bestScore = score;
        best = quad;
      }
    }

    final mask = Uint8List(w * h);
    void tryLevels(Uint8List img, int minRange) {
      final sorted = Uint8List.fromList(img)..sort();
      final lo = sorted[sorted.length ~/ 50];
      final hi = sorted[sorted.length * 49 ~/ 50];
      if (hi - lo < minRange) return;
      for (var k = 1; k < 16; k++) {
        final t = lo + (hi - lo) * k / 16;
        for (var i = 0; i < mask.length; i++) {
          mask[i] = img[i] >= t ? 1 : 0;
        }
        consider(mask);
      }
    }

    tryLevels(flat, 12);
    tryLevels(close(neutrality, w, h, radius), 30);
    for (final t in const [6, 10, 16, 26, 40]) {
      for (var i = 0; i < mask.length; i++) {
        mask[i] = grad[i] < t ? 1 : 0;
      }
      consider(mask);
    }

    final found = best;
    if (found == null) return null;
    final refined = _refine(found, flat, w, h);
    final quad = PageQuad.fromCorners([
      for (final c in _fromTopLeft(refined))
        // Coordinates so far point at pixel centres.
        Pt(((c.x + 0.5) / w).clamp(0.0, 1.0),
            ((c.y + 0.5) / h).clamp(0.0, 1.0)),
    ]);
    return quad.isConvex ? quad : null;
  }

  /// Reduced image of the darkest channel: paper is neutral, so this pushes
  /// wood, fabric or coloured tables away from it. Comes with a map of how
  /// neutral each colour is, which a shadow falling on the sheet leaves alone.
  static (GrayImage, Uint8List) _shrink(Uint8List rgba, int width, int height) {
    final scale = math.max(1.0, math.max(width, height) / _workSize);
    final w = width ~/ scale, h = height ~/ scale;
    final out = Uint8List(w * h), neutrality = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = y * height ~/ h, y1 = math.max(y0 + 1, (y + 1) * height ~/ h);
      for (var x = 0; x < w; x++) {
        final x0 = x * width ~/ w, x1 = math.max(x0 + 1, (x + 1) * width ~/ w);
        var r = 0, g = 0, b = 0;
        for (var j = y0; j < y1; j++) {
          for (var i = x0; i < x1; i++) {
            final p = (j * width + i) * 4;
            r += rgba[p];
            g += rgba[p + 1];
            b += rgba[p + 2];
          }
        }
        final low = math.min(r, math.min(g, b));
        final high = math.max(r, math.max(g, b));
        out[y * w + x] = low ~/ ((y1 - y0) * (x1 - x0));
        neutrality[y * w + x] = high == 0 ? 255 : 255 * low ~/ high;
      }
    }
    return (GrayImage(w, h, out), neutrality);
  }

  static Uint8List _gradient(Uint8List s, int w, int h) {
    final out = Uint8List(w * h);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final gx = s[i + 1 - w] + 2 * s[i + 1] + s[i + 1 + w] -
            s[i - 1 - w] - 2 * s[i - 1] - s[i - 1 + w];
        final gy = s[i + w - 1] + 2 * s[i + w] + s[i + w + 1] -
            s[i - w - 1] - 2 * s[i - w] - s[i - w + 1];
        out[i] = math.min(255, math.sqrt(gx * gx + gy * gy) ~/ 4);
      }
    }
    return out;
  }

  /// Largest 4-connected area of [mask], with the first and last pixel of each
  /// of its rows (enough to build the convex hull).
  static ({int area, List<Pt> outline})? _largestRegion(
      Uint8List mask, int w, int h) {
    final seen = Uint8List(w * h);
    final stack = Int32List(w * h);
    ({int area, List<Pt> outline})? best;
    for (var start = 0; start < mask.length; start++) {
      if (mask[start] == 0 || seen[start] == 1) continue;
      final left = Int32List(h)..fillRange(0, h, w);
      final right = Int32List(h)..fillRange(0, h, -1);
      var top = 0, area = 0;
      stack[top++] = start;
      seen[start] = 1;
      void visit(int i) {
        if (mask[i] == 1 && seen[i] == 0) {
          seen[i] = 1;
          stack[top++] = i;
        }
      }

      while (top > 0) {
        final i = stack[--top];
        final x = i % w, y = i ~/ w;
        area++;
        if (x < left[y]) left[y] = x;
        if (x > right[y]) right[y] = x;
        if (x > 0) visit(i - 1);
        if (x < w - 1) visit(i + 1);
        if (y > 0) visit(i - w);
        if (y < h - 1) visit(i + w);
      }
      if (area < _minArea * w * h * 0.7 || area <= (best?.area ?? 0)) continue;
      best = (
        area: area,
        outline: [
          for (var y = 0; y < h; y++)
            if (right[y] >= 0) ...[
              Pt(left[y].toDouble(), y.toDouble()),
              Pt(right[y].toDouble(), y.toDouble()),
            ],
        ],
      );
    }
    return best;
  }

  /// Andrew's monotone chain, clockwise on screen.
  static List<Pt> _convexHull(List<Pt> points) {
    final p = [...points]..sort(
        (a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
    List<Pt> half(Iterable<Pt> pts) {
      final out = <Pt>[];
      for (final c in pts) {
        while (out.length >= 2 &&
            cross(out[out.length - 2], out.last, c) <= 0) {
          out.removeLast();
        }
        out.add(c);
      }
      return out..removeLast();
    }

    return [...half(p), ...half(p.reversed)];
  }

  /// Drops the edges of the hull one by one, extending their neighbours, and
  /// always the one that adds the least area. A dog-eared or rounded corner
  /// thus comes back to where the sides meet.
  static List<Pt>? _quadFromHull(List<Pt> hull) {
    final p = [...hull];
    while (p.length > 4) {
      var bestAdded = double.infinity;
      var bestEdge = -1;
      Pt? bestPoint;
      final n = p.length;
      for (var i = 0; i < n; i++) {
        final a = p[(i - 1 + n) % n], b = p[i];
        final c = p[(i + 1) % n], d = p[(i + 2) % n];
        final x = lineIntersection(a, b, d, c);
        if (x == null) continue;
        // The neighbours must meet beyond the edge, not behind it.
        if ((x - b).dot(b - a) < 0 || (x - c).dot(c - d) < 0) continue;
        final added = cross(b, x, c).abs() / 2;
        if (added < bestAdded) {
          bestAdded = added;
          bestEdge = i;
          bestPoint = x;
        }
      }
      if (bestPoint == null) return null;
      p[bestEdge] = bestPoint;
      p.removeAt((bestEdge + 1) % n);
    }
    return p.length == 4 ? p : null;
  }

  static double _score(
      List<Pt> q, int regionArea, Uint8List img, int w, int h) {
    final area = polygonArea(q);
    final fraction = area / (w * h);
    if (fraction < _minArea || fraction > 1.1) return 0;
    for (var i = 0; i < 4; i++) {
      final c = q[i];
      if (c.x < -0.08 * w || c.x > 1.08 * w) return 0;
      if (c.y < -0.08 * h || c.y > 1.08 * h) return 0;
      final a = q[(i + 3) % 4] - c, b = q[(i + 1) % 4] - c;
      final cos = a.dot(b) / (a.magnitude * b.magnitude);
      if (cos.abs() > 0.6) return 0; // corner sharper than ~53°
    }
    final fill = math.min(1.0, regionArea / area);
    if (fill < 0.7) return 0;

    // Share of each side lying on an edge, paper on the inner side.
    var support = 0.0, weakest = 1.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i], b = q[(i + 1) % 4];
      final d = b - a;
      final inX = -d.y / d.magnitude, inY = d.x / d.magnitude;
      var hits = 0.0;
      const samples = 40;
      for (var s = 0; s < samples; s++) {
        final t = 0.04 + 0.92 * s / (samples - 1);
        final x = a.x + d.x * t, y = a.y + d.y * t;
        final ox = x - 4 * inX, oy = y - 4 * inY;
        if (ox < 0 || oy < 0 || ox > w - 1 || oy > h - 1) {
          hits += 0.35; // The sheet runs out of the photo: cannot tell.
          continue;
        }
        final step = _sample(img, w, h, x + 4 * inX, y + 4 * inY) -
            _sample(img, w, h, ox, oy);
        hits += (step / 14).clamp(0.0, 1.0);
      }
      hits /= samples;
      support += hits / 4;
      weakest = math.min(weakest, hits);
    }
    // A shadow line can pass for a side: prefer larger, more regular shapes.
    double similar(int i) {
      final a = q[i].distanceTo(q[i + 1]);
      final b = q[i + 2].distanceTo(q[(i + 3) % 4]);
      return math.min(a, b) / math.max(a, b);
    }

    final shape = 0.7 + 0.15 * (similar(0) + similar(1));
    return (0.7 * support + 0.3 * weakest) *
        fill *
        shape *
        (0.7 + 0.3 * math.min(1, fraction));
  }

  /// Moves each side onto the steepest brightness change nearby, then
  /// intersects the sides again: sub-pixel corners despite the small image.
  static List<Pt> _refine(List<Pt> q, Uint8List img, int w, int h) {
    final lines = <(Pt, Pt)>[];
    for (var i = 0; i < 4; i++) {
      final a = q[i], b = q[(i + 1) % 4];
      final len = a.distanceTo(b);
      final ux = (b.x - a.x) / len, uy = (b.y - a.y) / len;
      final along = <double>[], offset = <double>[];
      for (var s = 0; s < 60; s++) {
        final t = len * (0.05 + 0.9 * s / 59);
        final x = a.x + ux * t, y = a.y + uy * t;
        var sum = 0.0, moment = 0.0, peak = 0.0;
        for (var o = -6.0; o <= 6; o += 0.5) {
          // (-uy, ux) points into the sheet.
          final ix = x - uy * (o + 1), iy = y + ux * (o + 1);
          final ox = x - uy * (o - 1), oy = y + ux * (o - 1);
          if (ox < 0 || oy < 0 || ox > w - 1 || oy > h - 1) continue;
          final g =
              _sample(img, w, h, ix, iy) - _sample(img, w, h, ox, oy);
          if (g <= 0) continue;
          peak = math.max(peak, g);
          sum += g * g;
          moment += g * g * o;
        }
        if (peak < 6) continue;
        along.add(t);
        offset.add(moment / sum);
      }
      var k = 0.0, m = 0.0;
      if (along.length >= 15) {
        var keep = List.filled(along.length, true);
        for (var pass = 0; pass < 4; pass++) {
          var n = 0, st = 0.0, so = 0.0, stt = 0.0, sto = 0.0;
          for (var j = 0; j < along.length; j++) {
            if (!keep[j]) continue;
            n++;
            st += along[j];
            so += offset[j];
            stt += along[j] * along[j];
            sto += along[j] * offset[j];
          }
          final den = n * stt - st * st;
          if (n < 8 || den.abs() < 1e-6) break;
          k = (n * sto - st * so) / den;
          m = (so - k * st) / n;
          final err = [
            for (var j = 0; j < along.length; j++)
              (offset[j] - k * along[j] - m).abs()
          ];
          final cut = math.max(0.6, 2 * ([...err]..sort())[err.length ~/ 2]);
          keep = [for (final e in err) e <= cut];
        }
      }
      Pt at(double t) {
        final o = k * t + m;
        return Pt(a.x + ux * t - uy * o, a.y + uy * t + ux * o);
      }

      lines.add((at(0), at(len)));
    }
    final out = <Pt>[];
    for (var i = 0; i < 4; i++) {
      final (a, b) = lines[(i + 3) % 4];
      final (c, d) = lines[i];
      final x = lineIntersection(a, b, c, d);
      out.add(x == null || x.distanceTo(q[i]) > 15 ? q[i] : x);
    }
    return out;
  }

  /// Clockwise corners, starting from the one nearest the top left.
  static List<Pt> _fromTopLeft(List<Pt> q) {
    var first = 0;
    for (var i = 1; i < 4; i++) {
      if (q[i].x + q[i].y < q[first].x + q[first].y) first = i;
    }
    return [for (var i = 0; i < 4; i++) q[(first + i) % 4]];
  }

  static double _sample(Uint8List img, int w, int h, double x, double y) {
    final cx = x.clamp(0.0, w - 1.001), cy = y.clamp(0.0, h - 1.001);
    final ix = cx.toInt(), iy = cy.toInt();
    final fx = cx - ix, fy = cy - iy;
    final i = iy * w + ix;
    return (img[i] * (1 - fx) + img[i + 1] * fx) * (1 - fy) +
        (img[i + w] * (1 - fx) + img[i + w + 1] * fx) * fy;
  }
}

extension on Pt {
  double dot(Pt o) => x * o.x + y * o.y;
}
