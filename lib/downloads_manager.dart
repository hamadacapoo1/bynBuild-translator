import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum DlState { queued, downloading, saving, done, failed }

/// ملف تم (أو يتم) تحميله، كما يظهر في تبويب "التحميلات".
class DlItem {
  DlItem({
    required this.id,
    required this.name,
    required this.time,
    this.quality,
    this.translate = false,
    this.state = DlState.downloading,
  });

  final int id;
  String name;
  final DateTime time;
  final String? quality;
  final bool translate; // التحميل بغرض الترجمة (وليس حفظًا في المعرض)
  DlState state;
  double? progress;
  String? where;
  String? error;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        't': time.millisecondsSinceEpoch,
        'q': quality,
        'tr': translate,
        's': state.name,
        'w': where,
        'e': error,
      };

  static DlItem? fromJson(Map<String, dynamic> j) {
    try {
      final s = DlState.values.firstWhere((x) => x.name == j['s'], orElse: () => DlState.failed);
      return DlItem(
        id: (j['id'] as num).toInt(),
        name: '${j['name']}',
        time: DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt()),
        quality: j['q'] as String?,
        translate: j['tr'] == true,
        state: s,
      )
        ..where = j['w'] as String?
        ..error = j['e'] as String?;
    } catch (_) {
      return null;
    }
  }
}

class DownloadsManager extends ChangeNotifier {
  DownloadsManager._();
  static final DownloadsManager I = DownloadsManager._();

  static const _key = 'dl_history_v1';
  final List<DlItem> items = [];
  int _next = 1;
  SharedPreferences? _p;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p!.getString(_key);
    if (raw == null) return;
    try {
      for (final e in jsonDecode(raw) as List) {
        if (e is Map<String, dynamic>) {
          final it = DlItem.fromJson(e);
          if (it != null) {
            items.add(it);
            if (it.id >= _next) _next = it.id + 1;
          }
        }
      }
    } catch (_) {}
  }

  int get activeCount => items
      .where((x) => x.state == DlState.queued || x.state == DlState.downloading || x.state == DlState.saving)
      .length;

  DlItem start(String name, {String? quality, bool translate = false, bool queued = false}) {
    final it = DlItem(
      id: _next++,
      name: name,
      time: DateTime.now(),
      quality: quality,
      translate: translate,
      state: queued ? DlState.queued : DlState.downloading,
    );
    items.insert(0, it);
    notifyListeners();
    return it;
  }

  void begin(DlItem it) {
    it.state = DlState.downloading;
    it.progress = null;
    notifyListeners();
  }

  void progress(DlItem it, double? p) {
    final old = it.progress;
    if (it.state == DlState.downloading) {
      if (old == null && p == null) return;
      if (old != null && p != null && (p - old).abs() < 0.01) return;
    }
    it.progress = p;
    if (it.state == DlState.queued) it.state = DlState.downloading;
    notifyListeners();
  }

  void rename(DlItem it, String name) {
    if (name.trim().isEmpty) return;
    it.name = name.trim();
    notifyListeners();
  }

  void saving(DlItem it) {
    it.state = DlState.saving;
    notifyListeners();
  }

  void done(DlItem it, {String? where}) {
    it.state = DlState.done;
    it.progress = 1;
    it.where = where;
    it.error = null;
    _save();
    notifyListeners();
  }

  void fail(DlItem it, String msg) {
    if (it.state == DlState.done) return;
    it.state = DlState.failed;
    it.error = msg;
    _save();
    notifyListeners();
  }

  void remove(DlItem it) {
    items.remove(it);
    _save();
    notifyListeners();
  }

  void clearFinished() {
    items.removeWhere((x) => x.state == DlState.done || x.state == DlState.failed);
    _save();
    notifyListeners();
  }

  void _save() {
    final fin = items
        .where((x) => x.state == DlState.done || x.state == DlState.failed)
        .take(50)
        .map((x) => x.toJson())
        .toList();
    _p?.setString(_key, jsonEncode(fin));
  }
}
