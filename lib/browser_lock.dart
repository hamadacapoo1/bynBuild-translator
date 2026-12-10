import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'settings.dart' show tr, Sfx;

/// كلمة سر المتصفح: لا تُحفظ نصًّا، بل ناتج اشتقاق SHA-256 مكرّر مع ملح عشوائي.
class BrowserLock {
  static const _kHash = 'browser_pw_hash_v1';
  static const _kSalt = 'browser_pw_salt_v1';
  static const minLength = 4;

  static Future<bool> isSet() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(_kHash) ?? '').isNotEmpty;
  }

  static String _derive(String pw, List<int> salt) {
    var h = sha256.convert([...salt, ...utf8.encode(pw)]).bytes;
    for (var i = 0; i < 20000; i++) {
      h = sha256.convert([...h, ...salt]).bytes;
    }
    return base64Encode(h);
  }

  static Future<void> setPassword(String pw) async {
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    final p = await SharedPreferences.getInstance();
    await p.setString(_kSalt, base64Encode(salt));
    await p.setString(_kHash, _derive(pw, salt));
  }

  static Future<bool> verify(String pw) async {
    final p = await SharedPreferences.getInstance();
    final h = p.getString(_kHash);
    final s = p.getString(_kSalt);
    if (h == null || s == null) return false;
    final d = _derive(pw, base64Decode(s));
    if (d.length != h.length) return false;
    var diff = 0;
    for (var i = 0; i < d.length; i++) {
      diff |= d.codeUnitAt(i) ^ h.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<void> reset() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kHash);
    await p.remove(_kSalt);
  }
}

/// شاشة القفل: وضع "تعيين كلمة سر" لأول مرة، أو وضع "إدخال كلمة السر".
class BrowserLockView extends StatefulWidget {
  const BrowserLockView({
    super.key,
    required this.setup,
    required this.onDone,
    required this.onClose,
    required this.onForgot,
  });

  final bool setup;
  final VoidCallback onDone, onClose;
  final Future<void> Function() onForgot;

  @override
  State<BrowserLockView> createState() => _BrowserLockViewState();
}

class _BrowserLockViewState extends State<BrowserLockView> {
  // تبقى بين مرات القفل/الفتح حتى لا تُصفَّر المحاولات بمجرد إعادة بناء الشاشة
  static int _fails = 0;
  static DateTime? _until;

  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  bool _show = false, _busy = false;
  String? _err;
  Timer? _tick;

  int get _wait {
    final u = _until;
    if (u == null) return 0;
    final s = (u.difference(DateTime.now()).inMilliseconds / 1000).ceil();
    return s > 0 ? s : 0;
  }

  @override
  void initState() {
    super.initState();
    if (_wait > 0) _startTick();
  }

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_wait <= 0) t.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _p1.dispose();
    _p2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _wait > 0) return;
    final a = _p1.text;
    if (widget.setup) {
      if (a.length < BrowserLock.minLength) {
        setState(() => _err = tr('كلمة السر لازم تكون ${BrowserLock.minLength} أحرف على الأقل', 'The password must be at least ${BrowserLock.minLength} characters'));
        return;
      }
      if (a != _p2.text) {
        setState(() => _err = tr('كلمتا السر غير متطابقتين', 'Passwords do not match'));
        return;
      }
      setState(() {
        _busy = true;
        _err = null;
      });
      await BrowserLock.setPassword(a);
      _fails = 0;
      _until = null;
      widget.onDone();
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final ok = await BrowserLock.verify(a);
    if (!mounted) return;
    if (ok) {
      _fails = 0;
      _until = null;
      widget.onDone();
      return;
    }
    _fails++;
    if (_fails >= 5) {
      _until = DateTime.now().add(Duration(seconds: 30 * (_fails - 4)));
      _startTick();
    }
    setState(() {
      _busy = false;
      _err = tr('كلمة السر غير صحيحة', 'Wrong password');
      _p1.clear();
    });
  }

  Future<void> _forgot() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('نسيت كلمة السر؟', 'Forgot the password?')),
        content: Text(
          tr('لا يمكن استرجاعها. لو كمّلت هيتم مسح كل التابات المحفوظة وبيانات التصفح '
          '(الكوكيز وتسجيلات الدخول، بما فيها تسجيل دخول إنستجرام) ثم تعيّن كلمة سر جديدة.', 'It cannot be recovered. If you continue, all saved tabs and browsing data (cookies and logins, including the Instagram login) will be erased, then you set a new password.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('مسح وإعادة تعيين', 'Erase and reset'))),
        ],
      ),
    );
    if (yes == true) {
      _fails = 0;
      _until = null;
      await widget.onForgot();
    }
  }

  @override
  Widget build(BuildContext context) {
    final wait = _wait;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: tr('إغلاق', 'Close'),
          icon: const Icon(Icons.close_rounded),
          onPressed: widget.onClose,
        ),
        title: Text(tr('المتصفح', 'Browser'), style: TextStyle(fontSize: 16)),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.lock_rounded, size: 56, color: scheme.primary),
                  const SizedBox(height: 14),
                  Text(
                    widget.setup ? tr('عيّن كلمة سر للمتصفح', 'Set a browser password') : tr('المتصفح محمي بكلمة سر', 'The browser is password protected'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (widget.setup) ...[
                    const SizedBox(height: 6),
                    Text(
                      tr('هتحتاجها كل مرة تفتح فيها المتصفح، وبعد ما تسيب التطبيق أكتر من 30 ثانية.', 'You will need it every time you open the browser, and after leaving the app for more than 30 seconds.'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 22),
                  TextField(
                    controller: _p1,
                    obscureText: !_show,
                    autofocus: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    textInputAction: widget.setup ? TextInputAction.next : TextInputAction.done,
                    onSubmitted: (_) {
                      if (!widget.setup) _submit();
                    },
                    decoration: InputDecoration(
                      labelText: widget.setup ? tr('كلمة السر', 'Password') : tr('كلمة السر', 'Password'),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                        onPressed: () => setState(() => _show = !_show),
                      ),
                    ),
                  ),
                  if (widget.setup) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _p2,
                      obscureText: !_show,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: tr('أعد كتابة كلمة السر', 'Re-enter the password'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_err != null) ...[
                    const SizedBox(height: 10),
                    Text(_err!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
                  ],
                  if (wait > 0) ...[
                    const SizedBox(height: 10),
                    Text(
                      tr('محاولات كتير غلط. استنى $wait ثانية.', 'Too many wrong attempts. Wait $wait seconds.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.error),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: (_busy || wait > 0) ? null : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: _busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(widget.setup ? tr('حفظ وفتح المتصفح', 'Save and open the browser') : tr('فتح', 'Open')),
                    ),
                  ),
                  if (!widget.setup)
                    TextButton(onPressed: _forgot, child: Text(tr('نسيت كلمة السر؟', 'Forgot the password?'))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
