// [다이어리] 자료 읽기/쓰기 (2026-11-16, 2026-11-17 사용량 줄이기)
//  Firebase 무료 요금제(하루 읽기 5만 건) 안에서 쓰도록, 서버에서 읽는 것을 최소로 함
//  - 전체·팀 일정: 처음 한 번(그리고 일주일에 한 번) 범위를 받아 폰에 저장
//    그 뒤에는 '마지막으로 받은 시각 이후에 바뀐 날짜'만 받음 (바뀐 게 없으면 1건)
//    → 엑셀(mod_CalendarSyncAll)과 앱 일정 메뉴가 날짜마다 updatedAt(바뀐 시각)을 남김
//  - 화면은 항상 폰에 저장된 자료로 그림 (서버를 다시 읽지 않음)
//  - 내 일정: 폰에 저장된 것을 쓰고, 서버 확인은 하루 한 번
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'diary_models.dart';

class DiaryProfile {
  final String uid;
  final String name;
  final int scheduleScore; // 일정 권한 (2 이상이면 전체·팀 일정을 봄)
  final TeamRule rule; // 내 팀 표기
  final bool seeAll; // 관리자: 담당이 누구든, 빈 줄 아래 일정까지 모두 봄
  final Set<String> known; // 다이어리에 보일 담당 표기 목록 (일반 사용자)
  const DiaryProfile(this.uid, this.name, this.scheduleScore, this.rule, this.seeAll, this.known);
  bool get canSeeTeam => scheduleScore >= 2;
  bool get canEditTeam => scheduleScore >= 3; // 일정 메뉴에서 전체·팀 일정을 고칠 수 있는 권한

  /// 엑셀 일정 한 줄을 이 사람에게 어떻게 보여 줄지: 1 = 팀 색, 0 = 전체 색, -1 = 안 보임
  ///  - 관리자: 담당이 있는 줄은 모두 보임 (빈 줄 아래 포함). 내 표기면 팀 색
  ///  - 일반: 빈 줄 아래는 안 보임. 담당이 정해 둔 표기(이름·팀·전원) 중 하나여야 보임
  int kindOf(TeamItem it) {
    final my = rule.matches(it.name);
    if (seeAll) return my ? 1 : 0;
    if (it.afterGap) return -1;
    if (!TeamRule.hasKnown(it.name, known)) return -1;
    return my ? 1 : 0;
  }
}

class DiaryStore {
  static final _db = FirebaseFirestore.instance;
  static const _kSettings = 'diary_settings_v1';

  static String? get uid => FirebaseAuth.instance.currentUser?.uid;

  // 폰에 저장된 자료가 바뀌었을 때 화면·위젯에 알림
  static final StreamController<void> _changed = StreamController<void>.broadcast();
  static void notifyChanged() {
    Future.delayed(const Duration(milliseconds: 150), () => _changed.add(null));
  }

  /// 서버에서 읽을지: 마지막으로 서버에서 읽은 지 maxAge 가 지났으면 서버, 아니면 폰 저장분
  static Future<DocumentSnapshot<Map<String, dynamic>>> _getDoc(
      DocumentReference<Map<String, dynamic>> ref, String key, Duration maxAge) async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt('srv_$key') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < maxAge.inMilliseconds) {
      try {
        final c = await ref.get(const GetOptions(source: Source.cache));
        if (c.exists) return c;
      } catch (_) {}
    }
    final d = await ref.get();
    if (!d.metadata.isFromCache) await prefs.setInt('srv_$key', now);
    return d;
  }

  // ---------------- 내 정보 (이름 · 권한 · 팀 표기 · 보일 표기 목록) ----------------
  static Future<DiaryProfile?> loadProfile() async {
    final u = uid;
    if (u == null) return null;
    Map<String, dynamic> data = {};
    try {
      data = (await _getDoc(_db.collection('users').doc(u), 'user_$u', const Duration(hours: 12))).data() ?? {};
    } catch (_) {}
    final name = (data['name'] ?? '').toString();
    final scores = (data['access_scores'] is Map) ? data['access_scores'] as Map : {};
    final score = (scores['schedule'] is num) ? (scores['schedule'] as num).toInt() : 0;
    final rawKeys = (data['sched_keys'] ?? '').toString();
    final keys = rawKeys.trim().isEmpty ? TeamRule.defaultKeys(name) : TeamRule.parseKeys(rawKeys);
    // 관리자: 사용자 관리에서 '모든 일정 보기'를 켠 사람 (설정 전이면 role 이 admin 인 사람)
    final seeAll = data['sched_all'] is bool ? data['sched_all'] == true : data['role'] == 'admin';
    Set<String> known = kDefaultKnownKeys.toSet();
    try {
      final k = await _getDoc(_db.collection('diary_meta').doc('keys'), 'diary_keys', const Duration(hours: 12));
      final list = k.data()?['keys'];
      if (list is List && list.isNotEmpty) known = list.map((e) => e.toString()).toSet();
    } catch (_) {}
    return DiaryProfile(u, name, score, TeamRule(keys, false), seeAll, known);
  }

  // ---------------- 전체·팀 일정 (엑셀이 올린 CalendarData) ----------------
  static const _kCursor = 'cal_cursor_ms'; // 받은 일정 중 가장 늦게 바뀐 시각
  static const _kFullAt = 'cal_full_ms'; // 마지막으로 범위를 통째로 받은 때
  static const _kCheckAt = 'cal_check_ms'; // 마지막으로 바뀐 것을 확인한 때
  static const _kStamped = 'cal_stamped'; // 엑셀이 바뀐 시각을 남기는지 (수정된 매크로 적용 여부)
  static const _kMonths = 'cal_months'; // 서버에서 받아 둔 달 목록
  static const _overlapMs = 30 * 60 * 1000; // PC·서버 시계 차이 대비 30분 겹쳐서 확인
  static Future<void>? _syncing;

  static Query<Map<String, dynamic>> _range(DateTime from, DateTime to) => _db
      .collection('CalendarData')
      .where(FieldPath.documentId, isGreaterThanOrEqualTo: ymd(from))
      .where(FieldPath.documentId, isLessThanOrEqualTo: ymd(to));

  static int _stampOf(Map<String, dynamic> d) {
    final v = d['updatedAt'];
    return v is Timestamp ? v.millisecondsSinceEpoch : 0;
  }

  static List<String> _monthKeys(DateTime from, DateTime to) {
    final out = <String>[];
    for (var m = DateTime(from.year, from.month, 1); !m.isAfter(to); m = DateTime(m.year, m.month + 1, 1)) {
      out.add('${m.year}-${two(m.month)}');
    }
    return out;
  }

  /// 바뀐 일정만 서버에서 받아 폰에 저장. 자주 불러도 20분 안에는 다시 확인하지 않음 (force 면 바로)
  static Future<void> syncTeam({bool force = false}) {
    return _syncing ??= _syncTeam(force).whenComplete(() => _syncing = null);
  }

  static Future<void> _syncTeam(bool force) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // 위젯·작은 창·백그라운드가 같이 쓰므로 최신 값으로
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final today = dayOnly(DateTime.now());
    final cursor = prefs.getInt(_kCursor) ?? 0;
    final fullAt = prefs.getInt(_kFullAt) ?? 0;
    bool changed = false;
    try {
      if (cursor == 0 || nowMs - fullAt > 7 * 24 * 3600 * 1000) {
        // 처음, 또는 일주일에 한 번: 두 달 전 ~ 여섯 달 뒤를 통째로 받음
        final from = DateTime(today.year, today.month - 2, 1);
        final to = DateTime(today.year, today.month + 7, 0);
        final snap = await _range(from, to).get(const GetOptions(source: Source.server));
        int maxMs = 0;
        bool excel = prefs.getBool(_kStamped) ?? false;
        for (final d in snap.docs) {
          maxMs = math.max(maxMs, _stampOf(d.data()));
          if (d.data()['updatedBy'] == 'excel') excel = true;
        }
        await prefs.setInt(_kCursor, maxMs > 0 ? maxMs : nowMs);
        await prefs.setBool(_kStamped, excel);
        await prefs.setInt(_kFullAt, nowMs);
        await prefs.setInt(_kCheckAt, nowMs);
        final months = (prefs.getStringList(_kMonths) ?? []).toSet()..addAll(_monthKeys(from, to));
        await prefs.setStringList(_kMonths, months.toList());
        changed = true;
      } else if (force || nowMs - (prefs.getInt(_kCheckAt) ?? 0) > 20 * 60 * 1000) {
        if (prefs.getBool(_kStamped) ?? false) {
          // 마지막으로 받은 시각 이후에 바뀐 날짜만 (없으면 1건만 읽힘)
          final snap = await _db
              .collection('CalendarData')
              .where('updatedAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(cursor - _overlapMs))
              .get(const GetOptions(source: Source.server));
          int maxMs = cursor;
          for (final d in snap.docs) {
            maxMs = math.max(maxMs, _stampOf(d.data()));
          }
          await prefs.setInt(_kCursor, maxMs);
          changed = snap.docs.isNotEmpty;
        } else {
          // 엑셀 매크로가 아직 바뀐 시각을 남기지 않음: 앞으로 2주 치만 다시 받음
          final snap = await _range(today, addDays(today, 14)).get(const GetOptions(source: Source.server));
          for (final d in snap.docs) {
            if (d.data()['updatedBy'] == 'excel') {
              await prefs.setBool(_kStamped, true);
              await prefs.setInt(_kCursor, math.max(cursor, _stampOf(d.data())));
            }
          }
          changed = true;
        }
        await prefs.setInt(_kCheckAt, nowMs);
      }
    } catch (_) {
      // 인터넷이 안 되면 폰에 저장된 자료 그대로
    }
    if (changed) notifyChanged();
  }

  /// 보려는 달을 한 번도 서버에서 받은 적이 없으면 그 달만 받음 (예: 아주 지난 달)
  static Future<void> _ensureMonths(DateTime from, DateTime to) async {
    final prefs = await SharedPreferences.getInstance();
    final have = (prefs.getStringList(_kMonths) ?? []).toSet();
    final need = _monthKeys(from, to).where((k) => !have.contains(k)).toList();
    if (need.isEmpty) return;
    try {
      await _range(from, to).get(const GetOptions(source: Source.server));
      await prefs.setStringList(_kMonths, (have..addAll(need)).toList());
    } catch (_) {}
  }

  /// 폰에 저장된 일정만 읽음 (서버 읽기 없음). 결과: 날짜 → 일정 줄 목록
  static Future<Map<String, List<TeamItem>>> teamFromCache(DateTime from, DateTime to) async {
    final out = <String, List<TeamItem>>{};
    try {
      final snap = await _range(from, to).get(const GetOptions(source: Source.cache));
      for (final doc in snap.docs) {
        final list = parseTeamItems(doc.data()['items']);
        if (list.isNotEmpty) out[doc.id] = list;
      }
    } catch (_) {}
    return out;
  }

  /// from ~ to 날짜의 일정: 폰 저장분을 먼저 보여 주고, 바뀐 것을 받은 뒤 다시 보여 줌
  static Stream<Map<String, List<TeamItem>>> watchTeam(DateTime from, DateTime to) async* {
    yield await teamFromCache(from, to);
    await _ensureMonths(from, to);
    await syncTeam();
    yield await teamFromCache(from, to);
    await for (final _ in _changed.stream) {
      yield await teamFromCache(from, to);
    }
  }

  // ---------------- 공휴일 (엑셀 일정 시트 A열 색) ----------------
  /// 결과: {'red': {날짜...}, 'blue': {날짜...}} — 서버 확인은 하루 한 번
  static Future<Map<String, Set<String>>> loadHolidays(int year) async {
    final out = {'red': <String>{}, 'blue': <String>{}};
    try {
      final doc = await _getDoc(_db.collection('Holidays').doc('$year'), 'hol_$year', const Duration(hours: 24));
      final data = doc.data();
      if (data != null) {
        for (final k in ['red', 'blue']) {
          if (data[k] is List) out[k]!.addAll((data[k] as List).map((e) => e.toString()));
        }
      }
    } catch (_) {}
    return out;
  }

  // ---------------- 내 일정 ----------------
  static CollectionReference<Map<String, dynamic>>? _mine() {
    final u = uid;
    if (u == null) return null;
    return _db.collection('diary').doc(u).collection('events');
  }

  /// 내 일정 목록: 폰 저장분을 쓰고, 서버 확인은 하루 한 번 (다른 폰에서 고친 것 반영용)
  static Future<List<PersonalEvent>> loadMine({bool cacheOnly = false}) async {
    final c = _mine();
    if (c == null) return [];
    final prefs = await SharedPreferences.getInstance();
    final key = 'srv_mine_${uid ?? ''}';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    QuerySnapshot<Map<String, dynamic>>? snap;
    final useCache = cacheOnly || nowMs - (prefs.getInt(key) ?? 0) < 24 * 3600 * 1000;
    if (useCache) {
      try {
        snap = await c.get(const GetOptions(source: Source.cache));
      } catch (_) {}
    }
    if (snap == null || (!cacheOnly && snap.docs.isEmpty && (prefs.getInt(key) ?? 0) == 0)) {
      try {
        snap = await c.get();
        if (!snap.metadata.isFromCache) await prefs.setInt(key, nowMs);
      } catch (_) {}
    }
    final list = <PersonalEvent>[];
    for (final d in snap?.docs ?? const []) {
      final e = PersonalEvent.fromMap(d.id, d.data());
      if (e != null) list.add(e);
    }
    return list;
  }

  static Stream<List<PersonalEvent>> watchMine() async* {
    if (_mine() == null) return;
    yield await loadMine();
    await for (final _ in _changed.stream) {
      yield await loadMine(cacheOnly: true);
    }
  }

  /// 저장 (id 가 비어 있으면 새로 만듦). 인터넷이 없어도 폰에 먼저 저장되고 나중에 올라감
  static Future<void> saveMine(PersonalEvent e) async {
    final c = _mine();
    if (c == null) return;
    final data = e.toMap()..['updatedAt'] = FieldValue.serverTimestamp();
    final ref = e.id.isEmpty ? c.doc() : c.doc(e.id);
    e.id = ref.id;
    // 오프라인에서는 서버 응답을 기다리면 끝나지 않으므로 기다리지 않음
    ref.set(data).catchError((_) {});
    notifyChanged();
  }

  static Future<void> deleteMine(String id) async {
    final c = _mine();
    if (c == null || id.isEmpty) return;
    c.doc(id).delete().catchError((_) {});
    notifyChanged();
  }

  /// 반복 일정에서 이 날짜(회차)만 삭제
  static Future<void> skipOccurrence(PersonalEvent e, DateTime occStart) async {
    final c = _mine();
    if (c == null || e.id.isEmpty) return;
    c.doc(e.id).update({
      'skip': FieldValue.arrayUnion([ymd(occStart)]),
      'updatedAt': FieldValue.serverTimestamp(),
    }).catchError((_) {});
    notifyChanged();
  }

  // ---------------- 설정 (폰에 저장) ----------------
  static Future<DiarySettings> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kSettings);
      if (raw != null) return DiarySettings.fromMap(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return DiarySettings();
  }

  static Future<void> saveSettings(DiarySettings s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kSettings, jsonEncode(s.toMap()));
    } catch (_) {}
  }
}
