import 'dart:math' as math;
import 'dart:typed_data';

import 'package:arpege/scan/page_quad.dart';

enum Table { dark, wood, pale }

/// A made-up sheet of music "photographed" by a pinhole camera, so that tests
/// know exactly where its corners are and where its ink is.
class FakePhoto {
  final int width, height;
  final Uint8List rgba;
  final PageQuad corners;
  final double sheetRatio;

  FakePhoto._(
      this.width, this.height, this.rgba, this.corners, this.sheetRatio);

  /// [tiltX], [tiltY] and [turn] are in degrees. [shadow] casts a hard-edged
  /// shadow across the sheet.
  factory FakePhoto.take({
    int width = 2400,
    int height = 3200,
    double tiltX = 0,
    double tiltY = 0,
    double turn = 0,
    double sheetRatio = 210 / 297,
    double distance = 1.35,
    Table table = Table.dark,
    bool shadow = false,
    double noise = 4,
  }) {
    double rad(double d) => d * math.pi / 180;
    final f = 0.75 * math.max(width, height);
    Pt project(double x, double y) {
      final a = rad(turn), b = rad(tiltX), c = rad(tiltY);
      final x1 = x * math.cos(a) - y * math.sin(a);
      final y1 = x * math.sin(a) + y * math.cos(a);
      final y2 = y1 * math.cos(b), z2 = y1 * math.sin(b);
      final x3 = x1 * math.cos(c) + z2 * math.sin(c);
      final z3 = -x1 * math.sin(c) + z2 * math.cos(c) + distance * 0.75;
      return Pt(width / 2 + f * x3 / z3, height / 2 + f * y2 / z3);
    }

    final hw = sheetRatio / 2;
    final quad = [
      project(-hw, -0.5),
      project(hw, -0.5),
      project(hw, 0.5),
      project(-hw, 0.5),
    ];
    final inv = _invert([...unitSquareToQuad(quad), 1]);
    final random = math.Random(7);
    final sharp = Float32List(width * height * 3);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final d = inv[6] * x + inv[7] * y + inv[8];
        final u = (inv[0] * x + inv[1] * y + inv[2]) / d;
        final v = (inv[3] * x + inv[4] * y + inv[5]) / d;
        double r, g, b;
        if (u >= 0 && u <= 1 && v >= 0 && v <= 1) {
          final ink = inkAt(u, v);
          r = ink ? 45 : 236;
          g = ink ? 42 : 230;
          b = ink ? 40 : 214;
        } else {
          final grain = 12 * math.sin(y / 23 + math.sin(x / 310) * 4);
          (r, g, b) = switch (table) {
            Table.dark => (62 + grain, 58 + grain, 60 + grain),
            Table.wood => (176 + grain, 126 + grain, 82 + grain),
            Table.pale => (196 + grain / 4, 194 + grain / 4, 190 + grain / 4),
          };
        }
        // Lamp in the top-left corner.
        var light = 1.0 - 0.35 * (x / width * 0.6 + y / height * 0.4);
        if (shadow && x + 0.5 * y > 0.95 * width) light *= 0.6;
        final i = (y * width + x) * 3;
        sharp[i] = r * light;
        sharp[i + 1] = g * light;
        sharp[i + 2] = b * light;
      }
    }
    // Lens blur (3×3), then sensor noise.
    final rgba = Uint8List(width * height * 4)
      ..fillRange(0, width * height * 4, 255);
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final n = noise * (random.nextDouble() + random.nextDouble() - 1) * 1.6;
        for (var c = 0; c < 3; c++) {
          final i = (y * width + x) * 3 + c, up = i - width * 3;
          final down = i + width * 3;
          final v = (sharp[up - 3] + sharp[up + 3] + sharp[down - 3] +
                  sharp[down + 3] +
                  2 * (sharp[up] + sharp[down] + sharp[i - 3] + sharp[i + 3]) +
                  4 * sharp[i]) /
              16;
          rgba[(y * width + x) * 4 + c] = (v + n).clamp(0, 255).toInt();
        }
      }
    }
    return FakePhoto._(
        width,
        height,
        rgba,
        PageQuad.fromCorners(
            [for (final c in quad) Pt(c.x / width, c.y / height)]),
        sheetRatio);
  }

  /// The engraving: title bar, ten staves, bar lines, notes and beams.
  static bool inkAt(double u, double v) {
    if (v > 0.045 && v < 0.06 && u > 0.35 && u < 0.65) {
      return (u * 90).floor().isEven; // title
    }
    if (u < 0.07 || u > 0.93) return false;
    final pos = (v - 0.1) / 0.088;
    final staff = pos.floor();
    if (staff < 0 || staff > 9) return false;
    // Position in the staff, 1 = space between two lines (≈ 1.9 mm).
    final s = (pos - staff) * 0.088 * 297 / 1.9;
    final line = s.round();
    if (line >= 0 && line <= 4 && (s - line).abs() < 0.07) return true;
    final bar = (u - 0.07) / 0.215;
    if (s >= 0 && s <= 4 && (bar - bar.round()).abs() < 0.004) return true;
    final beat = ((u - 0.07) / 0.0215);
    final n = beat.floor();
    final k = (beat - n - 0.5) * 0.0215 * 210 / 1.9; // in staff spaces
    if (n % 10 == 9 || n % 10 == 4) return false;
    final note = 1 + (n * 7 + staff * 3) % 5 * 0.5;
    if (k * k / 0.36 + (s - note) * (s - note) / 0.2 < 1) return true;
    if ((k - 0.55).abs() < 0.06 && s < note && s > -1.5) return true; // stem
    if (s > -1.5 && s < -1.0 && n % 10 != 8 && n % 10 != 3) return true; // beam
    if (n % 3 == 0 && k * k + (s - 5) * (s - 5) < 0.03) return true; // staccato
    return false;
  }

  /// Distance to the farthest wrong corner, as a fraction of the photo.
  double cornerError(PageQuad found) {
    var worst = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = found.corners[i], b = corners.corners[i];
      worst = math.max(
          worst, math.max((a.x - b.x).abs(), (a.y - b.y).abs()));
    }
    return worst;
  }
}

List<double> _invert(List<double> m) {
  final c = [
    m[4] * m[8] - m[5] * m[7],
    m[2] * m[7] - m[1] * m[8],
    m[1] * m[5] - m[2] * m[4],
    m[5] * m[6] - m[3] * m[8],
    m[0] * m[8] - m[2] * m[6],
    m[2] * m[3] - m[0] * m[5],
    m[3] * m[7] - m[4] * m[6],
    m[1] * m[6] - m[0] * m[7],
    m[0] * m[4] - m[1] * m[3],
  ];
  return c;
}
