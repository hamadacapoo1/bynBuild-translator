import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppPalette {
  const AppPalette(this.id, this.ar, this.en, this.primary, this.light, this.dark, this.bg);
  final String id, ar, en;
  final Color primary, light, dark, bg;
}

const List<AppPalette> kPalettes = [
  AppPalette('red', 'أحمر', 'Red', Color(0xFFE53935), Color(0xFFFF8A80), Color(0xFFB71C1C), Color(0xFF2E0C12)),
  AppPalette('blue', 'أزرق', 'Blue', Color(0xFF1E88E5), Color(0xFF90CAF9), Color(0xFF0D47A1), Color(0xFF0C1E2E)),
  AppPalette('green', 'أخضر', 'Green', Color(0xFF43A047), Color(0xFFA5D6A7), Color(0xFF1B5E20), Color(0xFF0C2E16)),
  AppPalette('purple', 'بنفسجي', 'Purple', Color(0xFF8E24AA), Color(0xFFCE93D8), Color(0xFF4A148C), Color(0xFF22102E)),
  AppPalette('orange', 'برتقالي', 'Orange', Color(0xFFFB8C00), Color(0xFFFFCC80), Color(0xFFE65100), Color(0xFF2E1D0C)),
  AppPalette('teal', 'تركواز', 'Teal', Color(0xFF00897B), Color(0xFF80CBC4), Color(0xFF004D40), Color(0xFF0C2E2B)),
];

Color get kPrimary => AppSettings.I.palette.primary;
Color get kLight => AppSettings.I.palette.light;
Color get kDark => AppSettings.I.palette.dark;
Color get kBgTop => AppSettings.I.palette.bg;

/// يرجع النص العربي أو الإنجليزي حسب لغة التطبيق الحالية.
String tr(String ar, String en) => AppSettings.I.isArabic ? ar : en;

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings I = AppSettings._();

  SharedPreferences? _p;
  String langMode = 'system'; // system | ar | en
  String paletteId = 'red';
  final Map<String, bool> soundOn = {'dl_start': true, 'dl_end': true, 'tr_start': true, 'tr_end': true};
  String? _pwHash, _pwSalt;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    _p = p;
    langMode = p.getString('ui_lang') ?? 'system';
    paletteId = p.getString('ui_palette') ?? 'red';
    for (final k in soundOn.keys.toList()) {
      soundOn[k] = p.getBool('snd_$k') ?? true;
    }
    _pwHash = p.getString('pw_hash');
    _pwSalt = p.getString('pw_salt');
  }

  bool get isArabic {
    if (langMode == 'ar') return true;
    if (langMode == 'en') return false;
    return ui.PlatformDispatcher.instance.locale.languageCode == 'ar';
  }

  Locale get locale => Locale(isArabic ? 'ar' : 'en');

  AppPalette get palette => kPalettes.firstWhere((x) => x.id == paletteId, orElse: () => kPalettes.first);

  void setLangMode(String v) {
    langMode = v;
    _p?.setString('ui_lang', v);
    notifyListeners();
  }

  void setPalette(String id) {
    paletteId = id;
    _p?.setString('ui_palette', id);
    notifyListeners();
  }

  void setSound(String key, bool v) {
    soundOn[key] = v;
    _p?.setBool('snd_$key', v);
    notifyListeners();
  }

  // ---------- كلمة السر ----------
  bool get hasPassword => _pwHash != null && _pwHash!.isNotEmpty;

  String _hash(String salt, String pw) => sha256.convert(utf8.encode('$salt:$pw')).toString();

  bool verify(String pw) => hasPassword && _hash(_pwSalt ?? '', pw) == _pwHash;

  Future<void> setPassword(String pw) async {
    final salt = '${DateTime.now().microsecondsSinceEpoch}${Random.secure().nextInt(1 << 31)}';
    _pwSalt = salt;
    _pwHash = _hash(salt, pw);
    await _p?.setString('pw_salt', salt);
    await _p?.setString('pw_hash', _pwHash!);
    notifyListeners();
  }

  Future<void> clearPassword() async {
    _pwHash = null;
    _pwSalt = null;
    await _p?.remove('pw_salt');
    await _p?.remove('pw_hash');
    notifyListeners();
  }
}

/// أصوات التطبيق: dl_start / dl_end / tr_start / tr_end
class Sfx {
  static Player? _player;

  static Future<void> play(String name, {bool force = false}) async {
    if (!force && AppSettings.I.soundOn[name] != true) return;
    try {
      _player ??= Player();
      await _player!.open(Media('asset:///assets/sounds/$name.wav'), play: true);
    } catch (_) {}
  }
}
