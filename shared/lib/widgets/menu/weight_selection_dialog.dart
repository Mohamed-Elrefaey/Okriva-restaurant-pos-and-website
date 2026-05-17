import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quickserve_shared/models/display_product.dart';

class WeightSelection {
  final double grams;
  final double price;

  const WeightSelection({required this.grams, required this.price});
}

class WeightSelectionDialog extends StatefulWidget {
  final DisplayProduct product;
  final double? initialWeightGrams;

  const WeightSelectionDialog({super.key, required this.product, this.initialWeightGrams});

  static Future<WeightSelection?> show(
      BuildContext context, DisplayProduct product, {double? initialWeightGrams}) {
    return showModalBottomSheet<WeightSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: WeightSelectionDialog(product: product, initialWeightGrams: initialWeightGrams),
      ),
    );
  }

  @override
  State<WeightSelectionDialog> createState() =>
      _WeightSelectionDialogState();
}

class _WeightSelectionDialogState extends State<WeightSelectionDialog> {
  late double _grams;
  late final TextEditingController _controller;

  int get _min => widget.product.minWeightGrams;
  int get _max => widget.product.maxWeightGrams;
  // Slider step: 50 g, but clamp so it divides cleanly.
  int get _step => 50;
  int get _divisions => ((_max - _min) / _step).round().clamp(1, 200);

  double get _price => widget.product.calculateWeightPrice(_grams.toInt());

  @override
  void initState() {
    super.initState();
    final initial = widget.initialWeightGrams;
    if (initial != null &&
        initial >= widget.product.minWeightGrams &&
        initial <= widget.product.maxWeightGrams) {
      _grams = initial;
    } else {
      _grams = widget.product.defaultWeightGrams.toDouble();
    }
    _controller = TextEditingController(text: _grams.toInt().toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setGrams(double value) {
    final snapped = (value / _step).round() * _step.toDouble();
    final clamped = snapped.clamp(_min.toDouble(), _max.toDouble());
    if (clamped == _grams) return;
    setState(() {
      _grams = clamped;
      _controller
        ..text = clamped.toInt().toString()
        ..selection = TextSelection.collapsed(
            offset: _controller.text.length);
    });
  }

  void _onTextChanged(String v) {
    final n = double.tryParse(v);
    if (n == null) return;
    final clamped = n.clamp(_min.toDouble(), _max.toDouble());
    setState(() => _grams = clamped);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final productName =
        isRtl ? widget.product.nameAr : widget.product.name;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Handle bar
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          Text(
            'إضافة $productName',
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'اختر الوزن',
            style: TextStyle(color: Colors.grey[600], fontSize: 14),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),

          // ── Weight input + ±50 buttons ──────────────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Decrement
              _StepButton(
                icon: Icons.remove,
                onTap: () => _setGrams(_grams - _step),
                enabled: _grams > _min,
              ),
              const SizedBox(width: 12),
              // Text input
              Expanded(
                child: TextField(
                  controller: _controller,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    suffixText: 'جرام',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onChanged: _onTextChanged,
                ),
              ),
              const SizedBox(width: 12),
              // Increment
              _StepButton(
                icon: Icons.add,
                onTap: () => _setGrams(_grams + _step),
                enabled: _grams < _max,
              ),
            ],
          ),

          const SizedBox(height: 8),

          // ── Slider ──────────────────────────────────────────────────────
          Slider(
            value: _grams.clamp(_min.toDouble(), _max.toDouble()),
            min: _min.toDouble(),
            max: _max.toDouble(),
            divisions: _divisions,
            label: '${_grams.toInt()} جرام',
            onChanged: _setGrams,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$_min جرام',
                    style: TextStyle(
                        fontSize: 11, color: Colors.grey[500])),
                Text('$_max جرام',
                    style: TextStyle(
                        fontSize: 11, color: Colors.grey[500])),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // ── Price display ───────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withAlpha(60),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.product.hasWeightPriceRange
                            ? 'السعر الإجمالي (أقل سعر)'
                            : 'السعر الإجمالي',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey[600]),
                      ),
                      Text(
                        '${_price.toStringAsFixed(0)} ج.م',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${widget.product.pricePerGram.toStringAsFixed(3)} ج.م / جرام',
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey[500]),
                    ),
                    if (widget.product.hasWeightPriceRange)
                      Text(
                        '${widget.product.pricePerKg.toStringAsFixed(0)} - ${widget.product.pricePerKgMax.toStringAsFixed(0)} ج.م / كيلو',
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey[500]),
                      )
                    else
                      Text(
                        '${widget.product.pricePerKg.toStringAsFixed(0)} ج.م / كيلو',
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey[500]),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // ── Add to cart ─────────────────────────────────────────────────
          FilledButton.icon(
            onPressed: () => Navigator.pop(
              context,
              WeightSelection(grams: _grams, price: _price),
            ),
            icon: const Icon(Icons.add_shopping_cart),
            label: Text(
              'إضافة للسلة  •  ${_price.toStringAsFixed(0)} ج.م',
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool enabled;

  const _StepButton({
    required this.icon,
    required this.onTap,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: enabled
          ? theme.colorScheme.primary
          : theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(
            icon,
            color: enabled ? Colors.white : Colors.grey[400],
            size: 22,
          ),
        ),
      ),
    );
  }
}
