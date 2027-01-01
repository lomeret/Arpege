import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'page_cleaner.dart';
import 'page_detector.dart';
import 'page_quad.dart';
import 'raster.dart';

/// A cleaned page, ready for the PDF.
class ScannedPage {
  final MonoImage image;

  /// Reduced version for the screen.
  final GrayImage preview;

  /// Corners that were used.
  final PageQuad quad;

  /// False when no sheet was found: the whole photo was kept.
  final bool sheetFound;

  const ScannedPage({
    required this.image,
    required this.preview,
    required this.quad,
    required this.sheetFound,
  });
}

/// Cleans the photo at [path]. Without [quad], the sheet is looked for.
typedef ScanProcessor = Future<ScannedPage> Function(String path,
    {PageQuad? quad, double darkness});

/// Wide enough for A4 at 300 dpi; beyond that, a 50 or 100 Mpx photo would
/// only cost memory.
const _maxPhotoWidth = 4000;

/// Decodes the photo with the platform codecs, already turned upright.
Future<ui.Image> decodePhoto(String path, {int maxWidth = _maxPhotoWidth}) async {
  final buffer =
      await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) =>
        ui.TargetImageSize(width: w > maxWidth ? maxWidth : w),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<ScannedPage> processPhoto(String path,
    {PageQuad? quad, double darkness = 0}) async {
  final image = await decodePhoto(path);
  final int width = image.width, height = image.height;
  final ByteData? data;
  try {
    data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  } finally {
    image.dispose();
  }
  if (data == null) throw StateError('Could not read the pixels of $path');
  final rgba = TransferableTypedData.fromList([data.buffer.asUint8List()]);
  // Off the UI thread: this takes a second or more.
  return Isolate.run(
      () => _process(rgba, width, height, quad, darkness));
}

ScannedPage _process(TransferableTypedData data, int width, int height,
    PageQuad? quad, double darkness) {
  final rgba = data.materialize().asUint8List();
  final used = quad ?? PageDetector.detect(rgba, width, height);
  final image = PageCleaner.clean(
      rgba, width, height, used ?? PageQuad.full,
      darkness: darkness);
  return ScannedPage(
    image: image,
    preview: image.shrink(3),
    quad: used ?? PageQuad.full,
    sheetFound: used != null,
  );
}

/// Uploads a grayscale picture for display.
Future<ui.Image> toUiImage(GrayImage gray) async {
  final rgba = Uint8List(gray.width * gray.height * 4);
  for (var i = 0, p = 0; i < gray.pixels.length; i++, p += 4) {
    final v = gray.pixels[i];
    rgba[p] = v;
    rgba[p + 1] = v;
    rgba[p + 2] = v;
    rgba[p + 3] = 255;
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(buffer,
      width: gray.width,
      height: gray.height,
      pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await descriptor.instantiateCodec();
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}
