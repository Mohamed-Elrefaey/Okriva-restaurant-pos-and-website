import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/slide_model.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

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
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _pickAndUploadImage() async {
    final api = context.read<RestaurantApiService>();
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;
    setState(() => _isUploading = true);

    for (final file in result.files) {
      if (file.path == null) continue;
      final bytes = await File(file.path!).readAsBytes();
      final base64 = base64Encode(bytes);
      final maxOrder = _slides.isEmpty
          ? 0
          : _slides.map((s) => s.displayOrder).reduce((a, b) => a > b ? a : b);

      await api.createSlide(base64, displayOrder: maxOrder + 1);
    }

    await _loadSlides();
    if (mounted) setState(() => _isUploading = false);
  }

  Future<void> _toggleSlide(Slide slide) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.updateSlide(slide.id, {'isActive': !slide.isActive});
      await _loadSlides();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل التعديل: $e'), backgroundColor: Colors.red),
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
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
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
            SnackBar(content: Text('فشل الحذف: $e'), backgroundColor: Colors.red),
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
    return BranchAwareScaffold(
      bodyBuilder: (_) => _buildContent(),
    );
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
                itemBuilder: (context, index) => _buildSlideCard(_slides[index], index),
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
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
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
              child: Image.memory(
                base64Decode(slide.imageUrl),
                width: 100,
                height: 70,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 100,
                  height: 70,
                  color: Colors.grey[200],
                  child: const Icon(Icons.broken_image, color: Colors.grey),
                ),
              ),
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
}
