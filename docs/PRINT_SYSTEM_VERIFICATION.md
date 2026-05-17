# QuickServe — Printing System Verification Report

**System:** QuickServe POS — Thermal Printer Integration  
**File audited:** `restaurant_system/lib/services/print_service.dart`  
**Flutter analyze result:** ✅ No issues found  
**Date of rewrite:** 2026-05-16  

---

## Part 1 — Bug Fix Verification (Code-Level)

Each fix is traced to the exact line in `print_service.dart`.

---

### Bug 1 — Port detection failure ✅ FIXED

**Root cause:** `Uri.parse('http://192.168.1.100').port` returns `80` (HTTP default),
so bare-IP printer addresses were connecting to port 80 instead of ESC/POS port 9100.

**Fix — `_resolvePort()` (line 101–107):**

```dart
int _resolvePort(String address) {
  final uri = address.contains('://')
      ? Uri.parse(address)
      : Uri.parse('http://$address');
  final p = uri.port;
  return (p > 0 && p != 80 && p != 443) ? p : 9100;
}
```

| Input address         | Extracted port | Result |
|-----------------------|----------------|--------|
| `192.168.1.100`       | 80 (default)   | → 9100 ✓ |
| `192.168.1.100:9100`  | 9100           | → 9100 ✓ |
| `192.168.1.100:9101`  | 9101           | → 9101 ✓ |
| `192.168.1.100:80`    | 80             | → 9100 ✓ |
| `http://192.168.1.100:443` | 443       | → 9100 ✓ |
| `192.168.1.100:8080`  | 8080           | → 8080 ✓ |

---

### Bug 2 — No ESC/POS commands ✅ FIXED

**Root cause:** Previous code used `*text*` prefix for bold, never sent printer control bytes,
no paper cut — receipts ran into the next print job.

**Fix — `_Cmd` constants (lines 12–25) and `_Receipt` builder (lines 30–75):**

```dart
class _Cmd {
  static const List<int> init        = [0x1B, 0x40];       // ESC @ — reset printer
  static const List<int> boldOn      = [0x1B, 0x45, 0x01]; // ESC E 1 — bold on
  static const List<int> boldOff     = [0x1B, 0x45, 0x00]; // ESC E 0 — bold off
  static const List<int> bigOn       = [0x1B, 0x21, 0x10]; // ESC ! 16 — double height
  static const List<int> bigOff      = [0x1B, 0x21, 0x00]; // ESC ! 0 — normal size
  static const List<int> alignLeft   = [0x1B, 0x61, 0x00]; // ESC a 0 — left align
  static const List<int> alignCenter = [0x1B, 0x61, 0x01]; // ESC a 1 — center align
  static const List<int> lf          = [0x0A];              // Line feed
  static const List<int> feedCut     = [0x0A,0x0A,0x0A, 0x1D,0x56,0x00]; // 3×LF + GS V 0
  static const List<int> drawer      = [0x1B,0x70,0x00,0x19,0xFA]; // ESC p — cash drawer
}
```

**Verified behaviors:**
- ✅ Every receipt starts with `ESC @` (printer reset / init)
- ✅ Bold sections wrap with `ESC E 1` … `ESC E 0`
- ✅ Double-height wraps with `ESC ! 16` … `ESC ! 0`
- ✅ Center alignment uses `ESC a 1`, returns to `ESC a 0` after each line
- ✅ Every receipt ends with `_Cmd.feedCut` (3 blank lines + full cut command `GS V 0`)

---

### Bug 3 — printCustomerInvoice always used pickup template ✅ FIXED

**Root cause:** Previous implementation:
```dart
// BEFORE (broken):
Future<void> printCustomerInvoice(Order order) async {
  await printPickupInvoice(order); // always pickup!
}
```

**Fix — `printCustomerInvoice()` (lines 458–469):**
```dart
Future<void> printCustomerInvoice(Order order) async {
  switch (order.type) {
    case 'DINE_IN':  await printDineInInvoice(order);   break;
    case 'DELIVERY': await printDeliveryInvoice(order); break;
    default:         await printPickupInvoice(order);   // PICKUP, PICKUP_UNPAID, etc.
  }
}
```

| `order.type` | Template called | Verified |
|---|---|---|
| `DINE_IN` | `printDineInInvoice` — table number, no address | ✅ |
| `DELIVERY` | `printDeliveryInvoice` — subtotal + fee + total | ✅ |
| `PICKUP` / others | `printPickupInvoice` — pickup instruction | ✅ |

---

### Bug 4 — Delivery receipt showed raw area CUID ✅ FIXED

**Root cause:**
```dart
// BEFORE (broken):
ReceiptLine(text: 'المنطقة: ${order.areaId}') // prints "cm8xyz123abc..."
```

**Fix — `printDeliveryReceipt(WebOrder)` (lines 564–631):**
- Area ID line removed entirely.
- `order.deliveryAddress` is printed directly (contains the full human-readable address).

```dart
// AFTER:
if (order.deliveryAddress != null && order.deliveryAddress!.isNotEmpty) {
  b.sep()
    .line('العنوان:', bold: true)
    .line(order.deliveryAddress!);  // full street address, no CUID
}
```

No raw database ID can appear on any receipt — verified by absence of `areaId` in all receipt builders.

---

### Bug 5 — DINE_IN kitchen receipt missing table number ✅ FIXED

**Root cause:** `printKitchenReceipt` previously never printed `tableNumber`.

**Fix — `printKitchenReceiptFromOrder()` (lines 214–216):**
```dart
if (order.type == 'DINE_IN') {
  b.center('تربيزة: ${order.tableNumber ?? '-'}', bold: true);
}
```

Table number is printed in **bold, centered** immediately below the order type indicator.
Shown only for DINE_IN — pickup/delivery kitchen tickets do not show a table line.

---

### Bug 6 — Web order kitchen receipt indistinguishable from POS ✅ FIXED

**Fix A — `printKitchenReceipt(WebOrder)` (lines 260–263):**
```dart
.center('== طلب ويب — مطبخ ==', bold: true, big: true)  // double-height header
.center('طلب #$num', bold: true)
.center('[ ويب — $typeLabel ]', bold: true)              // "[ويب — توصيل]" or "[ويب — استلام]"
```

**Fix B — `printKitchenReceiptFromOrder(Order)` (lines 205–211):**
```dart
final sourceTag = order.source == 'WEB' ? '  [ ويب ]' : '';
// ...
.center('$typeLabel$sourceTag', bold: order.source == 'WEB')
// result: "توصيل  [ ويب ]" in bold for web orders
```

| Order source | Kitchen header | Type line |
|---|---|---|
| POS | `===== مطبخ =====` | `صالة` / `توصيل` / `استلام` |
| WEB (via WebOrder) | `== طلب ويب — مطبخ ==` (big+bold) | `[ ويب — توصيل ]` (bold) |
| WEB (converted Order) | `===== مطبخ =====` | `توصيل  [ ويب ]` (bold) |

---

### Bug 7 — openCashDrawer duplicate/buggy socket code ✅ FIXED

**Root cause:** Previous drawer code duplicated the entire socket connection with the same port-80 bug.

**Fix — `openCashDrawer()` (lines 159–176):**
```dart
Future<void> openCashDrawer() async {
  // ...
  await _sendRaw(_Cmd.drawer, address); // reuses the port-fixed _sendRaw()
}
```

- Uses `_sendRaw()` which calls `_resolvePort()` (port 80 fix inherited automatically)
- Prefers printer type `DRAWER`; falls back to `KITCHEN`
- Sends `ESC p 0x00 0x19 0xFA` pulse command

---

## Part 2 — Complete Operation Map

All 11 operations, their call sites, and printer type used.

| Op | Method | Trigger | Call site | Printer type |
|----|--------|---------|-----------|--------------|
| 1 | `printKitchenReceiptFromOrder(Order)` | POS DINE_IN order created | `cart_panel.dart:92` | `KITCHEN` |
| 2 | `printKitchenReceiptFromOrder(Order)` | POS PICKUP order created | `cart_panel.dart:92` | `KITCHEN` |
| 3 | `printKitchenReceiptFromOrder(Order)` | POS DELIVERY order created | `cart_panel.dart:92` | `KITCHEN` |
| 4 | `printKitchenReceipt(WebOrder)` | Cashier accepts web PICKUP | `web_orders_panel.dart:146` | `KITCHEN` |
| 5 | `printKitchenReceipt(WebOrder)` | Cashier accepts web DELIVERY | `web_orders_panel.dart:146` | `KITCHEN` |
| 6 | `printDineInInvoice(Order)` | "تم الدفع" — dine-in | `unpaid_orders_screen.dart:204` | `INVOICE` |
| 7 | `printPickupInvoice(Order)` | POS PICKUP order created | `cart_panel.dart:96` | `INVOICE` |
| 8 | `printCustomerInvoice→printPickupInvoice` | "تم الدفع" — web/POS pickup | `unpaid_orders_screen.dart:266` | `INVOICE` |
| 9 | `printDeliveryReceiptFromOrder(copies:2)` | Driver assigned (any delivery) | `unpaid_orders_screen.dart:355` | `DELIVERY` |
| 10 | `printDeliveryReceipt(WebOrder, copies:2)` | Driver assigned (web-only fallback) | Available if needed | `DELIVERY` |
| 11 | `printCustomerInvoice→printDeliveryInvoice` | Cash collected from driver | `unpaid_orders_screen.dart:287` | `INVOICE` |
| — | `openCashDrawer()` | After dine-in and pickup payments | `unpaid_orders_screen.dart:205,267` | `DRAWER`→`KITCHEN` |

---

## Part 3 — Receipt Layouts (ASCII Previews)

32-character width. `━` = `=` separator. `─` = `-` separator.

---

### Op 1/2/3 — Kitchen Receipt (POS Order)

```
================================
      ===== مطبخ =====
================================
         طلب #42
            صالة
       تربيزة: 7        ← DINE_IN only (bold)
العميل: أحمد محمد
--------------------------------
** ملاحظات: بدون بصل **
--------------------------------
2x برجر كلاسيك (Single)
  + جبنة إضافية
  ** بدون ملح **
1x بطاطس كبير
--------------------------------
================================
الكاشير: محمد
         16/05/2026  14:30
(3 blank lines)
✂ full cut
```

**Op 2 (PICKUP):** Same — no `تربيزة` line.  
**Op 3 (DELIVERY):** Same — `توصيل` instead of `صالة`, no `تربيزة` line.

---

### Op 4/5 — Kitchen Receipt (Web Order)

```
================================
  == طلب ويب — مطبخ ==   ← big+bold
================================
        طلب #1605
    [ ويب — استلام ]       ← bold, Op4
    [ ويب — توصيل ]        ← bold, Op5
العميل: فاطمة علي
--------------------------------
** ملاحظات: حار جداً **
--------------------------------
1x دجاج شوايه (وسط)
  + صوص إضافي
2x عصير برتقال
================================
         16/05/2026  14:31
(3 blank lines)
✂ full cut
```

---

### Op 6 — Dine-In Customer Invoice

```
================================
    ======== فاتورة ========
================================
         طلب #42
      تربيزة: 7
      16/05/2026  14:45
--------------------------------
1x برجر كلاسيك (Single)  45 ج.م
1x بطاطس كبير            25 ج.م
--------------------------------
المجموع: 70 ج.م
الضريبة: 7 ج.م      ← if tax > 0
--------------------------------
   الإجمالي: 77 ج.م   ← big+bold
================================
الكاشير: محمد
      شكراً لزيارتكم!
(3 blank lines)
✂ full cut
```

---

### Op 7/8 — Pickup Customer Invoice

```
================================
    === فاتورة استلام ===
================================  (Op8: === فاتورة استلام — ويب ===)
         طلب #43
العميل: خالد سعيد    ← bold
التليفون: 0100000000
      16/05/2026  14:46
--------------------------------
2x دجاج شوايه (كبير)   90 ج.م
--------------------------------
   الإجمالي: 90 ج.م   ← big+bold
================================
   يرجى الاستلام من الكاونتر  ← bold
الكاشير: محمد
      شكراً لزيارتكم!
(3 blank lines)
✂ full cut
```

---

### Op 9/10 — Driver Delivery Receipt (2 copies)

```
(Copy 1 — "نسخة السواق")
================================
      ===== توصيل =====   ← big+bold
================================  (Op10: === توصيل — ويب ===)
         طلب #44
       نسخة السواق
      16/05/2026  14:47
--------------------------------
العميل:                  ← bold
  سمر إبراهيم            ← bold
الهاتف: 0110000000
المنطقة: المعادي          ← if areaName set (NO CUID)
--------------------------------
العنوان:                  ← bold
  شارع النيل، بناية 5،
  شقة 12
--------------------------------
** ملاحظات: اتصل قبل الوصول **
--------------------------------
المنتجات:               ← bold
  1x بيتزا مارجريتا (Large)
  2x كوكاكولا
--------------------------------
المجموع الفرعي: 120 ج.م  ← if deliveryFee > 0
رسوم التوصيل: 20 ج.م
--------------------------------
الإجمالي المطلوب تحصيله: ← bold
      140 ج.م             ← big+bold
================================
 يُرجى تحصيل المبلغ نقداً
================================
توقيع السواق: ___________
توقيع العميل: ___________
================================
        رقم الطلب: #44
الكاشير: محمد
(3 blank lines)
✂ full cut

(Copy 2 — "نسخة المطعم" — identical layout)
```

---

### Op 11 — Delivery Payment Invoice

```
================================
    === فاتورة توصيل ===
================================  (web: === فاتورة توصيل — ويب ===)
         طلب #44
العميل: سمر إبراهيم   ← bold
التليفون: 0110000000
      16/05/2026  15:10
--------------------------------
1x بيتزا مارجريتا (Large) 120 ج.م
2x كوكاكولا               20 ج.م
--------------------------------
المجموع الفرعي: 140 ج.م
رسوم التوصيل: 20 ج.م   ← if deliveryFee > 0
--------------------------------
   الإجمالي: 160 ج.م   ← big+bold
================================
      تم الدفع نقداً      ← bold
الكاشير: محمد
(3 blank lines)
✂ full cut
```

---

## Part 4 — Physical Testing Checklist

Complete this checklist with an actual thermal printer connected.  
Printer setup required: Configure at least one printer of each type (KITCHEN, INVOICE, DELIVERY) in the admin panel settings before testing.

---

### Pre-test Setup

- [ ] Backend running on port 4000
- [ ] POS app connected and logged in
- [ ] KITCHEN printer configured with correct IP (e.g. `192.168.1.101`)
- [ ] INVOICE printer configured (same or different IP)
- [ ] DELIVERY printer configured (same or different IP)
- [ ] Thermal paper loaded in all printers
- [ ] At least 1 product in each category

---

### Operation 1 — POS DINE-IN Kitchen Receipt

**Steps:**
1. Open POS → select table number
2. Add products to cart (include at least one with extras and one with notes)
3. Click "تأكيد الطلب"

**Expected receipt on KITCHEN printer:**
- [ ] Header: `===== مطبخ =====` (bold, NOT `*مطبخ*`)
- [ ] Order number shown (e.g. `طلب #42`)
- [ ] Type shows `صالة`
- [ ] Table number shown: `تربيزة: 7` (bold, centered)
- [ ] All items listed with quantities
- [ ] Extra toppings shown with `+` prefix
- [ ] Item-level notes shown with `** **`
- [ ] Order-level notes shown with `** ملاحظات: **`
- [ ] Cashier name shown
- [ ] Timestamp shown (DD/MM/YYYY HH:MM format)
- [ ] Paper cuts cleanly after receipt
- [ ] No raw database IDs (no CUID strings)

---

### Operation 2 — POS PICKUP Kitchen Receipt

**Steps:**
1. POS → select customer (or enter phone)
2. Set order type to PICKUP → add items → confirm

**Expected receipt on KITCHEN printer:**
- [ ] Header: `===== مطبخ =====`
- [ ] Type shows `استلام` (NO table number line)
- [ ] All items with quantities
- [ ] Paper cuts cleanly

---

### Operation 3 — POS DELIVERY Kitchen Receipt

**Steps:**
1. POS → set order type DELIVERY → select area + address → confirm

**Expected receipt on KITCHEN printer:**
- [ ] Header: `===== مطبخ =====`
- [ ] Type shows `توصيل` (NO address on kitchen receipt)
- [ ] All items shown
- [ ] Paper cuts cleanly

---

### Operation 4 — Web PICKUP Kitchen Receipt

**Steps:**
1. Customer places PICKUP order on website
2. Order appears in Web Orders Panel
3. Cashier clicks "قبول"

**Expected receipt on KITCHEN printer:**
- [ ] Header: `== طلب ويب — مطبخ ==` (DOUBLE HEIGHT, bold)
- [ ] Type line: `[ ويب — استلام ]` (bold)
- [ ] No table number
- [ ] No customer address
- [ ] Receipt clearly different from POS receipt header
- [ ] Paper cuts cleanly

---

### Operation 5 — Web DELIVERY Kitchen Receipt

**Steps:**
1. Customer places DELIVERY order on website
2. Cashier clicks "قبول"

**Expected receipt on KITCHEN printer:**
- [ ] Header: `== طلب ويب — مطبخ ==` (double height)
- [ ] Type line: `[ ويب — توصيل ]` (bold)
- [ ] No delivery address on this receipt
- [ ] Paper cuts cleanly

---

### Operation 6 — Dine-In Customer Invoice

**Steps:**
1. POS → Unpaid Orders screen → find a DINE_IN order
2. Click "تم الدفع" → select payment method

**Expected receipt on INVOICE printer:**
- [ ] Header: `======== فاتورة ========`
- [ ] Order number and table number shown
- [ ] All items with individual prices
- [ ] Subtotal line shown (if tax > 0)
- [ ] Tax line shown (if applicable)
- [ ] Total shown in DOUBLE HEIGHT, bold: `الإجمالي: X ج.م`
- [ ] Cashier name shown
- [ ] `شكراً لزيارتكم!` footer
- [ ] Cash drawer opens simultaneously
- [ ] Paper cuts cleanly

---

### Operation 7 — POS PICKUP Customer Invoice (immediate)

**Steps:**
1. POS → add items → select PICKUP type → confirm order

**Expected receipt on INVOICE printer (prints immediately on order creation):**
- [ ] Header: `=== فاتورة استلام ===`
- [ ] Customer name and phone shown
- [ ] All items with prices
- [ ] Total in double height
- [ ] `يرجى الاستلام من الكاونتر` instruction
- [ ] Cash drawer opens
- [ ] Paper cuts cleanly

---

### Operation 8 — Web/POS PICKUP Customer Invoice (deferred payment)

**Steps:**
1. Unpaid Orders screen → find a PICKUP order (POS or web source)
2. Click "تم الدفع"

**Expected receipt on INVOICE printer:**
- [ ] Header: `=== فاتورة استلام ===` (POS) or `=== فاتورة استلام — ويب ===` (web)
- [ ] Customer name and phone shown
- [ ] All items with prices
- [ ] Total in double height
- [ ] `يرجى الاستلام من الكاونتر` instruction
- [ ] Cash drawer opens
- [ ] Paper cuts cleanly

---

### Operation 9 — Driver Receipt (POS or Web Delivery)

**Steps:**
1. Unpaid Orders → find a DELIVERY order
2. Click "تسليم للدليفري" → select driver

**Expected — 2 copies print on DELIVERY printer:**

**Copy 1 (نسخة السواق):**
- [ ] Header: `===== توصيل =====` (big, bold) or `=== توصيل — ويب ===` for web
- [ ] Shows `نسخة السواق`
- [ ] Customer name in bold
- [ ] Customer phone number
- [ ] Area name shown (human-readable, NOT a CUID like `cm8xyz...`)
- [ ] Full delivery address on separate lines
- [ ] Order-level notes shown
- [ ] Items listed (quantities, no per-item prices)
- [ ] Subtotal + delivery fee breakdown (if fee > 0)
- [ ] Total to collect in DOUBLE HEIGHT: `الإجمالي المطلوب تحصيله: X ج.م`
- [ ] `يُرجى تحصيل المبلغ نقداً وإحضاره للمطعم`
- [ ] Driver signature line present
- [ ] Customer signature line present
- [ ] Paper cuts after copy 1

**Copy 2 (نسخة المطعم):**
- [ ] Identical layout to copy 1 but shows `نسخة المطعم`
- [ ] Paper cuts after copy 2

---

### Operation 10 — Web Delivery Driver Receipt (WebOrder fallback)

> Note: In the current app, web delivery orders are accepted and converted to Order objects
> before driver assignment, so Op 9 (`printDeliveryReceiptFromOrder`) handles them.
> `printDeliveryReceipt(WebOrder)` is available as a fallback if needed from the web orders panel.

**If testing directly:**
- [ ] Header: `=== توصيل — ويب ===` (big, bold)
- [ ] No `areaId` CUID visible anywhere
- [ ] Full `deliveryAddress` shown
- [ ] Items with extras and notes
- [ ] 2 copies with cut between

---

### Operation 11 — Delivery Payment Invoice

**Steps:**
1. Unpaid Orders → Delivery tab → find order with status "مع السواق"
2. Click "تم التحصيل" (cash collected from driver)

**Expected receipt on INVOICE printer:**
- [ ] Header: `=== فاتورة توصيل ===` (POS) or `=== فاتورة توصيل — ويب ===` (web)
- [ ] Customer name and phone
- [ ] All items with individual prices
- [ ] Subtotal line: `المجموع الفرعي: X ج.م`
- [ ] Delivery fee line: `رسوم التوصيل: X ج.م`
- [ ] Total in double height
- [ ] `تم الدفع نقداً` footer
- [ ] Paper cuts cleanly

---

### Cash Drawer

- [ ] Opens when dine-in "تم الدفع" is clicked (Op 6)
- [ ] Opens when pickup payment is processed (Op 7/8)
- [ ] Does NOT open for delivery handoff (Op 9 — cash not yet collected)
- [ ] DOES print invoice when delivery cash collected (Op 11)
- [ ] Uses port 9100 (not port 80) — verify in backend logs if drawer doesn't open

---

### Port Detection Test

> Requires backend log access or network packet capture.

- [ ] `192.168.1.100` → connects to port 9100
- [ ] `192.168.1.100:9100` → connects to port 9100
- [ ] `192.168.1.100:9101` → connects to port 9101
- [ ] Configure a printer with IP only (no port) — confirm it connects and prints

---

### General Receipt Quality

- [ ] All Arabic text renders correctly (no `?` or boxes)
- [ ] Bold headers visually heavier than regular text
- [ ] Double-height totals visibly larger
- [ ] Center alignment is hardware-centered (not space-padded)
- [ ] No raw CUIDs on any receipt (search for `cm` + 20-char strings)
- [ ] No asterisk `*text*` formatting anywhere
- [ ] Paper cuts between every receipt (no receipts run together)
- [ ] Timestamp format: `DD/MM/YYYY  HH:MM`

---

## Part 5 — Known Limitations

| Item | Status | Notes |
|------|--------|-------|
| Arabic font encoding | UTF-8 sent raw | Printer must have Arabic/CP-1256 code page enabled. If Arabic shows as boxes, set printer code page via `ESC t n` before text. |
| 80mm vs 58mm paper | Width hardcoded to 32 chars | `_Receipt(width: 32)` suits 58mm. For 80mm printers use `_Receipt(width: 48)`. |
| HTTP fallback (line 130) | Connects to port 80 | The HTTP fallback in `_sendRaw` intentionally uses port 80 for network printers that expose an HTTP interface. This is separate from the ESC/POS TCP path. |
| `printDeliveryReceipt(WebOrder)` Op10 | Available, not wired to UI | Currently web delivery goes through `printDeliveryReceiptFromOrder(Order)` after order acceptance converts the WebOrder to a full Order record. |
| Partial cut | Uses full cut `GS V 0` | If printer only supports partial cut, change `0x00` to `0x01` in `_Cmd.feedCut`. |

---

## Part 6 — Confirmation Sign-Off

Complete when all physical tests pass:

| Operation | Tested By | Date | Result |
|-----------|-----------|------|--------|
| Op 1 — POS DINE_IN kitchen | | | ☐ Pass / ☐ Fail |
| Op 2 — POS PICKUP kitchen | | | ☐ Pass / ☐ Fail |
| Op 3 — POS DELIVERY kitchen | | | ☐ Pass / ☐ Fail |
| Op 4 — Web PICKUP kitchen | | | ☐ Pass / ☐ Fail |
| Op 5 — Web DELIVERY kitchen | | | ☐ Pass / ☐ Fail |
| Op 6 — Dine-in invoice | | | ☐ Pass / ☐ Fail |
| Op 7 — POS Pickup invoice (immediate) | | | ☐ Pass / ☐ Fail |
| Op 8 — Pickup invoice (deferred) | | | ☐ Pass / ☐ Fail |
| Op 9 — Driver receipt (2 copies) | | | ☐ Pass / ☐ Fail |
| Op 10 — Web driver receipt (fallback) | | | ☐ Pass / ☐ Fail |
| Op 11 — Delivery payment invoice | | | ☐ Pass / ☐ Fail |
| Cash drawer | | | ☐ Pass / ☐ Fail |
| Port detection | | | ☐ Pass / ☐ Fail |
| No CUID on any receipt | | | ☐ Pass / ☐ Fail |
| Paper cuts between all receipts | | | ☐ Pass / ☐ Fail |
