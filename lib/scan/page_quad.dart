import 'dart:math' as math;

typedef Pt = math.Point<double>;

/// The four corners of a sheet in a photo, in fractions (0–1) of the photo's
/// width and height, so they hold at any decoding resolution.
///
/// The order carries the orientation: [topLeft] is where the top-left corner
/// of the finished page comes from, and turning the page only means shifting
/// the corners.
class PageQuad {
  final Pt topLeft, topRight, bottomRight, bottomLeft;

  const PageQuad(
      this.topLeft, this.topRight, this.bottomRight, this.bottomLeft);

  /// The whole photo.
  static const full =
      PageQuad(Pt(0, 0), Pt(1, 0), Pt(1, 1), Pt(0, 1));

  factory PageQuad.fromCorners(List<Pt> c) => PageQuad(c[0], c[1], c[2], c[3]);

  List<Pt> get corners => [topLeft, topRight, bottomRight, bottomLeft];

  PageQuad withCorner(int index, Pt value) => PageQuad.fromCorners(
      [for (var i = 0; i < 4; i++) i == index ? value : corners[i]]);

  /// Turns the finished page a quarter turn clockwise.
  PageQuad rotatedClockwise() =>
      PageQuad(bottomLeft, topLeft, topRight, bottomRight);

  List<Pt> scaled(num width, num height) =>
      [for (final c in corners) Pt(c.x * width, c.y * height)];

  /// False once the corners cross or line up: no page could come out of it.
  bool get isConvex {
    final c = corners;
    for (var i = 0; i < 4; i++) {
      if (cross(c[i], c[(i + 1) % 4], c[(i + 2) % 4]) <= 1e-4) return false;
    }
    return true;
  }

  /// Width / height of the real sheet, undoing the perspective (Zhang & He,
  /// "Whiteboard scanning and image enhancement"). Comparing side lengths
  /// alone would find a sheet photographed at an angle too short.
  double aspectRatio(int imageWidth, int imageHeight) {
    // The focal length cannot be recovered from the usual single-axis tilt,
    // so assume the main camera of a phone (about 27 mm equivalent).
    final f = 0.75 * math.max(imageWidth, imageHeight);
    final c = scaled(imageWidth, imageHeight);
    List<double> ray(Pt p) =>
        [(p.x - imageWidth / 2) / f, (p.y - imageHeight / 2) / f, 1];
    final m1 = ray(c[0]), m2 = ray(c[1]), m3 = ray(c[3]), m4 = ray(c[2]);
    final k2 = _dot(_cross3(m1, m4), m3) / _dot(_cross3(m2, m4), m3);
    final k3 = _dot(_cross3(m1, m4), m2) / _dot(_cross3(m3, m4), m2);
    double side(double k, List<double> m) {
      final d = [for (var i = 0; i < 3; i++) k * m[i] - m1[i]];
      return math.sqrt(_dot(d, d));
    }

    return side(k2, m2) / side(k3, m3);
  }
}

/// Twice the signed area of the triangle [a] [b] [c]; positive when they turn
/// clockwise on screen (y pointing down).
double cross(Pt a, Pt b, Pt c) =>
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

double polygonArea(List<Pt> p) {
  var sum = 0.0;
  for (var i = 0; i < p.length; i++) {
    final a = p[i], b = p[(i + 1) % p.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum.abs() / 2;
}

/// Where the lines (a, b) and (c, d) meet, or null if they are parallel.
Pt? lineIntersection(Pt a, Pt b, Pt c, Pt d) {
  final r = b - a, s = d - c;
  final den = r.x * s.y - r.y * s.x;
  if (den.abs() < 1e-9) return null;
  final t = ((c.x - a.x) * s.y - (c.y - a.y) * s.x) / den;
  return Pt(a.x + r.x * t, a.y + r.y * t);
}

/// Coefficients [a b c d e f g h] of the projective map from the unit square
/// to [q] (corners in the order of [PageQuad.corners]):
/// x = (a·u + b·v + c) / (g·u + h·v + 1), y = (d·u + e·v + f) / (same).
List<double> unitSquareToQuad(List<Pt> q) {
  final p0 = q[0], p1 = q[1], p2 = q[2], p3 = q[3];
  final dx1 = p1.x - p2.x, dx2 = p3.x - p2.x;
  final dy1 = p1.y - p2.y, dy2 = p3.y - p2.y;
  final sx = p0.x - p1.x + p2.x - p3.x, sy = p0.y - p1.y + p2.y - p3.y;
  final den = dx1 * dy2 - dx2 * dy1;
  final g = (sx * dy2 - dx2 * sy) / den;
  final h = (dx1 * sy - sx * dy1) / den;
  return [
    p1.x - p0.x + g * p1.x,
    p3.x - p0.x + h * p3.x,
    p0.x,
    p1.y - p0.y + g * p1.y,
    p3.y - p0.y + h * p3.y,
    p0.y,
    g,
    h,
  ];
}

double _dot(List<double> a, List<double> b) =>
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

List<double> _cross3(List<double> a, List<double> b) => [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0],
    ];
