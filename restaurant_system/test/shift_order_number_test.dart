import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

void main() {
  test('web order follows the latest POS number in the same shift', () {
    final next = nextShiftOrderSequence([
      {'simple_order_number': '#103', 'order_number': '#103'},
      {'simple_order_number': '#104', 'order_number': '#104'},
    ]);

    expect(next, 105);
    expect('*$next', '*105');
  });

  test('POS order follows a web order in the same sequence', () {
    final next = nextShiftOrderSequence([
      {'simple_order_number': '#104', 'order_number': '#104'},
      {'simple_order_number': '*105', 'order_number': 'web_uuid'},
    ]);

    expect(next, 106);
    expect('#$next', '#106');
  });

  test('cancelled and deleted rows still reserve their numbers', () {
    final next = nextShiftOrderSequence([
      {'simple_order_number': '#104', 'deleted': 0},
      {'simple_order_number': '*105', 'deleted': 1},
      {'simple_order_number': '#106', 'status': 'CANCELLED'},
    ]);

    expect(next, 107);
  });

  test('stale server identifiers do not affect the local sequence', () {
    final next = nextShiftOrderSequence([
      {'simple_order_number': '#104', 'order_number': 'ORD-20260727-9999'},
      {'simple_order_number': '', 'order_number': 'web_uuid_181'},
    ]);

    expect(next, 105);
  });

  test('SQLite lock errors are never classified as corruption', () {
    const error = 'SqliteException(5): database is locked';

    expect(OfflineDatabaseService.isDatabaseLockedError(error), isTrue);
    expect(OfflineDatabaseService.isDatabaseCorruptionError(error), isFalse);
  });

  test('actual SQLite corruption is classified for safe recovery', () {
    const error = 'SqliteException(11): database disk image is malformed';

    expect(OfflineDatabaseService.isDatabaseLockedError(error), isFalse);
    expect(OfflineDatabaseService.isDatabaseCorruptionError(error), isTrue);
  });
}
