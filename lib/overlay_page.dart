import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'settings.dart';

/// قناة الأزرار فوق التطبيقات الأخرى (فقاعة عايمة + خدمة إمكانية الوصول كاحتياطي) ومساعدات النظام.
const MethodChannel kOverlayCh = MethodChannel('overlay');

class OverlayPage extends StatefulWidget {
  const OverlayPage({super.key});
  @override
  State<OverlayPage> createState() => _OverlayPageState();
}

class _OverlayPageState extends State<OverlayPage> with WidgetsBindingObserver {
  bool _overlay = false, _bubble = false, _a11y = false, _a11yOn = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final m = Map<String, dynamic>.from(await kOverlayCh.invokeMethod('state') as Map);
      if (!mounted) return;
      setState(() {
        _overlay = m['overlay'] == true;
        _bubble = m['bubble'] == true;
        _a11y = m['a11y'] == true;
        _a11yOn = m['a11yConnected'] == true;
      });
    } catch (_) {}
  }

  Future<void> _call(String method) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await kOverlayCh.invokeMethod(method);
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 400));
    await _refresh();
    if (mounted) setState(() => _busy = false);
  }

  Widget _step(IconData icon, String title, String body, {required bool ok, required List<Widget> actions}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFF1B1B2F), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: kLight),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
          Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: ok ? const Color(0xFF4ADE80) : Colors.white38, size: 22),
        ]),
        const SizedBox(height: 8),
        Text(body, style: const TextStyle(color: Colors.white70, height: 1.6, fontSize: 13.5)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, children: actions),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('الأزرار فوق التطبيقات', 'Buttons over other apps'))),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text(
          tr('تظهر أزرار "تحميل" و"ترجمة" و"للقايمة" وأنت جوه أي تطبيق (يوتيوب، إنستجرام، المتصفح…). انسخ رابط الفيديو ثم اضغط الزر.',
              'Download, Translate and "Save to list" buttons appear inside any app (YouTube, Instagram, browser…). Copy the video link, then tap a button.'),
          style: const TextStyle(height: 1.6, color: Colors.white70),
        ),
        const SizedBox(height: 14),
        _step(
          Icons.bubble_chart_rounded,
          tr('١) الفقاعة العايمة', '1) Floating bubble'),
          tr('أيقونة تظهر فوق كل التطبيقات، تضغط عليها فتظهر الأزرار، وتقدر تسحبها لأي مكان. تحتاج صلاحية "العرض فوق التطبيقات الأخرى".',
              'An icon that floats over all apps. Tap it to show the buttons; drag it anywhere. Needs the "Display over other apps" permission.'),
          ok: _bubble,
          actions: [
            if (!_overlay)
              FilledButton.icon(
                onPressed: _busy ? null : () => _call('request_overlay'),
                icon: const Icon(Icons.security_rounded, size: 18),
                label: Text(tr('منح صلاحية العرض فوق التطبيقات', 'Grant overlay permission')),
              )
            else if (!_bubble)
              FilledButton.icon(
                onPressed: _busy ? null : () => _call('start_bubble'),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(tr('تشغيل الفقاعة', 'Start bubble')),
              )
            else
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _call('stop_bubble'),
                icon: const Icon(Icons.stop_rounded, size: 20),
                label: Text(tr('إيقاف الفقاعة', 'Stop bubble')),
              ),
          ],
        ),
        _step(
          Icons.accessibility_new_rounded,
          tr('٢) خدمة إمكانية الوصول (احتياطي)', '2) Accessibility service (backup)'),
          tr('لو الفقاعة ماظهرتش أو النظام قفلها، تشتغل هذه الخدمة وترسم نفس الأزرار، وكمان تحاول تقرأ رابط الصفحة من شريط المتصفح. فعّل "مترجم الفيديو" من قايمة إمكانية الوصول.\n\nلو النظام قال "إعداد مقيّد": افتح معلومات التطبيق ثم القايمة (⋮) ثم "السماح بالإعدادات المقيّدة"، وارجع فعّلها.',
              'If the bubble does not show or the system closes it, this service draws the same buttons and also tries to read the page link from the browser bar. Enable "Video Translator" in the accessibility list.\n\nIf the system says "Restricted setting": open App info, then the menu (⋮), then "Allow restricted settings", and enable it again.'),
          ok: _a11y,
          actions: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _call('open_accessibility'),
              icon: const Icon(Icons.settings_accessibility_rounded, size: 18),
              label: Text(_a11y ? tr('فتح إعدادات إمكانية الوصول', 'Open accessibility settings') : tr('تفعيل الخدمة', 'Enable the service')),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _call('open_app_details'),
              icon: const Icon(Icons.info_outline_rounded, size: 18),
              label: Text(tr('معلومات التطبيق', 'App info')),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(18)),
          child: Text(
            tr('طريقة الاستخدام:\n١. افتح الفيديو في أي تطبيق وانسخ رابطه (مشاركة ثم نسخ الرابط).\n٢. اضغط الفقاعة، ثم اختر: تحميل أو ترجمة أو للقايمة.\n٣. "للقايمة" تحفظ الفيديو في القايمة المحفوظة داخل التطبيق لتحمّله أو تترجمه بعدين.\n\nلو الخدمتين شغّالتين تظهر الفقاعة العايمة، والخدمة الاحتياطية تظهر تلقائيًا لو الفقاعة وقفت.',
                'How to use:\n1. Open the video in any app and copy its link (Share, then Copy link).\n2. Tap the bubble, then choose Download, Translate or Save to list.\n3. "Save to list" keeps the video in the in-app saved list so you can download or translate it later.\n\nIf both are on, the floating bubble shows; the backup appears automatically if the bubble stops.'),
            style: const TextStyle(height: 1.7, fontSize: 13.5),
          ),
        ),
      ]),
    );
  }
}
