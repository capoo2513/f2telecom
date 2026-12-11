// [다이어리] 자료 모양과 규칙 (2026-11-16)
//  - 전체/팀 일정: 엑셀이 올린 CalendarData/{yyyy-MM-dd} 를 읽기만 함
//  - 내 일정: diary/{uid}/events/{id} (본인만 — 보안 규칙으로 막음)
//  - 팀 판정: 담당 칸을 쉼표로 나눠서 내 표기(이름·팀)와 정확히 같거나 '전원' 이면 내 팀 일정
import 'package:flutter/material.dart';

String two(int n) => n.toString().padLeft(2, '0');
String ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
DateTime dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

DateTime? parseYmd(String? s) {
  if (s == null || s.length < 10) return null;
  final y = int.tryParse(s.substring(0, 4));
  final m = int.tryParse(s.substring(5, 7));
  final d = int.tryParse(s.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

const List<String> kWeekNames = ['일', '월', '화', '수', '목', '금', '토'];
String weekName(DateTime d) => kWeekNames[d.weekday % 7];

/// "08:00" → "오전 8:00"
String fmtTime(String t) {
  final p = t.split(':');
  if (p.length != 2) return '';
  final h = int.tryParse(p[0]);
  if (h == null) return '';
  return '${h < 12 ? '오전' : '오후'} ${h % 12 == 0 ? 12 : h % 12}:${p[1]}';
}

/// 엑셀 일정 한 줄 (전체/팀)
class TeamItem {
  final String text;
  final String name; // 담당 칸
  final bool afterGap; // 빈 줄 아래쪽에 적힌 일정 (전체에는 안 나오고, 담당 본인에게만 보임)
  const TeamItem(this.text, this.name, {this.afterGap = false});
}

/// 엑셀이 올린 하루치 14칸 → 다이어리에 보여 줄 일정 (2026-11-16 규칙)
///  1) 담당 칸(이름·팀)이 있는 줄만 일정으로 봄 — 담당이 없는 줄과 괄호 메모 줄은 제외
///  2) 위에서부터 이어지다가 빈 줄이 나오면, 그 아래 줄은 '빈 줄 아래' 일정
///     → 일반 사용자에게는 안 보이고, 관리자(모든 일정 보기)에게만 보임
///  3) 취소된 일정(엑셀에서 내용 칸 바탕 빨강·글자 흰색)은 다이어리·위젯에 안 보임 (2026-11-28)
///     → 엑셀(일정 메뉴)에서만 확인. 완료(노랑 65535) 등 다른 색은 그대로 보임
List<TeamItem> parseTeamItems(dynamic items) {
  final list = <TeamItem>[];
  if (items is! List) return list;
  bool started = false;
  bool gap = false;
  for (final it in items) {
    if (it is! Map) continue;
    final text = (it['text'] ?? '').toString().trim();
    final name = (it['name'] ?? '').toString().trim();
    if (text.isEmpty && name.isEmpty) {
      if (started) gap = true;
      continue;
    }
    started = true;
    if (isCancelledItem(it)) continue; // 취소 일정: 빈 줄로 치지는 않고(아래 일정 구분 유지) 숨기기만
    if (name.isEmpty) continue;
    if (!isScheduleLine(text)) continue;
    list.add(TeamItem(text, name, afterGap: gap));
  }
  return list;
}

/// 취소된 일정: 엑셀 내용 칸 바탕색 255(빨강) + 글자색 16777215(흰색)
///  (엑셀 UploadDateToFirebase 가 내용 칸의 Interior.Color → bg, Font.Color → font 로 올림)
const int kCancelBg = 255;
const int kCancelFont = 16777215;
bool isCancelledItem(Map it) {
  final bg = int.tryParse((it['bg'] ?? '').toString());
  final font = int.tryParse((it['font'] ?? '').toString());
  return bg == kCancelBg && font == kCancelFont;
}

/// 메모 줄(괄호로 시작) · 구분선 · 빈 줄은 일정으로 보지 않음
bool isScheduleLine(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  if (t.startsWith('(') || t.startsWith('（')) return false;
  if (RegExp(r'^[-=_~·\s]+$').hasMatch(t)) return false;
  return true;
}

/// 다이어리에 보일 담당 표기 (관리자가 사용자 관리 > 다이어리 표시 이름 에서 바꾸기 전 기본값)
///  일반 사용자의 다이어리에는 담당 칸에 이 중 하나가 있는 일정만 보임 ('전원'은 항상)
const List<String> kDefaultKnownKeys = [
  '권오찬', '오찬',
  '조성훈', '성훈', '김태원', '태원', 'F2',
  '박필수', '필수', '문병건', '병건', '1팀',
  '김성웅', '성웅', '정회민', '회민', 'URM',
  '전원',
];

/// 내 팀 판정 규칙
class TeamRule {
  final List<String> keys; // 예: [조성훈, 성훈, F2]
  final bool blankIsMine; // 담당 칸이 빈 일정도 내 팀으로 (관리자)
  const TeamRule(this.keys, this.blankIsMine);

  static List<String> defaultKeys(String name) {
    final n = name.trim();
    if (n.isEmpty) return [];
    return n.length >= 3 ? [n, n.substring(1)] : [n];
  }

  static List<String> parseKeys(String raw) => raw
      .split(RegExp(r'[,，/]'))
      .map(_clean)
      .where((e) => e.isNotEmpty)
      .toList();

  static String _clean(String s) => s.replaceAll(RegExp(r'[\s.·]'), '');

  /// 담당 칸에 '보일 표기 목록'(이름·팀·전원) 중 하나가 있는지
  static bool hasKnown(String nameCell, Set<String> known) {
    final ks = known.map((k) => _clean(k).toLowerCase()).toSet();
    for (final t in parseKeys(nameCell)) {
      if (t == '전원' || ks.contains(t.toLowerCase())) return true;
    }
    return false;
  }

  bool matches(String nameCell) {
    final toks = parseKeys(nameCell);
    if (toks.isEmpty) return blankIsMine;
    for (final t in toks) {
      if (t == '전원') return true;
      for (final k in keys) {
        if (_clean(k).toLowerCase() == t.toLowerCase()) return true;
      }
    }
    return false;
  }
}

/// 내 일정
class PersonalEvent {
  String id;
  String title;
  bool allDay;
  DateTime start; // 날짜만
  DateTime end; // 날짜만 (start 이상)
  String startTime; // "HH:mm" (종일이면 '')
  String endTime;
  String repeat; // none / daily / weekly / monthly / yearly
  DateTime? until; // 반복 종료일 (없으면 계속)
  int alarm; // 몇 분 전 (-1 = 알림 없음)
  List<String> skip; // "이 날짜만 삭제"한 회차의 시작 날짜

  PersonalEvent({
    this.id = '',
    this.title = '',
    this.allDay = false,
    required this.start,
    required this.end,
    this.startTime = '08:00',
    this.endTime = '09:00',
    this.repeat = 'none',
    this.until,
    this.alarm = -1,
    List<String>? skip,
  }) : skip = skip ?? [];

  int get spanDays => repeat == 'daily' ? 0 : daysBetween(start, end).clamp(0, 366).toInt();
  bool get isMultiDay => spanDays > 0;

  Map<String, dynamic> toMap() => {
        'title': title,
        'allDay': allDay,
        'start': ymd(start),
        'end': ymd(end),
        'startTime': allDay ? '' : startTime,
        'endTime': allDay ? '' : endTime,
        'repeat': repeat,
        'until': until == null ? '' : ymd(until!),
        'alarm': alarm,
        'skip': skip,
      };

  static PersonalEvent? fromMap(String id, Map<String, dynamic> m) {
    final s = parseYmd(m['start']?.toString());
    if (s == null) return null;
    final e = parseYmd(m['end']?.toString()) ?? s;
    return PersonalEvent(
      id: id,
      title: (m['title'] ?? '').toString(),
      allDay: m['allDay'] == true,
      start: s,
      end: e.isBefore(s) ? s : e,
      startTime: (m['startTime'] ?? '').toString(),
      endTime: (m['endTime'] ?? '').toString(),
      repeat: (m['repeat'] ?? 'none').toString(),
      until: parseYmd(m['until']?.toString()),
      alarm: (m['alarm'] is num) ? (m['alarm'] as num).toInt() : -1,
      skip: (m['skip'] is List) ? (m['skip'] as List).map((x) => x.toString()).toList() : [],
    );
  }

  PersonalEvent copy() => PersonalEvent.fromMap(id, toMap())!;

  /// 날짜 d 에 걸치는 회차의 시작 날짜 (없으면 null)
  DateTime? occurrenceOn(DateTime day) {
    final d = dayOnly(day);
    if (d.isBefore(start)) return null;
    final span = spanDays;
    DateTime? os;
    switch (repeat) {
      case 'daily':
        os = d;
        break;
      case 'weekly':
        final off = daysBetween(start, d) % 7;
        if (off <= span) os = addDays(d, -off);
        break;
      case 'monthly':
        for (int k = 0; k >= -1 && os == null; k--) {
          final c = DateTime(d.year, d.month + k, start.day);
          if (c.day != start.day) continue; // 그 달에 없는 날짜(31일 등)
          if (!c.isBefore(start) && !d.isBefore(c) && daysBetween(c, d) <= span) os = c;
        }
        break;
      case 'yearly':
        for (int k = 0; k >= -1 && os == null; k--) {
          final c = DateTime(d.year + k, start.month, start.day);
          if (c.day != start.day) continue; // 2월 29일
          if (!c.isBefore(start) && !d.isBefore(c) && daysBetween(c, d) <= span) os = c;
        }
        break;
      default:
        if (!d.isAfter(end)) os = start;
    }
    if (os == null) return null;
    if (repeat != 'none' && until != null && os.isAfter(until!)) return null;
    if (skip.contains(ymd(os))) return null;
    return os;
  }

  /// "11/9~11/11 · 오전 8:00~오전 9:00 · 매주 반복 · 알림 10분 전"
  String infoText() {
    final parts = <String>[];
    if (isMultiDay) parts.add('${start.month}/${start.day}~${end.month}/${end.day}');
    if (allDay) {
      parts.add('종일');
    } else if (startTime.isNotEmpty) {
      parts.add(endTime.isEmpty ? fmtTime(startTime) : '${fmtTime(startTime)}~${fmtTime(endTime)}');
    }
    final r = kRepeatNames[repeat] ?? '';
    if (r.isNotEmpty && repeat != 'none') {
      parts.add(until == null ? r : '$r (${until!.year}.${until!.month}.${until!.day}까지)');
    }
    final a = kAlarmNames[alarm] ?? '';
    if (alarm >= 0 && a.isNotEmpty) parts.add('알림 $a');
    return parts.join(' · ');
  }
}

const Map<String, String> kRepeatNames = {
  'none': '반복 안 함',
  'daily': '매일 반복',
  'weekly': '매주 반복',
  'monthly': '매월 반복',
  'yearly': '매년 반복',
};
const Map<int, String> kAlarmNames = {
  -1: '알림 없음',
  0: '정시',
  10: '10분 전',
  30: '30분 전',
  60: '1시간 전',
  1440: '하루 전',
};

/// 반복 종료 선택지: (이름, 몇 개월 뒤) — 0 = 계속
const List<MapEntry<String, int>> kUntilChoices = [
  MapEntry('계속 반복', 0),
  MapEntry('1개월 후까지', 1),
  MapEntry('3개월 후까지', 3),
  MapEntry('6개월 후까지', 6),
  MapEntry('1년 후까지', 12),
  MapEntry('2년 후까지', 24),
];

/// 색상 선택지
const List<MapEntry<String, int>> kPalette = [
  MapEntry('보라', 0xFF6A4FD0),
  MapEntry('파랑', 0xFF2563C9),
  MapEntry('분홍', 0xFFC2317A),
  MapEntry('초록', 0xFF2E7D32),
  MapEntry('주황', 0xFFB3590A),
  MapEntry('청록', 0xFF2A7A74),
];

/// 사용자별 설정 (폰에 저장)
class DiarySettings {
  bool dark = true;
  int alpha = 0; // 위젯 배경 투명도 0~60 (%)
  int size = 1; // 0 작게 / 1 보통 / 2 크게
  int allColor = 0xFF2A7A74;
  int teamColor = 0xFF2563C9;
  int myColor = 0xFF6A4FD0;
  int weekStart = 0; // 0 일요일 / 1 월요일
  int defAlarm = -1;
  bool showAll = true;
  bool showTeam = true;
  bool showMine = true;
  String view = 'month';
  int first = 0; // 먼저(위에) 보일 일정: 0 전체 먼저 / 1 팀 먼저 / 2 내 일정 먼저 (2026-11-28)

  /// 일정 종류(0 전체 / 1 팀 / 2 내)의 표시 순위 — 작을수록 위·앞
  ///  전체 먼저: 전체→팀→내 / 팀 먼저: 팀→내→전체 / 내 일정 먼저: 내→팀→전체
  static const List<List<int>> kOrders = [[0, 1, 2], [1, 2, 0], [2, 1, 0]];
  int rankOf(int kind) {
    final r = kOrders[first.clamp(0, 2)].indexOf(kind);
    return r < 0 ? 9 : r;
  }

  /// 설정한 순서로 정렬 (같은 종류끼리는 원래 순서 유지)
  List<DayEntry> sortEntries(List<DayEntry> list) {
    final idx = List<int>.generate(list.length, (i) => i);
    idx.sort((a, b) {
      final r = rankOf(list[a].kind) - rankOf(list[b].kind);
      return r != 0 ? r : a - b;
    });
    return [for (final i in idx) list[i]];
  }

  Map<String, dynamic> toMap() => {
        'dark': dark, 'alpha': alpha, 'size': size,
        'allColor': allColor, 'teamColor': teamColor, 'myColor': myColor,
        'weekStart': weekStart, 'defAlarm': defAlarm,
        'showAll': showAll, 'showTeam': showTeam, 'showMine': showMine, 'view': view,
        'first': first,
      };

  static DiarySettings fromMap(Map<String, dynamic> m) {
    final s = DiarySettings();
    int i(String k, int d) => (m[k] is num) ? (m[k] as num).toInt() : d;
    bool b(String k, bool d) => (m[k] is bool) ? m[k] as bool : d;
    s.dark = b('dark', s.dark);
    s.alpha = i('alpha', s.alpha);
    s.size = i('size', s.size).clamp(0, 2).toInt();
    s.allColor = i('allColor', s.allColor);
    s.teamColor = i('teamColor', s.teamColor);
    s.myColor = i('myColor', s.myColor);
    s.weekStart = i('weekStart', s.weekStart) == 1 ? 1 : 0;
    s.defAlarm = i('defAlarm', s.defAlarm);
    s.showAll = b('showAll', s.showAll);
    s.showTeam = b('showTeam', s.showTeam);
    s.showMine = b('showMine', s.showMine);
    s.first = i('first', s.first).clamp(0, 2).toInt();
    final v = (m['view'] ?? 'month').toString();
    s.view = (v == 'week' || v == 'day') ? v : 'month';
    return s;
  }
}

/// 화면 색 (어둡게/밝게)
class DiaryColors {
  final Color bg, text, sub, line, tabBg, tabOn, sun, sat, todayBg, todayText, selBorder, chipOff;
  const DiaryColors._(this.bg, this.text, this.sub, this.line, this.tabBg, this.tabOn, this.sun, this.sat,
      this.todayBg, this.todayText, this.selBorder, this.chipOff);

  static const dark = DiaryColors._(
      Color(0xFF1B2632), Colors.white, Color(0xFFC9D6E2), Color(0xFF3A4B5C), Color(0xFF101820),
      Color(0xFF3A4B5C), Color(0xFFFF8A8A), Color(0xFF7FB4FF), Colors.white, Color(0xFF1B2632),
      Color(0xFFC9D6E2), Color(0xFF8A9AA9));
  static const light = DiaryColors._(
      Colors.white, Color(0xFF1B2632), Color(0xFF4A5A69), Color(0xFFD3DAE1), Color(0xFFE4E9EE),
      Colors.white, Color(0xFFC62828), Color(0xFF1558B0), Color(0xFF1B2632), Colors.white,
      Color(0xFF4A5A69), Color(0xFF7A8996));
}

/// 달력에 그릴 일정 한 개 (하루 안)
class DayEntry {
  final String text;
  final int kind; // 0 전체 / 1 팀 / 2 내
  final String who; // 담당 (전체·팀)
  final PersonalEvent? event; // 내 일정이면
  final DateTime? occStart; // 내 일정 회차 시작일
  const DayEntry(this.text, this.kind, {this.who = '', this.event, this.occStart});
}
