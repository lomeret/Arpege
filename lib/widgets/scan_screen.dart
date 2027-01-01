import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../scan/scan_processor.dart';
import '../services/logger.dart';
import '../services/scan_repository.dart';
import '../state/scan_controller.dart';
import '../theme.dart';
import 'dialogs.dart';
import 'scan_page_editor.dart';

/// Lets the user turn photos into a PDF; returns its path, or null if they
/// gave up.
Future<String?> showScanScreen(BuildContext context) {
  final repository = context.read<ScanRepository>();
  return Navigator.of(context).push<String>(MaterialPageRoute(
    builder: (_) => ScanScreen(repository: repository),
  ));
}

class ScanScreen extends StatefulWidget {
  final ScanRepository repository;
  final ScanProcessor processor;

  const ScanScreen({
    super.key,
    required this.repository,
    this.processor = processPhoto,
  });

  @override
  State<ScanScreen> createState() => ScanScreenState();
}

class ScanScreenState extends State<ScanScreen> {
  late final ScanController controller = ScanController(
      repository: widget.repository, processor: widget.processor);

  /// The desktop plugins have no camera.
  final bool _hasCamera = Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_hasCamera) _recoverLostPhoto();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// Android may kill the app while the camera is in front, when memory is
  /// short; the photo is then handed over the next time.
  Future<void> _recoverLostPhoto() async {
    try {
      final lost = await ImagePicker().retrieveLostData();
      final files = lost.files;
      if (mounted && files != null) {
        controller.addPhotos(files.map((f) => f.path));
      }
    } catch (e, st) {
      logError('Could not recover the last photo', e, st);
    }
  }

  Future<void> _takePhoto() async {
    try {
      final photo = await ImagePicker().pickImage(source: ImageSource.camera);
      if (mounted && photo != null) controller.addPhotos([photo.path]);
    } catch (e) {
      _toast('Could not open the camera: $e');
    }
  }

  Future<void> _importImages() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        // The gallery on Android; elsewhere, the formats that can be decoded.
        type: Platform.isAndroid ? FileType.image : FileType.custom,
        allowedExtensions: Platform.isAndroid
            ? null
            : ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
        allowMultiple: true,
        // Otherwise Android recompresses the photos at 30 % quality.
        compressionQuality: 0,
        dialogTitle: 'Choose photos of the score',
      );
      if (!mounted || result == null) return;
      controller.addPhotos(result.files.map((f) => f.path).whereType<String>());
    } catch (e) {
      _toast('Could not import the images: $e');
    }
  }

  Future<void> _save() async {
    final title = await promptText(context,
        title: 'Create the PDF', label: 'Name of the score', okLabel: 'Create');
    if (title == null || !mounted) return;
    try {
      final path = await controller.save(title);
      if (mounted) Navigator.of(context).pop(path);
    } catch (e, st) {
      logError('Could not save the scan', e, st);
      _toast('Could not create the PDF: $e');
    }
  }

  Future<void> _edit(ScanItem item) async {
    final result = await Navigator.of(context).push<ScanAdjustment>(
      MaterialPageRoute(
        builder: (_) => ScanPageEditor(
          photoPath: item.photoPath,
          quad: item.quad!,
          darkness: item.darkness,
          processor: widget.processor,
        ),
      ),
    );
    if (result == null || !mounted) return;
    controller.adjust(item, quad: result.quad, darkness: result.darkness);
  }

  Future<void> _confirmLeave() async {
    final leave = await confirm(
      context,
      title: 'Discard the scan?',
      message: 'The pages have not been turned into a PDF yet.',
      okLabel: 'Discard',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final items = controller.items;
        return PopScope<String>(
          canPop: items.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !controller.saving) _confirmLeave();
          },
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Scan a score'),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.green,
                        foregroundColor: AppColors.crust),
                    icon: const Icon(Icons.picture_as_pdf, size: 18),
                    label: const Text('Create PDF'),
                    onPressed: controller.canSave ? _save : null,
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  if (controller.saving) const LinearProgressIndicator(),
                  Expanded(
                    child: items.isEmpty ? const _Hint() : _pages(items),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        if (_hasCamera)
                          FilledButton.icon(
                            icon: const Icon(Icons.photo_camera),
                            label: const Text('Take a photo'),
                            onPressed: controller.saving ? null : _takePhoto,
                          ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text('Import images'),
                          onPressed: controller.saving ? null : _importImages,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _pages(List<ScanItem> items) {
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 240,
        childAspectRatio: 0.62,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _PageCard(
        key: ValueKey(items[i].id),
        item: items[i],
        number: i + 1,
        onTap: items[i].quad == null || controller.saving
            ? null
            : () => _edit(items[i]),
        onEarlier: i == 0 || controller.saving
            ? null
            : () => controller.move(i, i - 1),
        onLater: i == items.length - 1 || controller.saving
            ? null
            : () => controller.move(i, i + 1),
        onDelete:
            controller.saving ? null : () => controller.remove(items[i]),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.document_scanner_outlined,
                size: 64, color: AppColors.subtext),
            SizedBox(height: 16),
            Text('One photo per page',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            SizedBox(height: 8),
            Text(
              'Lay the sheet flat on a darker surface, with its four corners '
              'in the picture.\nIt is then cropped, straightened and turned '
              'into pure black and white.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.subtext),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageCard extends StatelessWidget {
  final ScanItem item;
  final int number;
  final VoidCallback? onTap, onEarlier, onLater, onDelete;

  const _PageCard({
    super.key,
    required this.item,
    required this.number,
    required this.onTap,
    required this.onEarlier,
    required this.onLater,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final note = item.error != null
        ? 'Unreadable image'
        : item.needsReview
            ? 'Edges not found: tap to adjust'
            : null;
    return Material(
      color: AppColors.surface0,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.preview != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: RawImage(
                          image: item.preview,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.medium),
                    ),
                  if (item.error != null)
                    const Icon(Icons.broken_image_outlined,
                        size: 48, color: AppColors.red),
                  if (item.busy)
                    const ColoredBox(
                      color: Color(0x66000000),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
          ),
          if (note != null)
            Container(
              width: double.infinity,
              color: item.error != null ? AppColors.red : AppColors.peach,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(note,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: AppColors.crust, fontSize: 12)),
            ),
          Row(
            children: [
              _button(Icons.chevron_left, 'Move earlier', onEarlier),
              Expanded(
                child: Text('$number',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              _button(Icons.chevron_right, 'Move later', onLater),
              _button(Icons.delete_outline, 'Remove page', onDelete),
            ],
          ),
        ],
      ),
    );
  }

  Widget _button(IconData icon, String tip, VoidCallback? onPressed) =>
      IconButton(
        icon: Icon(icon, size: 20),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: onPressed,
      );
}
