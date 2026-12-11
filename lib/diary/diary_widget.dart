// [다이어리 위젯] 위젯이 그릴 자료를 폰에 저장하고, 위젯을 다시 그리게 함 (2026-11-16)
//  - 전체·팀 구분(담당 표기)과 반복 일정 펼치기를 여기서 미리 해서 넘김 → 위젯(안드로이드 쪽)은 그리기만
//  - 범위: 두 달 전 ~ 여섯 달 뒤. 앱·다이어리·위젯 창을 열 때마다 새로 저장
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'diary_models.dart';
import 'diary_store.dart';

class DiaryWidgetSync {
  static const _channel = MethodChannel('f2telecom/diary_widget');
  static const _kData = 'diary_widget_data';
  static Timer? _timer;
  static bool _busy = false;
  static bool _again = false;

  /// 잠시 뒤에 한 번만 저장 (연달아 바뀔 때 여러 번 하지 않게)
  static void schedule() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () => push());
  }

  /// 위젯만 다시 그리기
  static Future<void> redraw() async {
    try {
      await _channel.invokeMethod('update');
    } catch (_) {}
  }

  /// 알림 허용 묻기 (알림이 있는 일정을 저장할 때)
  static Future<void> askNotify() async {
    try {
      await _channel.invokeMethod('askNotify');
    } catch (_) {}
  }

  /// 화면 없이 실행된 일정 받기가 끝났음을 알림
  static Future<void> bgDone() async {
    try {
      await _channel.invokeMethod('bgDone');
    } catch (_) {}
  }

  /// 알림이 있는 일정을 저장할 때: 알림 허용을 묻고, 정확한 시각 알람이 꺼져 있으면 설정으로 안내
  static Future<void> ensureAlarmPermissions(BuildContext context) async {
    await askNotify();
    bool exact = true;
    try {
      exact = (await _channel.invokeMethod('exactState')) == true;
    } catch (_) {}
    if (exact || !context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('알림을 정확한 시각에 받으려면'),
        content: const Text("휴대폰 설정에서 '알람 및 리마인더'를 허용해 주세요.\n허용하지 않으면 알림이 몇 분 늦게 올 수 있습니다."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('나중에')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('설정 열기')),
        ],
      ),
    );
    if (go == true) {
      try {
        await _channel.invokeMethod('openExactSettings');
      } catch (_) {}
    }
  }

  /// 자동 갱신 시간인지: 평일(공휴일 제외) 08시~18시
  ///  공휴일은 지난번에 저장해 둔 위젯 자료의 빨간 날짜로 판단
  static Future<bool> inAutoHours() async {
    final n = DateTime.now();
    if (n.weekday > DateTime.friday) return false;
    if (n.hour < 8 || n.hour > 18) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kData);
      if (raw != null) {
        final red = (jsonDecode(raw) as Map<String, dynamic>)['red'];
        if (red is List && red.contains(ymd(n))) return false;
      }
    } catch (_) {}
    return true;
  }

  /// 앱 본 화면 열기 (위젯 창에서 로그인이 필요할 때)
  static Future<void> openApp() async {
    try {
      await _channel.invokeMethod('openApp');
    } catch (_) {}
  }

  /// 위젯·알림 자료를 새로 만들어 저장.
  ///  서버 읽기는 '바뀐 일정 확인'(바뀐 게 없으면 1건)뿐이고, 나머지는 폰에 저장된 자료로 만듦
  static Future<void> push() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      final pf = await DiaryStore.loadProfile();
      if (pf == null) return; // 로그아웃 상태: 저장해 둔 자료를 그대로 둠
      final st = await DiaryStore.loadSettings();
      final now = dayOnly(DateTime.now());
      final from = DateTime(now.year, now.month - 2, 1);
      final to = DateTime(now.year, now.month + 7, 0);

      // 바뀐 일정만 서버에서 받아 폰에 저장 (바뀐 게 없으면 1건만 읽힘). 그다음은 폰 저장분으로 그림
      if (pf.canSeeTeam) await DiaryStore.syncTeam();

      // 전체·팀 일정: [내 팀이면 1, 글자]
      final days = <String, List<List<dynamic>>>{};
      if (pf.canSeeTeam) {
        final cached = await DiaryStore.teamFromCache(from, to);
        cached.forEach((day, items) {
          // 0 = 전체 색 / 1 = 내 팀 (보이지 않는 줄은 빼고 넘김)
          final list = <List<dynamic>>[];
          for (final it in items) {
            final k = pf.kindOf(it);
            if (k >= 0) list.add([k, it.text]);
          }
          if (list.isNotEmpty) days[day] = list;
        });
      }

      // 공휴일
      final red = <String>[];
      final blue = <String>[];
      for (int y = from.year; y <= to.year; y++) {
        final h = await DiaryStore.loadHolidays(y);
        red.addAll(h['red']!);
        blue.addAll(h['blue']!);
      }

      // 내 일정: 회차별로 펼침 [시작일, 종료일, 제목]
      final mine = <List<String>>[];
      final seen = <String>{};
      final evs = await DiaryStore.loadMine();
      for (final e in evs) {
        for (DateTime d = from; !d.isAfter(to); d = addDays(d, 1)) {
          final os = e.occurrenceOn(d);
          if (os == null) continue;
          if (seen.add('${e.id}_${ymd(os)}')) {
            mine.add([ymd(os), ymd(addDays(os, e.spanDays)), e.title]);
          }
        }
      }

      // 알림: 앞으로 한 달 안에 시작하는 회차 (종일 일정은 오전 9시 기준)
      final alarms = <Map<String, dynamic>>[];
      final nowTs = DateTime.now();
      for (final e in evs) {
        if (e.alarm < 0) continue;
        for (int k = 0; k <= 32; k++) {
          final d = addDays(now, k);
          final os = e.occurrenceOn(d);
          if (os == null || ymd(os) != ymd(d)) continue; // 그 날 시작하는 회차만
          int h = 9, mi = 0;
          if (!e.allDay) {
            final p = e.startTime.split(':');
            if (p.length == 2) {
              h = int.tryParse(p[0]) ?? 9;
              mi = int.tryParse(p[1]) ?? 0;
            }
          }
          final at = DateTime(d.year, d.month, d.day, h, mi).subtract(Duration(minutes: e.alarm));
          if (!at.isAfter(nowTs)) continue;
          alarms.add({
            'at': at.millisecondsSinceEpoch,
            'title': e.title,
            'body': '${d.month}월 ${d.day}일 (${weekName(d)}) ${e.allDay ? '종일' : fmtTime(e.startTime)}',
            'day': ymd(d),
          });
        }
      }
      alarms.sort((a, b) => (a['at'] as int).compareTo(b['at'] as int));
      try {
        await _channel.invokeMethod('setAlarms', jsonEncode(alarms.take(60).toList()));
      } catch (_) {}

      final data = {
        'gen': DateTime.now().millisecondsSinceEpoch,
        'canTeam': pf.canSeeTeam,
        'st': {
          'dark': st.dark,
          'alpha': st.alpha,
          'size': st.size,
          'all': st.allColor & 0xFFFFFF,
          'team': st.teamColor & 0xFFFFFF,
          'my': st.myColor & 0xFFFFFF,
          'ws': st.weekStart,
          'first': st.first, // 일정 표시 순서 (0 전체 / 1 팀 / 2 내 일정 먼저)
        },
        'red': red,
        'blue': blue,
        'days': days,
        'mine': mine,
      };
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kData, jsonEncode(data));

      await redraw();
    } catch (_) {
      // 위젯 자료 저장 실패는 앱 사용에 영향 없음
    } finally {
      _busy = false;
      if (_again) {
        _again = false;
        schedule();
      }
    }
  }
}
