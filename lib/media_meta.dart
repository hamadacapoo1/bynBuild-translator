import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// اسم الفيديو وصورته المصغّرة (للقايمة المحفوظة).
typedef MediaMeta = ({String title, String thumb});

const _uaMobile = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
// فيسبوك وإنستجرام يعطيان وسوم og فقط لزاحف فيسبوك الرسمي
const _uaFb = 'facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uagent.php)';

String? _ytId(String url) => RegExp(r'(?:v=|youtu\.be/|/shorts/|/embed/|/live/)([A-Za-z0-9_-]{11})').firstMatch(url)?.group(1);

String _unesc(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

String? _meta(String html, List<String> keys) {
  for (final k in keys) {
    final a = RegExp('<meta[^>]+(?:property|name)=["\']' + k + '["\'][^>]*?content=["\']([^"\']*)["\']', caseSensitive: false).firstMatch(html);
    if (a != null && a.group(1)!.isNotEmpty) return _unesc(a.group(1)!);
    final b = RegExp('<meta[^>]+content=["\']([^"\']*)["\'][^>]*?(?:property|name)=["\']' + k + '["\']', caseSensitive: false).firstMatch(html);
    if (b != null && b.group(1)!.isNotEmpty) return _unesc(b.group(1)!);
  }
  return null;
}

String _cleanTitle(String t) {
  var s = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'\s*[|\-–]\s*(Facebook|YouTube|TikTok|Instagram)\s*$', caseSensitive: false), '').trim();
  return s.length > 100 ? s.substring(0, 100) : s;
}

Future<Map?> _getJson(String url) async {
  final r = await http.get(Uri.parse(url), headers: {'User-Agent': _uaMobile}).timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) return null;
  final j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
  return j is Map ? j : null;
}

/// يجلب اسم الفيديو وصورته المصغّرة من رابطه (يوتيوب، تيك توك، فيسبوك، إنستجرام، أو أي صفحة فيها وسوم og).
Future<MediaMeta?> fetchMediaMeta(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return null;
  final h = uri.host.toLowerCase();
  var title = '';
  var thumb = '';
  try {
    final id = (h.contains('youtube.com') || h == 'youtu.be') ? _ytId(url) : null;
    if (id != null) {
      thumb = 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
      try {
        final j = await _getJson('https://www.youtube.com/oembed?format=json&url=${Uri.encodeComponent('https://www.youtube.com/watch?v=$id')}');
        if (j != null) {
          title = '${j['title'] ?? ''}';
          final t = '${j['thumbnail_url'] ?? ''}';
          if (t.startsWith('http')) thumb = t;
        }
      } catch (_) {}
      return (title: _cleanTitle(title), thumb: thumb);
    }
    if (h.endsWith('tiktok.com')) {
      try {
        final j = await _getJson('https://www.tiktok.com/oembed?url=${Uri.encodeComponent(url)}');
        if (j != null) {
          title = '${j['title'] ?? ''}';
          final t = '${j['thumbnail_url'] ?? ''}';
          if (t.startsWith('http')) thumb = t;
        }
      } catch (_) {}
      if (title.isNotEmpty && thumb.isNotEmpty) return (title: _cleanTitle(title), thumb: thumb);
    }
    final fb = h.contains('facebook.com') || h == 'fb.watch' || h.contains('fb.com') || h.contains('instagram.com') || h == 'instagr.am';
    final r = await http.get(uri, headers: {
      'User-Agent': fb ? _uaFb : _uaMobile,
      'Accept-Language': 'en-US,en;q=0.9',
    }).timeout(const Duration(seconds: 15));
    if (r.statusCode == 200) {
      final html = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (thumb.isEmpty) thumb = _meta(html, ['og:image', 'og:image:secure_url', 'twitter:image']) ?? '';
      if (title.isEmpty) {
        title = _meta(html, ['og:title', 'twitter:title']) ?? RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false).firstMatch(html)?.group(1) ?? '';
        title = _unesc(title);
      }
    }
  } catch (_) {}
  if (!thumb.startsWith('http')) thumb = '';
  title = _cleanTitle(title);
  if (title.isEmpty && thumb.isEmpty) return null;
  return (title: title, thumb: thumb);
}
