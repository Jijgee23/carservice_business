import 'dart:convert';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// The signed-in system session, kept apart from the tenant [Authenticator]
/// (different realm, different tokens — the server never accepts one for the
/// other). Stored as one JSON string, so no Hive adapter is needed.
class SystemSessionStore {
  static const _box = 'system_auth';
  static const _key = 'session';

  static Future<void> init() async {
    try {
      await Hive.openBox<String>(_box);
    } catch (_) {
      await Hive.deleteBoxFromDisk(_box);
      await Hive.openBox<String>(_box);
    }
  }

  static SystemSession? get session {
    if (!Hive.isBoxOpen(_box)) return null;
    final raw = Hive.box<String>(_box).get(_key);
    if (raw == null) return null;
    try {
      return SystemSession.tryParse(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static set session(SystemSession? value) {
    final box = Hive.box<String>(_box);
    if (value == null) {
      box.delete(_key);
    } else {
      box.put(_key, jsonEncode(value.toJson()));
    }
  }

  static Future<void> clear() async {
    if (!Hive.isBoxOpen(_box)) return;
    await Hive.box<String>(_box).delete(_key);
  }

  /// Fired when the server ends the session (refresh rejected) — set by
  /// `AuthController.loadUser()`, like `Authenticator.onUnauthorized`.
  static void Function()? onUnauthorized;
}
