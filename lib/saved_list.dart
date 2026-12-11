import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings.dart';

/// فيديو محفوظ في القايمة لتحميله أو ترجمته لاحقًا.
class SavedItem {
  SavedItem({required this.url, this.title = '', DateTime? added}) : added = added ?? DateTime.now();
  final String url;
  String title;
  final DateTime added;

  Map<String, dynamic> toJson() => {'url': url, 'title': title, 'added': added.millisecondsSinceEpoch};

  static SavedItem? fromJson(Object? o) {
    if (o is! Map) return null;
    final u = '${o['url'] ?? ''}';
    if (u.isEmpty) return null;
    return SavedItem(
      url: u,
      title: '${o['title'] ?? ''}',
      added: DateTime.fromMillisecondsSinceEpoch((o['added'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch),
    );
  }

  String get label {
    if (title.trim().isNotEmpty) return title.trim();
    final h = Uri.tryParse(url)?.host ?? '';
    return h.isEmpty ? url : h.replaceFirst('www.', '');
  }
}

/// قايمة الفيديوهات المحفوظة (تُحفظ على الجهاز).
class SavedList extends ChangeNotifier {
  SavedList._();
  static final SavedList I = SavedList._();
  static const _key = 'saved_list_v1';

  final List<SavedItem> items = [];
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      for (final s in p.getStringList(_key) ?? const <String>[]) {
        try {
          final it = SavedItem.fromJson(jsonDecode(s));
          if (it != null) items.add(it);
        } catch (_) {}
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, [for (final i in items) jsonEncode(i.toJson())]);
    } catch (_) {}
  }

  /// يُرجع false إن كان الرابط موجودًا من قبل.
  Future<bool> add(String url, {String title = ''}) async {
    await load();
    final u = url.trim();
    if (u.isEmpty) return false;
    final i = items.indexWhere((e) => e.url == u);
    if (i >= 0) {
      if (items[i].title.isEmpty && title.trim().isNotEmpty) {
        items[i].title = title.trim();
        notifyListeners();
        await _save();
      }
      return false;
    }
    items.insert(0, SavedItem(url: u, title: title.trim()));
    notifyListeners();
    await _save();
    return true;
  }

  Future<void> remove(SavedItem it) async {
    items.remove(it);
    notifyListeners();
    await _save();
  }

  Future<void> clear() async {
    items.clear();
    notifyListeners();
    await _save();
  }
}

/// ما اختاره المستخدم من القايمة: الرابط + هل هو حفظ فقط (true) أم ترجمة (false).
typedef SavedPick = ({String url, bool saveOnly});

class SavedListPage extends StatelessWidget {
  const SavedListPage({super.key});

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _fmt(DateTime t) => '${_two(t.day)}/${_two(t.month)} • ${_two(t.hour)}:${_two(t.minute)}';

  Widget _card(BuildContext context, SavedItem it) {
    return Material(
      color: const Color(0xFF1B1B2F),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.bookmark_rounded, color: kLight, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(it.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: tr('حذف', 'Delete'),
                icon: const Icon(Icons.close_rounded, size: 20, color: Colors.white54),
                onPressed: () => SavedList.I.remove(it),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 4, left: 4),
              child: Text(it.url, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 11.5, color: Colors.white54)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 4, left: 4),
              child: Text(_fmt(it.added), style: const TextStyle(fontSize: 11.5, color: Colors.white38)),
            ),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop<SavedPick>(context, (url: it.url, saveOnly: true)),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(tr('تحميل', 'Download')),
              ),
              FilledButton.tonalIcon(
                onPressed: () => Navigator.pop<SavedPick>(context, (url: it.url, saveOnly: false)),
                icon: const Icon(Icons.translate_rounded, size: 18),
                label: Text(tr('ترجمة', 'Translate')),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: it.url));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('تم نسخ الرابط', 'Link copied'))));
                  }
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(tr('نسخ', 'Copy')),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    SavedList.I.load();
    return ListenableBuilder(
      listenable: SavedList.I,
      builder: (context, _) {
        final items = SavedList.I.items;
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('القايمة المحفوظة', 'Saved list')),
            actions: [
              if (items.isNotEmpty)
                IconButton(
                  tooltip: tr('مسح الكل', 'Clear all'),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        content: Text(tr('مسح كل الفيديوهات من القايمة؟', 'Remove all videos from the list?')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('مسح', 'Delete'))),
                        ],
                      ),
                    );
                    if (ok == true) await SavedList.I.clear();
                  },
                ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      tr('القايمة فاضية. احفظ فيديوهات من الضغط المطول في المتصفح أو من زر "للقايمة" فوق التطبيقات الأخرى، وتحمّلها أو تترجمها بعدين.',
                          'The list is empty. Save videos from the browser long-press menu or the "list" button over other apps, then download or translate them later.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60, height: 1.6),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) => _card(ctx, items[i]),
                ),
        );
      },
    );
  }
}
