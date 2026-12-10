import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_page.dart';
import 'queue_manager.dart';
import 'subtitles.dart';
import 'translator.dart';
import 'settings.dart' show tr, Sfx;

/// ترجمة محفوظة لفيديو، كما تظهر في شاشة السجل.
class HistoryItem {
  HistoryItem({
    required this.file,
    required this.id,
    required this.name,
    required this.langCode,
    required this.imported,
    required this.cues,
    required this.done,
    required this.total,
    required this.complete,
    required this.modified,
    required this.dataBytes,
    required this.path,
    required this.videoExists,
    required this.videoBytes,
    required this.inTemp,
  });

  final File file;
  final String id; // معرّف الفيديو: اسم مختصر + الحجم (نفسه مفتاح مزامنة الترجمة)
  final String name, langCode;
  final bool imported, complete, videoExists, inTemp;
  final int cues, done, dataBytes, videoBytes;
  final double total;
  final DateTime modified;
  final String? path;

  Lang get lang => kLangs.firstWhere((l) => l.code == langCode, orElse: () => kLangs.first);
}

class HistoryStore {
  static final RegExp _trName = RegExp(r'^tr_(.*)_(\d+)_([A-Za-z\-]+)_\d+\.json$');
  static final RegExp _impName = RegExp(r'^imp_(.*)_(\d+)\.json$');

  static Future<List<HistoryItem>> list() async {
    final docs = await getApplicationDocumentsDirectory();
    final tmp = await getTemporaryDirectory();
    final out = <HistoryItem>[];
    await for (final e in docs.list()) {
      if (e is! File) continue;
      final fname = e.path.split('/').last;
      final isImp = fname.startsWith('imp_');
      final m = isImp ? _impName.firstMatch(fname) : _trName.firstMatch(fname);
      if (m == null) continue;
      final d = await TrCache.read(e);
      if (d == null) continue;
      final id = '${m.group(1)}_${m.group(2)}';
      final p = d.path;
      var exists = false;
      var vb = 0;
      if (p != null) {
        try {
          final vf = File(p);
          if (await vf.exists()) {
            exists = true;
            vb = await vf.length();
          }
        } catch (_) {}
      }
      final stat = await e.stat();
      out.add(HistoryItem(
        file: e,
        id: id,
        name: d.name ?? m.group(1)!.replaceAll('_', ' ').trim(),
        langCode: isImp ? '' : (d.lang ?? m.group(3) ?? ''),
        imported: isImp,
        cues: d.cues.length,
        done: d.done,
        total: d.total,
        complete: d.complete,
        modified: stat.modified,
        dataBytes: stat.size,
        path: p,
        videoExists: exists,
        videoBytes: vb,
        inTemp: p != null && p.startsWith(tmp.path),
      ));
    }
    out.sort((a, b) => b.modified.compareTo(a.modified));
    return out;
  }

  /// حجم كل ما في مجلد الملفات المؤقتة (نسخ الفيديو المنسوخة/المحمّلة وغيرها).
  static Future<int> tempBytes() async {
    final tmp = await getTemporaryDirectory();
    var sum = 0;
    try {
      await for (final e in tmp.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            sum += await e.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return sum;
  }

  /// يحذف كل الملفات المؤقتة، ويرجع الحجم المُفرَّغ تقريبًا.
  static Future<int> clearTemp() async {
    final before = await tempBytes();
    final tmp = await getTemporaryDirectory();
    try {
      await for (final e in tmp.list(followLinks: false)) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
    final after = await tempBytes();
    return before > after ? before - after : 0;
  }

  static Future<void> delete(HistoryItem it, {required bool withVideo}) async {
    try {
      if (await it.file.exists()) await it.file.delete();
    } catch (_) {}
    if (withVideo && it.inTemp && it.path != null) {
      try {
        final f = File(it.path!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    // مزامنة التوقيت تخص الفيديو نفسه؛ نمسحها فقط إن لم تبقَ له ترجمة أخرى
    try {
      final docs = await getApplicationDocumentsDirectory();
      var other = false;
      await for (final e in docs.list()) {
        final n = e.path.split('/').last;
        if (e.path != it.file.path && (n.startsWith('tr_${it.id}_') || n == 'imp_${it.id}.json')) other = true;
      }
      if (!other) {
        final p = await SharedPreferences.getInstance();
        await p.remove('off_${it.id}');
      }
    } catch (_) {}
  }
}

String _fmtDate(DateTime d) {
  String t(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${t(d.month)}-${t(d.day)} ${t(d.hour)}:${t(d.minute)}';
}

/// شاشة السجل: الترجمات المحفوظة، حجمها، حذفها، وتفريغ مساحة الملفات المؤقتة.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

enum _DelChoice { dataOnly, withVideo }

class _HistoryPageState extends State<HistoryPage> {
  List<HistoryItem> _items = [];
  int _tempBytes = 0;
  bool _loading = true, _clearing = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (mounted) setState(() => _loading = true);
    final items = await HistoryStore.list();
    final tb = await HistoryStore.tempBytes();
    if (!mounted) return;
    setState(() {
      _items = items;
      _tempBytes = tb;
      _loading = false;
    });
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _open(HistoryItem it) async {
    if (!it.videoExists || it.path == null) {
      _snack(tr('ملف هذا الفيديو لم يعد موجودًا. اختره من جديد لتظهر ترجمته المحفوظة، أو احفظ الترجمة كملف SRT من القائمة.', 'This video file no longer exists. Pick it again to show its saved translation, or save the translation as an SRT file from the menu.'));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(path: it.path!, name: it.name, lang: it.lang, apiKey: kDefaultApiKey.trim()),
    ));
    _reload();
  }

  Future<void> _saveSrt(HistoryItem it) async {
    final d = await TrCache.read(it.file);
    if (d == null || d.cues.isEmpty) {
      _snack(tr('لا توجد ترجمة محفوظة لهذا الفيديو.', 'There is no saved translation for this video.'));
      return;
    }
    final p = await SharedPreferences.getInstance();
    final off = p.getDouble('off_${it.id}') ?? 0;
    try {
      final path = await saveSrtFile(it.name, shiftCues(d.cues, off));
      if (path != null) _snack(tr('تم حفظ ملف الترجمة ✓', 'Translation file saved ✓'));
    } catch (e) {
      _snack(tr('تعذّر حفظ الملف: $e', 'Could not save the file: $e'));
    }
  }

  Future<void> _delete(HistoryItem it) async {
    final canVideo = it.inTemp && it.videoExists;
    _DelChoice? choice;
    if (canVideo) {
      choice = await showDialog<_DelChoice>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(tr('حذف "${it.name}"', 'Delete "${it.name}"'), maxLines: 2, overflow: TextOverflow.ellipsis),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, _DelChoice.dataOnly),
              child: Text(tr('حذف الترجمة فقط (${fmtBytes(it.dataBytes)})', 'Delete the translation only (${fmtBytes(it.dataBytes)})')),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, _DelChoice.withVideo),
              child: Text(tr('حذف الترجمة ونسخة الفيديو المؤقتة (${fmtBytes(it.dataBytes + it.videoBytes)})', 'Delete the translation and the temporary video copy (${fmtBytes(it.dataBytes + it.videoBytes)})')),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
          ],
        ),
      );
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text(tr('حذف الترجمة المحفوظة لـ "${it.name}"؟\nلن يُحذف ملف الفيديو الأصلي.', 'Delete the saved translation of "${it.name}"?\nThe original video file will not be deleted.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('حذف', 'Delete'))),
          ],
        ),
      );
      if (ok == true) choice = _DelChoice.dataOnly;
    }
    if (choice == null) return;
    await HistoryStore.delete(it, withVideo: choice == _DelChoice.withVideo);
    _snack(tr('تم الحذف', 'Deleted'));
    _reload();
  }

  Future<void> _clearTemp() async {
    if (QueueManager.I.isRunning || QueueManager.I.protectedPaths.isNotEmpty) {
      _snack(tr('طابور الترجمة ما زال يحتاج بعض الملفات. أوقفه وأفرغه أولًا ثم أعد المحاولة.', 'The translation queue still needs some files. Stop it and empty it first, then try again.'));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('تفريغ المساحة', 'Free up space')),
        content: Text(
          tr('سيُحذف كل ما في الملفات المؤقتة (${fmtBytes(_tempBytes)}): نُسخ الفيديوهات التي اخترتها أو حمّلتها من رابط.\n\n'
          '• الترجمات المحفوظة تبقى كما هي.\n'
          '• فيديوهاتك الأصلية على الجهاز لا تُمس.\n'
          '• الفيديوهات التي حمّلتها من رابط ولم تحفظها في المعرض ستحتاج تحميلها من جديد.', 'Everything in the temporary files (${fmtBytes(_tempBytes)}) will be deleted: copies of videos you picked or downloaded from a link.\n\n• Saved translations stay as they are.\n• Your original videos on the device are not touched.\n• Videos you downloaded from a link and did not save to the gallery will need to be downloaded again.'),
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تفريغ', 'Free up'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _clearing = true);
    final freed = await HistoryStore.clearTemp();
    // قائمة "آخر ما شاهدته": نُسقط العناصر التي ذهبت نسختها المؤقتة
    try {
      final p = await SharedPreferences.getInstance();
      final keep = <String>[];
      for (final s in p.getStringList('recents') ?? const <String>[]) {
        try {
          final path = (jsonDecode(s) as Map)['path']?.toString() ?? '';
          if (path.isNotEmpty && await File(path).exists()) keep.add(s);
        } catch (_) {}
      }
      await p.setStringList('recents', keep);
    } catch (_) {}
    if (mounted) setState(() => _clearing = false);
    _snack(tr('تم تفريغ ${fmtBytes(freed)}', 'Freed ${fmtBytes(freed)}'));
    _reload();
  }

  Future<void> _deleteAll() async {
    if (_items.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(tr('حذف كل الترجمات المحفوظة؟ ستُعاد ترجمتها (وتُحسب كلفتها) إن فتحت الفيديو ثانيةً.', 'Delete all saved translations? They will be translated again (and billed) if you open the video again.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('حذف الكل', 'Delete all'))),
        ],
      ),
    );
    if (ok != true) return;
    for (final it in _items) {
      await HistoryStore.delete(it, withVideo: false);
    }
    _snack(tr('تم حذف كل الترجمات المحفوظة', 'All saved translations deleted'));
    _reload();
  }

  Widget _summary() {
    final dataSum = _items.fold<int>(0, (a, b) => a + b.dataBytes);
    final videoSum = _items.where((i) => i.inTemp && i.videoExists).fold<int>(0, (a, b) => a + b.videoBytes);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('المساحة المستخدمة', 'Used space'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          _row(tr('الترجمات المحفوظة (${_items.length})', 'Saved translations (${_items.length})'), fmtBytes(dataSum)),
          _row(tr('نُسخ فيديو مؤقتة مرتبطة بها', 'Temporary video copies linked to them'), fmtBytes(videoSum)),
          _row(tr('كل الملفات المؤقتة', 'All temporary files'), fmtBytes(_tempBytes)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: _clearing || _tempBytes == 0 ? null : _clearTemp,
              icon: _clearing
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cleaning_services_rounded),
              label: Text(_clearing ? tr('جارٍ التفريغ…', 'Freeing up…') : tr('تفريغ المساحة (${fmtBytes(_tempBytes)})', 'Free up space (${fmtBytes(_tempBytes)})')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String a, String b) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: const TextStyle(color: Colors.white70, fontSize: 13.5))),
          Text(b, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _tile(HistoryItem it) {
    final langText = it.imported ? tr('ترجمة مستوردة', 'Imported translation') : it.lang.native;
    final status = it.imported
        ? tr('${it.cues} سطر', '${it.cues} lines')
        : it.complete
            ? tr('${it.cues} سطر • مكتملة', '${it.cues} lines • complete')
            : tr('غير مكتملة (${it.total > 0 ? (it.done * kChunkSec * 100 / it.total).clamp(0, 99).round() : 0}%)', 'Incomplete (${it.total > 0 ? (it.done * kChunkSec * 100 / it.total).clamp(0, 99).round() : 0}%)');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(
          it.imported ? Icons.subtitles_rounded : (it.complete ? Icons.check_circle_rounded : Icons.hourglass_bottom_rounded),
          color: it.complete ? const Color(0xFF4ADE80) : Colors.amber,
        ),
        title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            tr('$langText • $status\n${_fmtDate(it.modified)} • ترجمة ${fmtBytes(it.dataBytes)}'
            '${it.videoExists ? ' • فيديو ${fmtBytes(it.videoBytes)}${it.inTemp ? ' (نسخة مؤقتة)' : ''}' : ' • الفيديو غير موجود'}', '$langText • $status\n${_fmtDate(it.modified)} • translation ${fmtBytes(it.dataBytes)}'),
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: it.videoExists ? Colors.white60 : Colors.amber.withValues(alpha: 0.85),
            ),
          ),
        ),
        isThreeLine: true,
        onTap: () => _open(it),
        trailing: PopupMenuButton<String>(
          onSelected: (v) => v == 'srt' ? _saveSrt(it) : _delete(it),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'srt', child: Text(tr('حفظ كملف SRT', 'Save as SRT file'))),
            PopupMenuItem(value: 'del', child: Text(tr('حذف', 'Delete'))),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(tr('السجل والمساحة', 'History & storage')),
        actions: [
          IconButton(tooltip: tr('تحديث', 'Refresh'), icon: const Icon(Icons.refresh_rounded), onPressed: _reload),
          IconButton(tooltip: tr('حذف كل الترجمات', 'Delete all translations'), icon: const Icon(Icons.delete_sweep_rounded), onPressed: _items.isEmpty ? null : _deleteAll),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _summary(),
                  const SizedBox(height: 18),
                  Text(tr('الفيديوهات المترجمة', 'Translated videos'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  if (_items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Text(tr('لا توجد ترجمات محفوظة بعد.', 'No saved translations yet.'),
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: 0.5))),
                    )
                  else
                    for (final it in _items) _tile(it),
                ],
              ),
            ),
    );
  }
}
