import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../scan/page_quad.dart';
import '../scan/scan_processor.dart';
import '../services/logger.dart';
import '../theme.dart';

/// What the user settled on for a page.
typedef ScanAdjustment = ({PageQuad quad, double darkness});

/// Corrects one page: corners on the photo, orientation and darkness, with
/// the cleaned result one tap away.
class ScanPageEditor extends StatefulWidget {
  final String photoPath;
  final PageQuad quad;
  final double darkness;
  final ScanProcessor processor;

  const ScanPageEditor({
    super.key,
    required this.photoPath,
    required this.quad,
    required this.darkness,
    this.processor = processPhoto,
  });

  @override
  State<ScanPageEditor> createState() => _ScanPageEditorState();
}

class _ScanPageEditorState extends State<ScanPageEditor> {
  late PageQuad _quad = widget.quad;
  late double _darkness = widget.darkness;
  bool _showResult = false;
  ui.Image? _photo, _result;
  String? _error;

  /// Settings the result on display was made with.
  ScanAdjustment? _resultOf;
  bool _rendering = false;

  @override
  void initState() {
    super.initState();
    _loadPhoto();
  }

  @override
  void dispose() {
    _photo?.dispose();
    _result?.dispose();
    super.dispose();
  }

  Future<void> _loadPhoto() async {
    try {
      final photo = await decodePhoto(widget.photoPath, maxWidth: 1600);
      if (!mounted) return photo.dispose();
      setState(() => _photo = photo);
    } catch (e, st) {
      logError('Could not show ${widget.photoPath}', e, st);
      if (mounted) setState(() => _error = 'Unreadable image');
    }
  }

  /// Brings the result up to date, again if the settings move meanwhile.
  Future<void> _render() async {
    if (_rendering) return;
    _rendering = true;
    setState(() => _error = null);
    try {
      while (mounted && _showResult) {
        final wanted = (quad: _quad, darkness: _darkness);
        if (wanted == _resultOf) break;
        final page = await widget.processor(widget.photoPath,
            quad: wanted.quad, darkness: wanted.darkness);
        final image = await toUiImage(page.preview);
        if (!mounted) return image.dispose();
        final old = _result;
        setState(() {
          _result = image;
          _resultOf = wanted;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      }
    } catch (e, st) {
      logError('Could not clean ${widget.photoPath}', e, st);
      if (mounted) setState(() => _error = 'Could not clean the page');
    } finally {
      _rendering = false;
      if (mounted) setState(() {});
    }
  }

  void _show(bool result) {
    setState(() => _showResult = result);
    if (result) _render();
  }

  void _rotate() {
    setState(() => _quad = _quad.rotatedClockwise());
    _show(true);
  }

  void _moveCorner(int index, Offset delta, Size size) {
    final c = _quad.corners[index];
    final moved = _quad.withCorner(
        index,
        Pt((c.x + delta.dx / size.width).clamp(0.0, 1.0),
            (c.y + delta.dy / size.height).clamp(0.0, 1.0)));
    if (moved.isConvex) setState(() => _quad = moved);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Adjust the page'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: () => Navigator.of(context)
                  .pop<ScanAdjustment>((quad: _quad, darkness: _darkness)),
              child: const Text('Apply'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: _error != null
                    ? Center(child: Text(_error!))
                    : _showResult
                        ? _resultView()
                        : _cropView(),
              ),
            ),
            _controls(),
          ],
        ),
      ),
    );
  }

  Widget _controls() {
    return Container(
      color: AppColors.mantle,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                  value: false, icon: Icon(Icons.crop), label: Text('Corners')),
              ButtonSegment(
                  value: true,
                  icon: Icon(Icons.description_outlined),
                  label: Text('Result')),
            ],
            selected: {_showResult},
            showSelectedIcon: false,
            onSelectionChanged: (s) => _show(s.first),
          ),
          IconButton(
            icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
            tooltip: 'Turn the page',
            onPressed: _rotate,
          ),
          IconButton(
            icon: const Icon(Icons.crop_free),
            tooltip: 'Use the whole photo',
            onPressed: () {
              setState(() => _quad = PageQuad.full);
              _show(false);
            },
          ),
          SizedBox(
            width: 280,
            child: Row(
              children: [
                const Tooltip(
                    message: 'Darkness of the ink',
                    child: Icon(Icons.contrast, size: 20)),
                Expanded(
                  child: Slider(
                    value: _darkness,
                    min: -1,
                    max: 1,
                    divisions: 10,
                    onChanged: (v) => setState(() => _darkness = v),
                    onChangeEnd: (_) => _show(true),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultView() {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_result != null)
          InteractiveViewer(
            maxScale: 6,
            child: RawImage(
                image: _result,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium),
          ),
        if (_rendering) const Center(child: CircularProgressIndicator()),
      ],
    );
  }

  Widget _cropView() {
    final photo = _photo;
    if (photo == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(builder: (context, constraints) {
      // The margin belongs to the stack, so that the half of a handle that
      // sticks out of the photo can be grabbed too.
      const margin = _Handle.size / 2;
      final size = applyBoxFit(
              BoxFit.contain,
              Size(photo.width.toDouble(), photo.height.toDouble()),
              constraints.deflate(const EdgeInsets.all(margin)).biggest)
          .destination;
      final corners = _quad.corners;
      return Center(
        child: SizedBox(
          width: size.width + 2 * margin,
          height: size.height + 2 * margin,
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(margin),
                  child: CustomPaint(
                    foregroundPainter: _QuadPainter(_quad),
                    child: RawImage(image: photo, fit: BoxFit.fill),
                  ),
                ),
              ),
              for (var i = 0; i < 4; i++)
                Positioned(
                  left: corners[i].x * size.width,
                  top: corners[i].y * size.height,
                  child: GestureDetector(
                    key: ValueKey('corner-$i'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => _moveCorner(i, d.delta, size),
                    child: const _Handle(),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}

/// A ring rather than a disc: the corner of the sheet stays visible inside.
class _Handle extends StatelessWidget {
  static const size = 52.0;
  const _Handle();

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.blue, width: 3),
          ),
        ),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  final PageQuad quad;
  const _QuadPainter(this.quad);

  @override
  void paint(Canvas canvas, Size size) {
    final sheet = Path()
      ..addPolygon([
        for (final c in quad.scaled(size.width, size.height)) Offset(c.x, c.y)
      ], true);
    canvas.drawPath(
        Path.combine(PathOperation.difference,
            Path()..addRect(Offset.zero & size), sheet),
        Paint()..color = const Color(0x99000000));
    canvas.drawPath(
        sheet,
        Paint()
          ..color = AppColors.blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.quad != quad;
}
