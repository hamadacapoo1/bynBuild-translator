import 'package:flutter/material.dart';

import 'app_lock.dart';
import 'downloads_manager.dart';
import 'queue_manager.dart';
import 'saved_list.dart';
import 'settings.dart';
import 'translator.dart';

/// القايمة الجانبية: الطابور، السجل والمساحة، لغة الترجمة، ثم الإعدادات (لغة التطبيق، اللون، الأصوات، كلمة السر).
class AppMenu extends StatelessWidget {
  const AppMenu({
    super.key,
    required this.lang,
    required this.onLang,
    required this.onQueue,
    required this.onDownloads,
    required this.onHistory,
    required this.onUpdate,
    required this.onSaved,
    required this.onOverlay,
  });

  final Lang lang;
  final ValueChanged<Lang> onLang;
  final VoidCallback onQueue, onDownloads, onHistory, onUpdate, onSaved, onOverlay;

  Widget _section(String text) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 18, 20, 6),
        child: Text(text, style: TextStyle(color: kLight, fontWeight: FontWeight.bold, fontSize: 13)),
      );

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: const Color(0xFF14152A),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([AppSettings.I, QueueManager.I, DownloadsManager.I, SavedList.I]),
          builder: (context, _) {
            final s = AppSettings.I;
            final q = QueueManager.I;
            final qSub = q.items.isEmpty
                ? tr('أضف عدة فيديوهات وتُترجم واحدًا بعد الآخر', 'Add several videos, translated one by one')
                : q.isRunning
                    ? tr('يعمل الآن • ${q.waitingCount} بالانتظار • ${q.doneCount} اكتملت',
                        'Running • ${q.waitingCount} waiting • ${q.doneCount} done')
                    : tr('${q.waitingCount} بالانتظار • ${q.doneCount} اكتملت${q.errorCount > 0 ? ' • ${q.errorCount} فشلت' : ''}',
                        '${q.waitingCount} waiting • ${q.doneCount} done${q.errorCount > 0 ? ' • ${q.errorCount} failed' : ''}');
            return ListView(
              padding: EdgeInsets.zero,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Row(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset('assets/icon.png', width: 46, height: 46),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(tr('مترجم الفيديو', 'Video Translator'),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                  ]),
                ),
                const Divider(color: Colors.white12),
                ListTile(
                  leading: Icon(Icons.queue_play_next_rounded, color: kLight),
                  title: Text(tr('طابور الترجمة', 'Translation queue')),
                  subtitle: Text(qSub, style: const TextStyle(fontSize: 12)),
                  trailing: q.isRunning
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    onQueue();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.download_rounded, color: kLight),
                  title: Text(tr('التحميلات', 'Downloads')),
                  subtitle: Text(
                      DownloadsManager.I.activeCount > 0
                          ? tr('جارٍ تحميل ${DownloadsManager.I.activeCount} ملف', '${DownloadsManager.I.activeCount} downloading')
                          : tr('الملفات المحمّلة وحالة كل تحميل', 'Downloaded files and the status of each'),
                      style: const TextStyle(fontSize: 12)),
                  trailing: DownloadsManager.I.activeCount > 0
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    onDownloads();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.bookmark_rounded, color: kLight),
                  title: Text(tr('القايمة المحفوظة', 'Saved list')),
                  subtitle: Text(
                      SavedList.I.items.isEmpty
                          ? tr('فيديوهات تحفظها لتحمّلها أو تترجمها بعدين', 'Videos you keep to download or translate later')
                          : tr('${SavedList.I.items.length} فيديو محفوظ', '${SavedList.I.items.length} saved videos'),
                      style: const TextStyle(fontSize: 12)),
                  onTap: () {
                    Navigator.pop(context);
                    onSaved();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.history_rounded, color: kLight),
                  title: Text(tr('السجل والمساحة', 'History & storage')),
                  subtitle: Text(
                      tr('الترجمات المحفوظة، حذفها، وتفريغ الملفات المؤقتة',
                          'Saved translations, delete them and free temporary files'),
                      style: const TextStyle(fontSize: 12)),
                  onTap: () {
                    Navigator.pop(context);
                    onHistory();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.language_rounded, color: kLight),
                  title: Text(tr('الترجمة إلى', 'Translate to')),
                  trailing: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: lang.code,
                      dropdownColor: const Color(0xFF1B1B2F),
                      borderRadius: BorderRadius.circular(16),
                      items: [
                        for (final l in kLangs) DropdownMenuItem(value: l.code, child: Text(l.native)),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        onLang(kLangs.firstWhere((l) => l.code == v));
                      },
                    ),
                  ),
                ),
                const Divider(color: Colors.white12),
                _section(tr('الإعدادات', 'Settings')),
                ListTile(
                  leading: Icon(Icons.bubble_chart_rounded, color: kLight),
                  title: Text(tr('الأزرار فوق التطبيقات الأخرى', 'Buttons over other apps')),
                  subtitle: Text(tr('فقاعة عايمة + خدمة إمكانية الوصول (احتياطي)', 'Floating bubble + accessibility service (backup)'), style: const TextStyle(fontSize: 12)),
                  onTap: () {
                    Navigator.pop(context);
                    onOverlay();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.translate_rounded, color: kLight),
                  title: Text(tr('لغة التطبيق', 'App language')),
                  trailing: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: s.langMode,
                      dropdownColor: const Color(0xFF1B1B2F),
                      borderRadius: BorderRadius.circular(16),
                      items: [
                        DropdownMenuItem(value: 'system', child: Text(tr('حسب الجهاز', 'Device default'))),
                        const DropdownMenuItem(value: 'ar', child: Text('العربية')),
                        const DropdownMenuItem(value: 'en', child: Text('English')),
                      ],
                      onChanged: (v) {
                        if (v != null) s.setLangMode(v);
                      },
                    ),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.palette_outlined, color: kLight),
                  title: Text(tr('لون التطبيق', 'App color')),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        for (final p in kPalettes)
                          Tooltip(
                            message: tr(p.ar, p.en),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => s.setPalette(p.id),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: p.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: s.paletteId == p.id ? Colors.white : Colors.transparent,
                                    width: 2.5,
                                  ),
                                ),
                                child: s.paletteId == p.id
                                    ? const Icon(Icons.check_rounded, size: 20, color: Colors.white)
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                _section(tr('الأصوات', 'Sounds')),
                for (final e in [
                  ('dl_start', Icons.download_rounded, tr('بداية التحميل', 'Download start')),
                  ('dl_end', Icons.download_done_rounded, tr('نهاية التحميل', 'Download end')),
                  ('tr_start', Icons.translate_rounded, tr('بداية الترجمة', 'Translation start')),
                  ('tr_end', Icons.check_circle_outline_rounded, tr('نهاية الترجمة', 'Translation end')),
                ])
                  SwitchListTile(
                    secondary: Icon(e.$2, color: kLight),
                    title: Text(e.$3),
                    value: s.soundOn[e.$1] ?? true,
                    onChanged: (v) {
                      s.setSound(e.$1, v);
                      if (v) Sfx.play(e.$1, force: true);
                    },
                  ),
                ListTile(
                  leading: Icon(s.hasPassword ? Icons.lock_rounded : Icons.lock_open_rounded, color: kLight),
                  title: Text(tr('كلمة سر التطبيق', 'App password')),
                  subtitle: Text(
                      s.hasPassword
                          ? tr('مفعّلة • اضغط للتغيير أو الإزالة', 'On • tap to change or remove')
                          : tr('غير مفعّلة • اضغط لتعيين كلمة سر', 'Off • tap to set a password'),
                      style: const TextStyle(fontSize: 12)),
                  onTap: () => showPasswordSettings(context),
                ),
                const Divider(color: Colors.white12),
                ListTile(
                  leading: Icon(Icons.system_update_rounded, color: kLight),
                  title: Text(tr('التحقق من وجود تحديث', 'Check for updates')),
                  onTap: () {
                    Navigator.pop(context);
                    onUpdate();
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
