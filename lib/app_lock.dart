import 'package:flutter/material.dart';

import 'settings.dart';

/// يغطّي التطبيق بشاشة قفل عند الفتح وعند العودة من الخلفية (بعد 30 ثانية) إن كانت كلمة السر مفعّلة.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  late bool _locked = AppSettings.I.hasPassword;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppSettings.I.addListener(_onSettings);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.I.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (!AppSettings.I.hasPassword && _locked && mounted) setState(() => _locked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final p = _pausedAt;
      _pausedAt = null;
      if (p != null && AppSettings.I.hasPassword && DateTime.now().difference(p).inSeconds >= 30) {
        setState(() => _locked = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked,
      child: Stack(
        children: [
          widget.child,
          if (_locked)
            Positioned.fill(
              child: Overlay(
                initialEntries: [
                  OverlayEntry(builder: (_) => _LockScreen(onUnlock: () => setState(() => _locked = false))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LockScreen extends StatefulWidget {
  const _LockScreen({required this.onUnlock});
  final VoidCallback onUnlock;

  @override
  State<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<_LockScreen> {
  final TextEditingController _c = TextEditingController();
  String? _err;
  bool _hide = true;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    if (AppSettings.I.verify(_c.text)) {
      widget.onUnlock();
    } else {
      setState(() => _err = tr('كلمة السر غير صحيحة', 'Wrong password'));
      _c.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0E1A),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kBgTop, const Color(0xFF0D0E1A)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Image.asset('assets/icon.png', width: 84, height: 84),
                    ),
                    const SizedBox(height: 18),
                    Text(tr('مترجم الفيديو', 'Video Translator'),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 6),
                    Text(tr('أدخل كلمة السر للمتابعة', 'Enter the password to continue'),
                        style: const TextStyle(color: Colors.white60)),
                    const SizedBox(height: 22),
                    TextField(
                      controller: _c,
                      obscureText: _hide,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: tr('كلمة السر', 'Password'),
                        errorText: _err,
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.07),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          icon: Icon(_hide ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => setState(() => _hide = !_hide),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(onPressed: _submit, child: Text(tr('فتح', 'Unlock'))),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      tr('نسيت كلمة السر؟ الحل الوحيد مسح بيانات التطبيق من إعدادات الجهاز (يمسح السجل والإعدادات).',
                          'Forgot it? The only way is clearing the app data from device settings (this erases history and settings).'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white38, fontSize: 12, height: 1.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- نوافذ إعداد كلمة السر ----------------

class _PwDialog extends StatefulWidget {
  const _PwDialog({required this.title, required this.labels, required this.action});
  final String title;
  final List<String> labels;

  /// ينفّذ العملية ويرجع رسالة خطأ، أو null عند النجاح.
  final Future<String?> Function(List<String> values) action;

  @override
  State<_PwDialog> createState() => _PwDialogState();
}

class _PwDialogState extends State<_PwDialog> {
  late final List<TextEditingController> _c = [for (final _ in widget.labels) TextEditingController()];
  String? _err;

  @override
  void dispose() {
    for (final c in _c) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _ok() async {
    final e = await widget.action([for (final c in _c) c.text]);
    if (!mounted) return;
    if (e != null) {
      setState(() => _err = e);
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _c.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _c[i],
                  obscureText: true,
                  autofocus: i == 0,
                  decoration: InputDecoration(labelText: widget.labels[i]),
                ),
              ),
            if (_err != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(_err!, style: const TextStyle(color: Colors.redAccent)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('إلغاء', 'Cancel'))),
        FilledButton(onPressed: _ok, child: Text(tr('حفظ', 'Save'))),
      ],
    );
  }
}

Future<void> showPasswordSettings(BuildContext context) async {
  final s = AppSettings.I;
  final cur = tr('كلمة السر الحالية', 'Current password');
  final nw = tr('كلمة السر الجديدة', 'New password');
  final cf = tr('تأكيد كلمة السر', 'Confirm password');
  final wrong = tr('كلمة السر الحالية غير صحيحة', 'Current password is wrong');
  final short = tr('٤ أحرف على الأقل', 'At least 4 characters');
  final mismatch = tr('كلمتا السر غير متطابقتين', 'Passwords do not match');

  if (!s.hasPassword) {
    await showDialog<bool>(
      context: context,
      builder: (_) => _PwDialog(
        title: tr('تعيين كلمة سر', 'Set a password'),
        labels: [nw, cf],
        action: (v) async {
          if (v[0].length < 4) return short;
          if (v[0] != v[1]) return mismatch;
          await s.setPassword(v[0]);
          return null;
        },
      ),
    );
    return;
  }

  final act = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(tr('كلمة سر التطبيق', 'App password')),
      children: [
        SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'change'), child: Text(tr('تغيير كلمة السر', 'Change password'))),
        SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'remove'), child: Text(tr('إزالة كلمة السر', 'Remove password'))),
      ],
    ),
  );
  if (act == null || !context.mounted) return;

  if (act == 'change') {
    await showDialog<bool>(
      context: context,
      builder: (_) => _PwDialog(
        title: tr('تغيير كلمة السر', 'Change password'),
        labels: [cur, nw, cf],
        action: (v) async {
          if (!s.verify(v[0])) return wrong;
          if (v[1].length < 4) return short;
          if (v[1] != v[2]) return mismatch;
          await s.setPassword(v[1]);
          return null;
        },
      ),
    );
  } else {
    await showDialog<bool>(
      context: context,
      builder: (_) => _PwDialog(
        title: tr('إزالة كلمة السر', 'Remove password'),
        labels: [cur],
        action: (v) async {
          if (!s.verify(v[0])) return wrong;
          await s.clearPassword();
          return null;
        },
      ),
    );
  }
}
