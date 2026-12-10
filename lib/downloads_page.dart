import 'package:flutter/material.dart';

import 'downloads_manager.dart';
import 'settings.dart';

/// تبويب "التحميلات": الملفات المحمّلة وحالة كل تحميل.
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _fmt(DateTime t) => '${_two(t.hour)}:${_two(t.minute)} • ${_two(t.day)}/${_two(t.month)}';

  static bool _finished(DlItem it) => it.state == DlState.done || it.state == DlState.failed;

  String _status(DlItem it) {
    final q = (it.quality == null || it.quality!.isEmpty) ? '' : ' • ${it.quality}';
    switch (it.state) {
      case DlState.queued:
        return tr('بالانتظار', 'Waiting') + q;
      case DlState.downloading:
        final p = it.progress;
        return tr('جارٍ التحميل', 'Downloading') + (p == null ? '…' : ' ${(p * 100).round()}%') + q;
      case DlState.saving:
        return tr('جارٍ الحفظ…', 'Saving…') + q;
      case DlState.done:
        return (it.translate ? tr('اكتمل • للترجمة', 'Done • for translation') : tr('اكتمل', 'Done')) +
            q +
            ' • ${_fmt(it.time)}';
      case DlState.failed:
        return tr('فشل', 'Failed') + q + ' • ${_fmt(it.time)}';
    }
  }

  Color _color(DlItem it) {
    switch (it.state) {
      case DlState.done:
        return Colors.greenAccent;
      case DlState.failed:
        return Colors.redAccent;
      default:
        return Colors.white70;
    }
  }

  IconData _icon(DlItem it) {
    switch (it.state) {
      case DlState.queued:
        return Icons.schedule_rounded;
      case DlState.downloading:
        return Icons.downloading_rounded;
      case DlState.saving:
        return Icons.save_alt_rounded;
      case DlState.done:
        return Icons.check_circle_rounded;
      case DlState.failed:
        return Icons.error_outline_rounded;
    }
  }

  Widget _card(BuildContext context, DlItem it) {
    final c = _color(it);
    return Material(
      color: const Color(0xFF1B1B2F),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_icon(it), color: c, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(_status(it), style: TextStyle(fontSize: 12.5, color: c)),
                  if (it.state == DlState.downloading || it.state == DlState.saving)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(
                        value: it.state == DlState.saving ? null : it.progress,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  if (it.state == DlState.done && it.where != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(tr('تم الحفظ في: ${it.where}', 'Saved to: ${it.where}'),
                          style: const TextStyle(fontSize: 12, color: Colors.white54, height: 1.4)),
                    ),
                  if (it.state == DlState.failed && (it.error ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(it.error!, style: const TextStyle(fontSize: 12, color: Colors.white54, height: 1.4)),
                    ),
                ],
              ),
            ),
            if (_finished(it))
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: tr('إزالة من القائمة', 'Remove from list'),
                icon: const Icon(Icons.close_rounded, size: 20, color: Colors.white54),
                onPressed: () => DownloadsManager.I.remove(it),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DownloadsManager.I,
      builder: (context, _) {
        final items = DownloadsManager.I.items;
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('التحميلات', 'Downloads')),
            actions: [
              if (items.any(_finished))
                IconButton(
                  tooltip: tr('مسح المنتهي', 'Clear finished'),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: DownloadsManager.I.clearFinished,
                ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(tr('لا توجد تحميلات بعد.', 'No downloads yet.'),
                        style: const TextStyle(color: Colors.white60)),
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
