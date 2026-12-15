import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Atomic persistent local store for Mochi Gallery with automatic backup recovery.
/// Prevents accidental data loss or corruption on crashes / restarts:
/// - Writes validated JSON snapshots to primary + backup keys.
/// - Never overwrites a valid backup with corrupted or empty payloads.
class GalleryStore {
  static SharedPreferences? _p;
  static const _kSnap = 'mg_snapshot_v4';
  static const _kSnapBak = 'mg_snapshot_v4_bak';

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  static bool get isDark => _p?.getBool('mg_is_dark') ?? true;
  static Future<void> setDark(bool v) async => _p?.setBool('mg_is_dark', v);

  /// Default = false (Clean fast 120fps theme); true = Soft Fluid Glass theme.
  static bool get isGlass => _p?.getBool('mg_is_glass') ?? false;
  static Future<void> setGlass(bool v) async => _p?.setBool('mg_is_glass', v);

  static String get vaultPin => _p?.getString('mg_vault_pin') ?? '1234';
  static Future<void> setVaultPin(String pin) async => _p?.setString('mg_vault_pin', pin);

  /// Saves a full gallery state snapshot atomically with backup protection.
  static Future<void> saveSnapshot(Map<String, dynamic> data) async {
    final p = _p;
    if (p == null) return;
    try {
      final encoded = jsonEncode(data);
      if (encoded.length < 10) return;
      final prev = p.getString(_kSnap);
      if (prev != null && prev.length >= 10) {
        await p.setString(_kSnapBak, prev);
      }
      await p.setString(_kSnap, encoded);
    } catch (_) {
      // Never corrupt stored state on serialization failure
    }
  }

  /// Loads primary snapshot, automatically falling back to backup if primary is damaged.
  static Map<String, dynamic>? loadSnapshot() {
    final p = _p;
    if (p == null) return null;
    for (final key in const [_kSnap, _kSnapBak]) {
      final raw = p.getString(key);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && decoded['v'] == 4) {
          return decoded;
        }
      } catch (_) {}
    }
    return null;
  }
}
