import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/slide_model.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class SlidesScreen extends StatefulWidget {
  const SlidesScreen({super.key});

  @override
  State<SlidesScreen> createState() => _SlidesScreenState();
}

class _SlidesScreenState extends State<SlidesScreen> {
  List<Slide> _slides = [];
  bool _isLoading = false;
  bool _isUploading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSlides());
  }

  Future<void> _loadSlides() async {
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      _slides = await api.getSlides();
    } catch (e) {
      Log.w('Slides', '_loadSlides failed', e);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _pickAndUploadImage() async {
    final api = context.read<RestaurantApiService>();
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    setState(() => _isUploading = true);

    for (final file in result.files) {
      final filePath = file.path;
      final bytes =
          file.bytes ??
          (filePath != null ? await File(filePath).readAsBytes() : null);
      if (bytes == null) continue;

      final url = await _uploadImage(bytes, file.name);
      if (url == null) continue;

      final maxOrder = _slides.isEmpty
          ? 0
          : _slides.map((s) => s.displayOrder).reduce((a, b) => a > b ? a : b);
      await api.createSlide(url, displayOrder: maxOrder + 1);
      // Keep displayOrder correct across multiple files in this same batch.
      _slides = await api.getSlides();
    }

    await _loadSlides();
    if (mounted) setState(() => _isUploading = false);
  }

  /// Uploads raw image bytes to the shared /api/uploads/image endpoint
  /// (same one used by product/offer images) and returns the resulting URL.
  Future<String?> _uploadImage(Uint8List bytes, String filename) async {
    try {
      final uri = Uri.parse('${UrlHelper.getBaseUrl()}/api/uploads/image');
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(context.read<RestaurantApiService>().uploadHeaders)
        ..files.add(
          http.MultipartFile.fromBytes(
            'image',
            bytes,
            filename: filename,
            contentType: MediaType.parse(_mimeFromFilename(filename)),
          ),
        );
      final streamed = await request.send().timeout(
        const Duration(seconds: 30),
      );
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200 || streamed.statusCode == 201) {
        final data = jsonDecode(body) as Map<String, dynamic>;
        final url = data['url'] as String? ?? '';
        return url.isNotEmpty ? url : null;
      }
    } catch (e) {
      Log.w('Slides', '_uploadImage failed', e);
    }
    return null;
  }

  String _mimeFromFilename(String filename) {
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      default:
        return 'image/jpeg';
    }
  }

  Future<void> _toggleSlide(Slide slide) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.updateSlide(slide.id, {'isActive': !slide.isActive});
      await _loadSlides();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل التعديل: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _deleteSlide(Slide slide) async {
    final api = context.read<RestaurantApiService>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الصورة'),
        content: const Text('هل أنت متأكد من حذف هذه الصورة؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await api.deleteSlide(slide.id);
        await _loadSlides();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('فشل الحذف: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  Future<void> _moveSlide(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex--;
    final slide = _slides.removeAt(oldIndex);
    _slides.insert(newIndex, slide);
    for (int i = 0; i < _slides.length; i++) {
      _slides[i] = Slide(
        id: _slides[i].id,
        imageUrl: _slides[i].imageUrl,
        displayOrder: i + 1,
        isActive: _slides[i].isActive,
      );
    }
    final api = context.read<RestaurantApiService>();
    for (final s in _slides) {
      await api.updateSlide(s.id, {'displayOrder': s.displayOrder});
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (_) => _buildContent());
  }

  Widget _buildContent() {
    return Column(
      children: [
        _buildToolbar(),
        const Divider(height: 1),
        if (_isLoading || _isUploading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (_slides.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.image, size: 64, color: Colors.grey[300]),
                  const SizedBox(height: 16),
                  const Text('لا توجد صور'),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.add_photo_alternate),
                    label: const Text('إضافة صور'),
                    onPressed: _pickAndUploadImage,
                  ),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadSlides,
              child: ReorderableListView.builder(
                onReorderItem: _moveSlide,
                itemCount: _slides.length,
                itemBuilder: (context, index) =>
                    _buildSlideCard(_slides[index], index),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildToolbar() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: Row(
        children: [
          Text(
            'إدارة الصور (${_slides.length})',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          FloatingActionButton.small(
            heroTag: 'add_slides',
            onPressed: _pickAndUploadImage,
            child: const Icon(Icons.add_photo_alternate),
          ),
        ],
      ),
    );
  }

  Widget _buildSlideCard(Slide slide, int index) {
    return Card(
      key: ValueKey(slide.id),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: const Icon(Icons.drag_handle, color: Colors.grey),
            ),
            const SizedBox(width: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: _buildThumbnail(slide.imageUrl),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ترتيب: ${slide.displayOrder}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    slide.isActive ? 'نشط' : 'غير نشط',
                    style: TextStyle(
                      fontSize: 13,
                      color: slide.isActive ? Colors.green : Colors.grey,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: slide.isActive,
              onChanged: (_) => _toggleSlide(slide),
              activeThumbColor: Colors.green,
            ),
            IconButton(
              icon: const Icon(Icons.delete, size: 18, color: Colors.red),
              onPressed: () => _deleteSlide(slide),
              tooltip: 'حذف',
            ),
          ],
        ),
      ),
    );
  }

  /// Slides now store a real URL (`/api/uploads/image`), but any row not
  /// yet touched by the server's one-time base64→file migration still holds
  /// the raw base64 string — fall back to decoding it directly so the admin
  /// screen never shows a broken thumbnail mid-migration.
  Widget _buildThumbnail(String imageUrl) {
    const placeholder = SizedBox(
      width: 100,
      height: 70,
      child: ColoredBox(
        color: Color(0xFFEEEEEE),
        child: Icon(Icons.broken_image, color: Colors.grey),
      ),
    );
    if (imageUrl.startsWith('http')) {
      return Image.network(
        UrlHelper.toLocalImageUrl(imageUrl),
        width: 100,
        height: 70,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder,
      );
    }
    try {
      return Image.memory(
        base64Decode(imageUrl),
        width: 100,
        height: 70,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder,
      );
    } catch (_) {
      return placeholder;
    }
  }
}
