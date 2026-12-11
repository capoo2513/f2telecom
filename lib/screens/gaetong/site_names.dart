import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ============================================================
// 공정파일 국소명 목록 (엑셀 '공정경로' 시트 → 매크로 → Firebase SiteNames → 여기)
//  - SiteNames/_index 의 docs 에 적힌 문서들의 names 를 합쳐서 씀
//  - _index.updatedAt 이 바뀌었을 때만 다시 받음 (나머지는 휴대폰에 저장해 둔 목록)
// ============================================================
class SiteNameService {
  static const _kList = 'site_names_v1';
  static const _kAt = 'site_names_at_v1';
  static List<String>? _cache;

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    _cache ??= (prefs.getStringList(_kList) ?? const <String>[]);
    try {
      final col = FirebaseFirestore.instance.collection('SiteNames');
      final idx = await col.doc('_index').get();
      final data = idx.data();
      if (data == null) return _cache!;
      final at = data['updatedAt'];
      final stamp = at is Timestamp ? at.millisecondsSinceEpoch.toString() : jsonEncode(at?.toString());
      if (stamp == prefs.getString(_kAt) && _cache!.isNotEmpty) return _cache!;
      final ids = ((data['docs'] as List?) ?? const []).map((e) => e.toString()).toList();
      final seen = <String>{};
      final out = <String>[];
      for (final id in ids) {
        final d = await col.doc(id).get();
        for (final n in ((d.data()?['names'] as List?) ?? const [])) {
          final s = n.toString().trim();
          if (s.isNotEmpty && seen.add(s)) out.add(s);
        }
      }
      _cache = out;
      await prefs.setStringList(_kList, out);
      await prefs.setString(_kAt, stamp);
    } catch (_) {
      // 인터넷이 안 되면 저장해 둔 목록으로
    }
    return _cache!;
  }

  static String _norm(String s) => s.replaceAll(RegExp(r'[\s()\[\]_\-·.]'), '').toLowerCase();

  /// 입력한 글자가 들어간 국소명 (앞부분이 맞는 것 먼저, 최대 max 개)
  /// 임시 국소명은 목록에서 뺌: [ ] 대괄호가 있거나 '26년2차' 처럼 연도로 시작하는 이름
  static final _yearName = RegExp(r'(^|[\s_(])\d{2}년');
  static bool isTemp(String n) => n.contains('[') || n.contains(']') || _yearName.hasMatch(n);

  static List<String> search(List<String> all, String q, {int max = 30}) {
    final k = _norm(q);
    if (k.isEmpty) return const [];
    final head = <String>[], mid = <String>[];
    for (final n in all) {
      if (isTemp(n)) continue;
      final x = _norm(n);
      if (x.startsWith(k)) {
        head.add(n);
      } else if (x.contains(k)) {
        mid.add(n);
      }
    }
    return groupBySite([...head, ...mid]).take(max).toList();
  }

  /// 같은 국소(장비 글자·번호를 뗀 이름)끼리 붙여서: 101동옥상 AAUD_1, AAUD_2, DBRRU, LRRU → 그다음 102동옥상 …
  ///   국소 순서는 처음 나온 순서, 국소 안에서는 5G(AAU→PRU→GIRO) → 4G(RRU→MIBOS) → 번호 순
  static List<String> groupBySite(List<String> list) {
    final order = <String, int>{};
    for (final n in list) {
      order.putIfAbsent(siteBase(n), () => order.length);
    }
    const rank = {'5G AAU': 0, '5G PRU': 1, '5G GIRO': 2, '4G RRU': 3, '4G MIBOS': 4};
    int num(String n) => int.tryParse(RegExp(r'_(\d+)').firstMatch(n.substring(n.length - _tailLen(n)))?.group(1) ?? '') ?? 0;
    final out = List<String>.of(list);
    out.sort((a, b) {
      final g = order[siteBase(a)]!.compareTo(order[siteBase(b)]!);
      if (g != 0) return g;
      final t = (rank[typeOf(a)] ?? 9).compareTo(rank[typeOf(b)] ?? 9);
      if (t != 0) return t;
      final e = _eqOf(a).compareTo(_eqOf(b));
      if (e != 0) return e;
      return num(a).compareTo(num(b));
    });
    return out;
  }

  static int _tailLen(String n) => _tail.firstMatch(n.trim())?.group(0)?.length ?? 0;
  static String _eqOf(String n) => _eqTail.firstMatch(n.trim().replaceAll(_tail, ''))?.group(0)?.toUpperCase() ?? '';

  /// 국소 이름 (끝의 _번호와 장비 글자를 뗀 것, 앞 괄호는 그대로)
  static String siteBase(String n) {
    final s = n.trim().replaceAll(_tail, '');
    return s.replaceFirst(_eqTail, '').trim();
  }


  // ---------------- 장비 구분 (국소명 끝 글자로) ----------------
  //  끝의 _1, _1_2 같은 번호를 떼고 본 장비 글자
  static final _tail = RegExp(r'(_\d+)+$');
  static String _body(String name) => name.trim().replaceAll(_tail, '');

  /// '5G AAU' / '5G PRU' / '5G GIRO' / '4G RRU' / '4G MIBOS' / null(모름)
  static String? typeOf(String name) {
    final b = _body(name).toUpperCase();
    if (RegExp(r'(GIRO|GSS)(-[A-Z0-9]+)?$').hasMatch(b)) return '5G GIRO'; // GSS-A 등
    if (RegExp(r'AAU[A-Z]?$').hasMatch(b)) return '5G AAU';
    if (RegExp(r'PRU$').hasMatch(b)) return '5G PRU'; // PRU, LPRU
    if (RegExp(r'RRU(M|\(\d?B\d+\))?$').hasMatch(b)) return '4G RRU'; // RRU, DBRRU, RRUM, RRU(B1), RRU(3B7), LRRU
    if (RegExp(r'(MTR\(B7\)|MI\(3B7\)|MTAD|IRBD|IRCT|IRQ|MI|MT)$').hasMatch(b)) return '4G MIBOS';
    return null;
  }

  /// 사진 폴더 이름 (휴대폰 갤러리 DCIM/F2개통/<여기>, 실사는 F2실사/<여기>)
  ///   장비별로 밴드에 따로 올리므로 폴더도 장비별: 줄인 이름 + 끝 장비 글자 (번호 _1 _2 는 뺌)
  ///   1) 앞의 (주)(LSK)(아)(공동K) 같은 괄호 글자 빼기
  ///   2) 끝의 _1 _2 번호는 빼고, 장비 글자(AAUD, GSS-A, LRRU, DBRRU(B3) …)는 떼어 두었다가 다시 붙임
  ///   3) 가운데 이름이 12자보다 길면: 처음 나오는 숫자(동 번호 등) 앞 3글자부터 (최소 8글자)
  ///      숫자가 없으면 뒤 10자 → 동·층(B1,B2) 특징은 남김
  ///   예) (주)(LSK)의왕센트라인데시앙104동B1GSS-A → 데시앙104동B1GSS-A
  ///       (아)이천자이더리체104동AAUD_1 → 이천자이더리체104동AAUD
  static String folderName(String station) {
    final orig = station.split('\n').first.trim();
    var s = orig.replaceFirst(RegExp(r'^(\s*[(\[][^)\]]*[)\]])+'), '');
    s = s.replaceAll(_tail, '');
    final eq = _eqTail.firstMatch(s)?.group(0) ?? '';
    var body = s.substring(0, s.length - eq.length).replaceAll(RegExp(r'^[\s_\-]+|[\s_\-]+$'), '');
    if (body.isEmpty) return orig;
    final chars = body.runes.toList();
    if (chars.length > 12) {
      final m = RegExp(r'\d').firstMatch(body);
      var from = chars.length - 10;
      if (m != null) {
        final d = body.substring(0, m.start).runes.length;
        // 숫자 앞 3글자부터, 단 너무 짧아지지 않게 최소 8글자는 남김
        from = d - 3;
        if (from > chars.length - 8) from = chars.length - 8;
      }
      if (from < 0) from = 0;
      body = String.fromCharCodes(chars.sublist(from));
    }
    return '$body$eq'; // 끝 번호(_1, _2 …)는 뺌: 같은 국소의 1·2·3·4 는 한 밴드 글이라 한 폴더
  }

  static final _eqTail = RegExp(
      r'(AAU[A-Z]?|L?PRU|GIRO|GSS(-[A-Z0-9]+)?|(DB|L)?RRU(M|\(\d?B\d+\))?|MTR\(B7\)|MI\(3B7\)|MTAD|IRBD|IRCT|IRQ|MI|MT)$',
      caseSensitive: false);

  /// 번호만 다른 같은 국소는 한 줄로: AAU 종류와 LPRU 만
  ///   가좌리새터말전주AAUD_1 + _2 → 가좌리새터말전주AAUD_1_2
  static final _mergeable = RegExp(r'^(.*(?:AAU[A-Z]?|LPRU))((?:_\d+)+)$', caseSensitive: false);

  static List<String> mergeLines(List<String> lines) {
    final out = <String>[];
    final at = <String, int>{}; // 본 이름 → out 의 자리
    final nums = <String, List<int>>{};
    for (final raw in lines) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      final m = _mergeable.firstMatch(l);
      if (m == null) {
        if (!out.contains(l)) out.add(l);
        continue;
      }
      final base = m.group(1)!;
      final ns = m.group(2)!.split('_').where((e) => e.isNotEmpty).map(int.parse);
      if (!at.containsKey(base)) {
        at[base] = out.length;
        out.add(base);
        nums[base] = [];
      }
      for (final n in ns) {
        if (!nums[base]!.contains(n)) nums[base]!.add(n);
      }
    }
    for (final e in at.entries) {
      final ns = nums[e.key]!..sort();
      out[e.value] = '${e.key}_${ns.join('_')}';
    }
    return out;
  }
}
