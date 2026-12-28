import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/offer_model.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'offer_form_screen.dart';
import 'package:quickserve_shared/utils/log.dart';

class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key});

  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  List<Offer> _offers = [];
  bool _isLoading = false;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadOffers());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    final id = bp.currentBranchId;
    if (id != null && id != _lastBranchId) {
      _lastBranchId = id;
      if (_offers.isEmpty) _loadOffers();
    }
  }

  Future<void> _loadOffers() async {
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      _offers = await api.getOffers();
    } catch (e) {
      Log.w('Offers', '_loadOffers failed', e);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _toggleOffer(Offer offer) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.toggleOffer(offer.id);
      await _loadOffers();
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

  Future<void> _deleteOffer(Offer offer) async {
    final api = context.read<RestaurantApiService>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف العرض'),
        content: Text('هل أنت متأكد من حذف العرض "${offer.nameAr}"؟'),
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
        await api.deleteOffer(offer.id);
        await _loadOffers();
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

  String _dateLabel(DateTime? dt) {
    if (dt == null) return '—';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  bool _isOfferActive(Offer o) {
    if (!o.isActive) return false;
    final now = DateTime.now();
    if (o.startDate != null && o.startDate!.isAfter(now)) return false;
    if (o.endDate != null && o.endDate!.isBefore(now)) return false;
    return true;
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
        if (_isLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (_offers.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.local_offer, size: 64, color: Colors.grey[300]),
                  const SizedBox(height: 16),
                  const Text('لا توجد عروض'),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة عرض جديد'),
                    onPressed: () => _openForm(),
                  ),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadOffers,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: _buildList(),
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
            'العروض (${_offers.length})',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          FloatingActionButton.small(
            heroTag: 'add_offer',
            onPressed: () => _openForm(),
            child: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    return Column(
      children: _offers.map((offer) => _buildOfferCard(offer)).toList(),
    );
  }

  Widget _buildOfferCard(Offer offer) {
    final active = _isOfferActive(offer);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: active ? Colors.green : Colors.grey,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    offer.nameAr,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withAlpha(20),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'توفير ${offer.discountAmount.toStringAsFixed(0)} ج.م',
                    style: const TextStyle(
                      color: Colors.green,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _infoChip(
                  Icons.receipt,
                  'السعر العادي: ${offer.normalPrice.toStringAsFixed(0)} ج.م',
                ),
                _infoChip(
                  Icons.local_offer,
                  'عرض: ${offer.offerPrice.toStringAsFixed(0)} ج.م',
                ),
                if (offer.discountPercent != null)
                  _infoChip(Icons.percent, 'خصم ${offer.discountPercent}%'),
                _infoChip(
                  Icons.calendar_today,
                  '${_dateLabel(offer.startDate)} - ${_dateLabel(offer.endDate)}',
                ),
                _infoChip(Icons.inventory, '${offer.items.length} منتج'),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  icon: Icon(
                    offer.isActive
                        ? Icons.toggle_on
                        : Icons.toggle_off_outlined,
                    color: offer.isActive ? Colors.green : Colors.grey,
                  ),
                  label: Text(offer.isActive ? 'نشط' : 'غير نشط'),
                  onPressed: () => _toggleOffer(offer),
                ),
                IconButton(
                  icon: const Icon(Icons.edit, size: 18, color: Colors.blue),
                  onPressed: () => _openForm(offer: offer),
                  tooltip: 'تعديل',
                ),
                IconButton(
                  icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                  onPressed: () => _deleteOffer(offer),
                  tooltip: 'حذف',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoChip(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.grey[600]),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
      ],
    );
  }

  Future<void> _openForm({Offer? offer}) async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => OfferFormScreen(offer: offer)),
    );
    if (result == true) _loadOffers();
  }
}
