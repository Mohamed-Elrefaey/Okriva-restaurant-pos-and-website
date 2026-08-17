import 'dart:convert';
import 'dart:io';
import 'package:bcrypt/bcrypt.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import 'package:quickserve_shared/utils/log.dart';

/// Stores hashed PIN credentials in an AES-encrypted file in the app's
/// private data directory so cashiers and admins can log in offline for
/// up to 15 days after their last successful online login.
///
/// File: &lt;appDataDir&gt;/offline_sessions_v1.enc
/// Format: AES-256-CBC encrypted JSON array, each element:
///   { userId, name, username, role, restaurantId, restaurantSlug,
///     pinHash (BCrypt), expiresAt (ms epoch) }
///
/// Logout never touches this file — credentials survive logout.
class SecureCredentialsStore {
  static const int _expiryDays = 15;

  // AES key derived from a fixed app secret + storage key name.
  // The real security comes from BCrypt — AES just prevents casual reading.
  static final _key = enc.Key.fromUtf8(
    _pad32('QS-offline-${SecureKeys.offlineSessions}'),
  );
  static final _iv = enc.IV.fromUtf8('QS-IV-16bytes!!!');
  static final _encrypter = enc.Encrypter(enc.AES(_key, mode: enc.AESMode.cbc));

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

      entries.removeWhere(
        (e) => e['userId'] == userId && e['restaurantSlug'] == restaurantSlug,
      );
      entries.add({
        'userId':         userId,
        'name':           name,
        'username':       username,
        'role':           role,
        'restaurantId':   restaurantId,
        'restaurantSlug': restaurantSlug,
        'pinHash':        pinHash,
        'expiresAt':      expiresAt,
      });

      await _writeEntries(entries);
      Log.d('SecureCredentialsS', 'SecureCredentialsStore: saved credential for $username ($role)');
    } catch (e) {
      Log.e('SecureCredentialsS', 'SecureCredentialsStore.saveCredential error: $e');
    }
  }

  // ─── Verify ───────────────────────────────────────────────────────────────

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
        if (now > exp) { dirty = true; continue; }
        valid.add(e);
      }
      if (dirty) await _writeEntries(valid);

      for (final e in valid) {
        if ((e['restaurantSlug'] as String? ?? '') != restaurantSlug) continue;
        final hash = e['pinHash'] as String? ?? '';
        if (hash.isEmpty) continue;

        final match = await compute(_checkPin, [pin, hash]);
        if (match) {
          return OfflineCredential(
            userId:         e['userId']         as String? ?? '',
            name:           e['name']           as String? ?? '',
            username:       e['username']       as String? ?? '',
            role:           e['role']           as String? ?? '',
            restaurantId:   e['restaurantId']   as String? ?? '',
            restaurantSlug: e['restaurantSlug'] as String? ?? '',
          );
        }
      }
      return null;
    } catch (e) {
      Log.e('SecureCredentialsS', 'SecureCredentialsStore.verifyPin error: $e');
      return null;
    }
  }

  // ─── File helpers ─────────────────────────────────────────────────────────

  static Future<File> _credFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/${SecureKeys.offlineSessions}.enc');
  }

  static Future<List<Map<String, dynamic>>> _readEntries() async {
    try {
      final file = await _credFile();
      if (!file.existsSync()) return [];
      final cipher = file.readAsStringSync();
      if (cipher.isEmpty) return [];
      final plain = _encrypter.decrypt64(cipher, iv: _iv);
      final list  = jsonDecode(plain) as List<dynamic>;
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeEntries(List<Map<String, dynamic>> entries) async {
    final file   = await _credFile();
    final plain  = jsonEncode(entries);
    final cipher = _encrypter.encrypt(plain, iv: _iv).base64;
    await file.writeAsString(cipher, flush: true);
  }

  // ─── Isolate helpers ──────────────────────────────────────────────────────

  static String _hashPin(String pin) =>
      BCrypt.hashpw(pin, BCrypt.gensalt());

  static bool _checkPin(List<String> args) =>
      BCrypt.checkpw(args[0], args[1]);

  // ─── Utilities ────────────────────────────────────────────────────────────

  static String _pad32(String s) {
    if (s.length >= 32) return s.substring(0, 32);
    return s.padRight(32, '0');
  }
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
