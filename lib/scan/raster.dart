import 'dart:typed_data';

/// 8-bit grayscale image.
class GrayImage {
  final int width, height;
  final Uint8List pixels;

  GrayImage(this.width, this.height, this.pixels)
      : assert(pixels.length == width * height);
}

/// Pure black and white image: one bit per pixel, 1 = white, rows padded to a
/// whole byte. This is the exact layout of a 1-bit PDF image.
class MonoImage {
  final int width, height;
  final Uint8List bits;

  MonoImage(this.width, this.height, this.bits)
      : assert(bits.length == ((width + 7) >> 3) * height);

  int get stride => (width + 7) >> 3;

  bool isBlack(int x, int y) =>
      bits[y * stride + (x >> 3)] & (0x80 >> (x & 7)) == 0;

  /// Smooth reduced version for the screen: each pixel is the average of a
  /// [factor] × [factor] block.
  GrayImage shrink(int factor) {
    final w = width ~/ factor, h = height ~/ factor;
    final out = Uint8List(w * h);
    final area = factor * factor;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var white = 0;
        for (var j = 0; j < factor; j++) {
          final row = (y * factor + j) * stride;
          for (var i = 0; i < factor; i++) {
            final sx = x * factor + i;
            white += (bits[row + (sx >> 3)] >> (7 - (sx & 7))) & 1;
          }
        }
        out[y * w + x] = white * 255 ~/ area;
      }
    }
    return GrayImage(w, h, out);
  }
}

/// Running maximum (or minimum) over a (2·[radius] + 1)² window.
Uint8List dilate(Uint8List src, int w, int h, int radius, {bool max = true}) {
  int pick(int a, int b) => max == (a > b) ? a : b;
  final tmp = Uint8List(w * h), out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final from = x < radius ? 0 : x - radius;
      final to = x + radius >= w ? w - 1 : x + radius;
      var v = src[y * w + from];
      for (var i = from + 1; i <= to; i++) {
        v = pick(v, src[y * w + i]);
      }
      tmp[y * w + x] = v;
    }
  }
  for (var y = 0; y < h; y++) {
    final from = y < radius ? 0 : y - radius;
    final to = y + radius >= h ? h - 1 : y + radius;
    for (var x = 0; x < w; x++) {
      var v = tmp[from * w + x];
      for (var j = from + 1; j <= to; j++) {
        v = pick(v, tmp[j * w + x]);
      }
      out[y * w + x] = v;
    }
  }
  return out;
}

/// Morphological closing: wipes dark details narrower than the window (notes,
/// staves, text) while leaving the larger edges where they are.
Uint8List close(Uint8List src, int w, int h, int radius) =>
    dilate(dilate(src, w, h, radius), w, h, radius, max: false);
