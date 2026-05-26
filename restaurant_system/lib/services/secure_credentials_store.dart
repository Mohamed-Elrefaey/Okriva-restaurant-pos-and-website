import 'dart:convert';
import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config/app_config.dart';

/// Stores hashed PIN credentials in the platform's secure keychain so
/// cashiers can log in without a server connection for up to 15 days.
///
/// Layout under SecureKeys.offlineSessions (a single JSON array):
///   [ { userId, name, username, role, restaurantId, restaurantSlug,
///       pinHash, expiresAt }, ... ]
///
/// Rules:
///   - Saved on every successful ONLINE login (any role).
///   - Verified on OFFLINE login — role returned drives routing.
///   - Entries expire after 15 days and are silently removed on next read.
///   - Logout never touches this key.
class SecureCredentialsStore {
  static const _storage = FlutterSecureStorage(
    wOptions: WindowsOptions(useBackwardCompatibility: false),
  );

  static const int _expiryDays = 15;

  // ─── Write ────────────────────────────────────────────────────────────────

  static Future<void> saveCredential({
    required String userId,
    required String name,
    required String username,
    required String role,
    required String restaurantId,
    required String restaurantSlug,
    required String pin,
  }) async {
    try {
      final pinHash = await compute(_hashPin, pin);
      final expiresAt = DateTime.now()
          .add(const Duration(days: _expiryDays))
          .millisecondsSinceEpoch;

      final entries = await _readEntries();

      // Upsert by userId + restaurantSlug
      entries.removeWhere(
        (e) => e['userId'] == userId && e['restaurantSlug'] == restaurantSlug,
      );
      entries.add({
        'userId':        userId,
        'name':          name,
        'username':      username,
        'role':          role,
        'restaurantId':  restaurantId,
        'restaurantSlug': restaurantSlug,
        'pinHash':       pinHash,
        'expiresAt':     expiresAt,
      });

      await _writeEntries(entries);
      debugPrint('SecureCredentialsStore: saved credential for $username ($role)');
    } catch (e) {
      debugPrint('SecureCredentialsStore.saveCredential error: $e');
    }
  }

  // ─── Read / Verify ────────────────────────────────────────────────────────

  /// Returns an [OfflineCredential] if a non-expired entry exists for
  /// [restaurantSlug] and the [pin] matches its stored hash; null otherwise.
  static Future<OfflineCredential?> verifyPin({
    required String pin,
    required String restaurantSlug,
  }) async {
    try {
      final now     = DateTime.now().millisecondsSinceEpoch;
      final entries = await _readEntries();

      bool dirty = false;
      final valid = <Map<String, dynamic>>[];

      for (final e in entries) {
        final exp = e['expiresAt'] as int? ?? 0;
        if (now > exp) { dirty = true; continue; }  // silently drop expired
        valid.add(e);
      }

      if (dirty) await _writeEntries(valid);  // persist pruned list

      for (final e in valid) {
        if ((e['restaurantSlug'] as String? ?? '') != restaurantSlug) continue;
        final hash = e['pinHash'] as String? ?? '';
        if (hash.isEmpty) continue;

        final match = await compute(_checkPin, _PinCheck(pin: pin, hash: hash));
        if (match) {
          return OfflineCredential(
            userId:        e['userId']        as String? ?? '',
            name:          e['name']          as String? ?? '',
            username:      e['username']      as String? ?? '',
            role:          e['role']          as String? ?? '',
            restaurantId:  e['restaurantId']  as String? ?? '',
            restaurantSlug: e['restaurantSlug'] as String? ?? '',
          );
        }
      }
      return null;
    } catch (e) {
      debugPrint('SecureCredentialsStore.verifyPin error: $e');
      return null;
    }
  }

  // ─── Internal ─────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> _readEntries() async {
    final raw = await _storage.read(key: SecureKeys.offlineSessions);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeEntries(List<Map<String, dynamic>> entries) async {
    await _storage.write(
      key:   SecureKeys.offlineSessions,
      value: jsonEncode(entries),
    );
  }

  // ─── Isolate helpers (BCrypt is CPU-intensive) ────────────────────────────

  static String _hashPin(String pin) =>
      BCrypt.hashpw(pin, BCrypt.gensalt());

  static bool _checkPin(_PinCheck args) =>
      BCrypt.checkpw(args.pin, args.hash);
}

// ─── Value objects ────────────────────────────────────────────────────────────

class OfflineCredential {
  final String userId;
  final String name;
  final String username;
  final String role;
  final String restaurantId;
  final String restaurantSlug;

  const OfflineCredential({
    required this.userId,
    required this.name,
    required this.username,
    required this.role,
    required this.restaurantId,
    required this.restaurantSlug,
  });
}

class _PinCheck {
  final String pin;
  final String hash;
  const _PinCheck({required this.pin, required this.hash});
}
