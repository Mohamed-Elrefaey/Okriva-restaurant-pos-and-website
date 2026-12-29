import 'dart:typed_data';

import 'package:quickserve_shared/models/order_model.dart';

class EscPosHelper {
  EscPosHelper._();

  static const _init = <int>[0x1B, 0x40];
  static const _feed1 = <int>[0x1B, 0x64, 0x01];
  static const _feed2 = <int>[0x1B, 0x64, 0x02];
  static const _feed3 = <int>[0x1B, 0x64, 0x03];
  static const _cut = <int>[0x1D, 0x56, 0x00];
  static const _setCp864 = <int>[0x1B, 0x74, 0x20];
  static const _emphOn = <int>[0x1B, 0x45, 0x01];
  static const _emphOff = <int>[0x1B, 0x45, 0x00];
  static const _alignCenter = <int>[0x1B, 0x61, 0x01];
  static const _alignRight = <int>[0x1B, 0x61, 0x02];
  static const _doubleH = <int>[0x1B, 0x21, 0x10];
  static const _doubleHW = <int>[0x1B, 0x21, 0x30];
  static const _normal = <int>[0x1B, 0x21, 0x00];

  static Uint8List _hR() {
    return Uint8List.fromList([...utf8Bytes('─' * 48), 0x0A]);
  }

  static List<int> utf8Bytes(String s) {
    final encoded = <int>[];
    final units = s.codeUnits;
    for (final c in units) {
      if (c < 0x80) {
        encoded.add(c);
      } else if (c < 0x800) {
        encoded.add(0xC0 | (c >> 6));
        encoded.add(0x80 | (c & 0x3F));
      } else {
        encoded.add(0xE0 | (c >> 12));
        encoded.add(0x80 | ((c >> 6) & 0x3F));
        encoded.add(0x80 | (c & 0x3F));
      }
    }
    return encoded;
  }

  static List<int> buildKitchenReceipt(
    Order order, {
    Map<String, String> categories = const {},
  }) {
    final bytes = <int>[
      ..._init,
      ..._setCp864,
      ..._alignCenter,
      ..._doubleHW,
      ...utf8Bytes('إيصال مطبخ'),
      0x0A,
      ..._normal,
      ..._feed1,
      ..._emphOn,
      ...utf8Bytes(_orderTypeAr(order.type)),
      0x0A,
      ..._emphOff,
      ..._hR(),
      ...utf8Bytes(
        order.simpleOrderNumber.isNotEmpty
            ? order.simpleOrderNumber
            : order.orderNumber,
      ),
      0x0A,
      ..._feed1,
      ...utf8Bytes(order.createdAt.toIso8601String()),
      0x0A,
      ..._hR(),
      // Arabic receipts read right-to-left — right-align all item lines.
      ..._alignRight,
      for (final item in order.items) ...[
        ..._emphOn,
        ...utf8Bytes('${item.quantity}x  ${item.productName}'),
        0x0A,
        ..._emphOff,
        // Category + size + weight on one line under the product name.
        if (_infoLine(item, categories) != null) ...[
          ...utf8Bytes('  ${_infoLine(item, categories)}'),
          0x0A,
        ],
        for (final ex in item.extras) ...[
          ...utf8Bytes(
            '  + ${ex.extraName}'
            '${ex.quantity > 1 ? ' ×${ex.quantity}' : ''}',
          ),
          0x0A,
        ],
        if (item.notes != null && item.notes!.isNotEmpty) ...[
          ..._emphOn,
          ...utf8Bytes('  ! ${item.notes}'),
          0x0A,
          ..._emphOff,
        ],
      ],
      ..._hR(),
      ..._emphOn,
      ...utf8Bytes('تاريخ: ${order.createdAt.toIso8601String()}'),
      0x0A,
      ..._emphOff,
      ..._feed3,
      ..._cut,
    ];
    return bytes;
  }

  static Future<List<int>> buildInvoiceReceipt(
    Order order, {
    String? restaurantName,
    List<String>? phoneNumbers,
    Map<String, String> categories = const {},
  }) async {
    final bytes = <int>[..._init, ..._setCp864];

    final isDelivery = order.type.toUpperCase() == 'DELIVERY';
    final displayNum = order.simpleOrderNumber.isNotEmpty
        ? order.simpleOrderNumber
        : order.orderNumber;

    if (restaurantName != null && restaurantName.isNotEmpty) {
      bytes.addAll([..._alignCenter, ..._doubleHW]);
      bytes.addAll(utf8Bytes(restaurantName));
      bytes.add(0x0A);
      bytes.addAll(_feed1);
    }

    if (phoneNumbers != null && phoneNumbers.isNotEmpty) {
      bytes.addAll([
        ..._alignCenter,
        ...utf8Bytes(phoneNumbers.join(' | ')),
        0x0A,
      ]);
    }

    bytes.addAll(_hR());
    bytes.addAll([..._alignCenter, ..._emphOn]);
    bytes.addAll(utf8Bytes(_invoiceTitle(order.type)));
    bytes.add(0x0A);
    bytes.addAll([..._alignCenter, ..._emphOff]);
    bytes.addAll(_hR());

    // Arabic invoice body reads right-to-left — right-align detail lines.
    bytes.addAll([..._alignRight]);
    bytes.addAll(utf8Bytes(displayNum));
    bytes.addAll([0x09, ...utf8Bytes(order.createdAt.toIso8601String()), 0x0A]);

    if (order.customerName != null &&
        order.customerName!.isNotEmpty &&
        order.customerName != 'عميل نقد' &&
        order.customerName!.toLowerCase() != 'cash customer') {
      bytes.addAll(utf8Bytes('الاسم: ${order.customerName}'));
      bytes.add(0x0A);
    }
    if (order.customerPhone.isNotEmpty && order.customerPhone != '0000000000') {
      bytes.addAll(utf8Bytes('الهاتف: ${order.customerPhone}'));
      bytes.add(0x0A);
    }
    if (isDelivery) {
      if (order.deliveryAddress != null && order.deliveryAddress!.isNotEmpty) {
        bytes.addAll(utf8Bytes('العنوان: ${order.deliveryAddress}'));
        bytes.add(0x0A);
      }
      if (order.areaName != null && order.areaName!.isNotEmpty) {
        bytes.addAll(utf8Bytes('المنطقة: ${order.areaName}'));
        bytes.add(0x0A);
      }
    }

    bytes.addAll(_hR());

    bytes.addAll([..._emphOn]);
    bytes.addAll(utf8Bytes('${'المنتج'.padRight(22)}كم سعر  الإجمالي'));
    bytes.add(0x0A);
    bytes.addAll([..._emphOff]);

    for (final item in order.items) {
      bytes.addAll(
        utf8Bytes(
          '${item.productName.padRight(20).substring(0, 20)}'
          '${item.quantity.toString().padLeft(3)}'
          '${_formatPrice(item.unitPrice).padLeft(6)}'
          '${_formatPrice(item.totalPrice).padLeft(6)}',
        ),
      );
      bytes.add(0x0A);
      // Category + size + weight on one line under the product name.
      final info = _infoLine(item, categories);
      if (info != null) {
        bytes.addAll(utf8Bytes('  $info'));
        bytes.add(0x0A);
      }
      for (final ex in item.extras) {
        bytes.addAll(
          utf8Bytes(
            '  + ${ex.extraName}'
            '${ex.quantity > 1 ? ' ×${ex.quantity}' : ''}'
            '  ${_formatPrice(ex.totalPrice)}',
          ),
        );
        bytes.add(0x0A);
      }
    }

    bytes.addAll(_hR());
    bytes.addAll(utf8Bytes('مجموع المنتجات'));
    bytes.addAll(utf8Bytes(_formatPrice(order.subtotal).padLeft(10)));
    bytes.add(0x0A);

    if (order.discount > 0) {
      final percentage = order.subtotal > 0
          ? order.discount / order.subtotal * 100
          : 0.0;
      final percentText = percentage
          .toStringAsFixed(2)
          .replaceAll(RegExp(r'\.00$'), '');
      bytes.addAll(utf8Bytes('الخصم ($percentText%)'));
      bytes.addAll(utf8Bytes('-${_formatPrice(order.discount)}'.padLeft(10)));
      bytes.add(0x0A);
    }

    if (order.deliveryFee > 0) {
      bytes.addAll(utf8Bytes('التوصيل'));
      bytes.addAll(utf8Bytes(_formatPrice(order.deliveryFee).padLeft(10)));
      bytes.add(0x0A);
    }

    bytes.addAll(_hR());
    bytes.addAll([..._emphOn, ..._doubleH]);
    bytes.addAll(utf8Bytes('الإجمالي النهائي'));
    bytes.addAll(utf8Bytes(_formatPrice(order.total).padLeft(10)));
    bytes.add(0x0A);
    bytes.addAll([..._normal]);

    bytes.addAll(_feed2);
    bytes.addAll([..._alignCenter, ..._emphOn]);
    bytes.addAll(utf8Bytes('شكراً لزيارتكم'));
    bytes.add(0x0A);
    bytes.addAll([..._normal]);
    bytes.addAll(_feed3);
    bytes.addAll(_cut);

    return bytes;
  }

  static Future<List<int>> buildTestReceipt() async {
    final bytes = <int>[
      ..._init,
      ..._setCp864,
      ..._alignCenter,
      ..._doubleHW,
      ...utf8Bytes('RestoPOS'),
      0x0A,
      ..._feed1,
      ..._normal,
      ...utf8Bytes('اختبار الطباعة'),
      0x0A,
      ..._feed1,
      ...utf8Bytes(DateTime.now().toIso8601String()),
      0x0A,
      ..._feed1,
      ..._hR(),
      ...utf8Bytes('ESC/POS native printing'),
      0x0A,
      ...utf8Bytes('الطباعة العربية'),
      0x0A,
      ..._feed3,
      ..._cut,
    ];
    return bytes;
  }

  static String _orderTypeAr(String type) {
    switch (type.toUpperCase()) {
      case 'DELIVERY':
        return 'توصيل';
      case 'DINE_IN':
        return 'صالة';
      case 'PICKUP':
      case 'PICKUP_PAID':
        return 'استلام مدفوع';
      case 'PICKUP_UNPAID':
        return 'استلام';
      default:
        return type;
    }
  }

  static String _invoiceTitle(String type) {
    switch (type.toUpperCase()) {
      case 'DELIVERY':
        return 'إيصال توصيل';
      case 'DINE_IN':
        return 'فاتورة صالة';
      case 'PICKUP_UNPAID':
        return 'فاتورة استلام';
      default:
        return 'فاتورة استلام';
    }
  }

  static String _formatPrice(double price) {
    if (price == price.truncateToDouble()) {
      return price.toInt().toString();
    }
    return price.toStringAsFixed(2);
  }

  /// «[القسم] — الحجم — الوزن» — only the parts that exist, on one line.
  static String? _infoLine(OrderItem item, Map<String, String> categories) {
    final weightText = _formatWeight(item.weightGrams);
    final parts = <String>[
      if ((categories[item.productId] ?? '').isNotEmpty)
        categories[item.productId]!,
      // Weight replaces the «Per Kg» pseudo-size when present.
      if (weightText == null &&
          item.sizeName != null &&
          item.sizeName!.trim().isNotEmpty)
        item.sizeName!.trim(),
      ?weightText,
    ];
    if (parts.isEmpty) return null;
    return parts.join(' — ');
  }

  static String? _formatWeight(double? grams) {
    if (grams == null || grams <= 0) return null;
    if (grams % 1000 == 0) return '${(grams / 1000).toInt()} كيلو';
    if (grams > 1000) {
      final kg = grams / 1000;
      return '${kg.toStringAsFixed(kg.truncateToDouble() == kg ? 0 : 2)} كيلو';
    }
    return '${grams.toInt()} جم';
  }
}
