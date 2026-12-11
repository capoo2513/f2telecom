// [다이어리 위젯] 위젯에서 날짜를 누르면 바탕화면 위에 뜨는 작은 창 (2026-11-16)
//  - 앱 본 화면(로그인·생체인식)을 거치지 않음. 위젯을 쓰는 것도 접속으로 인정(5일 기준이 다시 시작)
//  - 이미 자동 로그아웃된 상태면 로그인 안내만 보여 줌
//  - mode=day: 그 날짜의 일정 보기 + 내 일정 추가·수정·삭제 / mode=full: 다이어리 화면(설정 등)
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import '../services/phone_auth_service.dart';
import 'diary_event_form.dart';
import 'diary_models.dart';
import 'diary_screen.dart';
import 'diary_store.dart';
import 'diary_widget.dart';
import '../screens/schedule_screen.dart';

class DiaryPopupApp extends StatelessWidget {
  final String route;
  const DiaryPopupApp({super.key, required this.route});

  @override
  Widget build(BuildContext context) {
    final q = Uri.tryParse(route)?.queryParameters ?? const <String, String>{};
    final mode = q['mode'] ?? 'day';
    final date = parseYmd(q['date']) ?? dayOnly(DateTime.now());
    return MaterialApp(
      title: 'F2 다이어리',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(primarySwatch: Colors.indigo, useMaterial3: true),
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [Locale('ko', 'KR'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _PopupGate(mode: mode, date: date),
    );
  }
}

bool _dirty = false; // 이 창에서 내 일정을 바꿨는지
bool _closing = false;

/// 창 닫기. 일정을 바꿨으면 위젯 자료를 먼저 저장하고(최대 4초) 닫음 — 닫히면 저장이 끊기기 때문
Future<void> _closePopup() async {
  if (_closing) return;
  _closing = true;
  if (_dirty) {
    try {
      await DiaryWidgetSync.push().timeout(const Duration(seconds: 4));
    } catch (_) {}
  }
  SystemNavigator.pop();
}

class _PopupGate extends StatefulWidget {
  final String mode;
  final DateTime date;
  const _PopupGate({required this.mode, required this.date});

  @override
  State<_PopupGate> createState() => _PopupGateState();
}

class _PopupGateState extends State<_PopupGate> {
  bool? _ok; // null = 확인 중

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    bool ok = false;
    try {
      ok = FirebaseAuth.instance.currentUser != null && await PhoneAuthService.isSessionValid();
      if (ok) await PhoneAuthService.markLoggedIn(); // 위젯 사용도 접속으로 인정
    } catch (_) {}
    if (!mounted) return;
    setState(() => _ok = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_ok == null) {
      return const Scaffold(backgroundColor: Colors.transparent, body: SizedBox());
    }
    if (_ok == false) {
      return _Shell(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('로그인이 필요합니다',
                style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('오랫동안 접속하지 않아 로그아웃되었습니다.\n앱을 열어 로그인한 뒤 다시 눌러 주세요.',
                style: TextStyle(color: Color(0xFFC9D6E2), fontSize: 14, height: 1.5)),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => SystemNavigator.pop(),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF8A9AA9))),
                  child: const Text('닫기', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    await DiaryWidgetSync.openApp();
                    SystemNavigator.pop();
                  },
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF1B2632)),
                  child: const Text('앱 열기', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ]),
          ],
        ),
      );
    }
    if (widget.mode == 'full') {
      // 설정 등은 다이어리 화면 전체를 띄움 (뒤로 가면 바탕화면으로)
      return PopScope(
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) DiaryWidgetSync.push();
        },
        child: const DiaryScreen(),
      );
    }
    return _DayPopup(date: widget.date);
  }
}

/// 바탕화면이 비쳐 보이는 배경 + 아래쪽 카드. 카드 밖을 누르면 닫힘
class _Shell extends StatelessWidget {
  final Widget child;
  final Color color;
  const _Shell({required this.child, this.color = const Color(0xFF1B2632)});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePopup,
              child: const ColoredBox(color: Color(0x66000000)),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(16),
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.72),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(22)),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayPopup extends StatefulWidget {
  final DateTime date;
  const _DayPopup({required this.date});

  @override
  State<_DayPopup> createState() => _DayPopupState();
}

class _DayPopupState extends State<_DayPopup> {
  DiarySettings s = DiarySettings();
  DiaryProfile? profile;
  bool _loading = true;
  List<TeamItem> team = [];
  List<PersonalEvent> mine = [];
  StreamSubscription? _teamSub;
  StreamSubscription? _mineSub;

  DiaryColors get c => s.dark ? DiaryColors.dark : DiaryColors.light;
  DateTime get d => widget.date;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final st = await DiaryStore.loadSettings();
    final pf = await DiaryStore.loadProfile();
    if (!mounted) return;
    setState(() {
      s = st;
      profile = pf;
      _loading = false;
    });
    _mineSub = DiaryStore.watchMine().listen((list) {
      if (mounted) setState(() => mine = list);
    }, onError: (_) {});
    if (pf != null && pf.canSeeTeam) {
      _teamSub = DiaryStore.watchTeam(d, d).listen((m) {
        if (mounted) setState(() => team = m[ymd(d)] ?? []);
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _teamSub?.cancel();
    _mineSub?.cancel();
    super.dispose();
  }

  Color _kindColor(int kind) => Color(kind == 0 ? s.allColor : (kind == 1 ? s.teamColor : s.myColor));

  List<DayEntry> get _entries {
    final out = <DayEntry>[];
    final pf = profile;
    if (pf != null && pf.canSeeTeam) {
      for (final it in team) {
        final k = pf.kindOf(it); // 1 팀 / 0 전체 / -1 안 보임
        if (k < 0) continue;
        out.add(DayEntry(it.text, k, who: it.name));
      }
    }
    for (final e in mine) {
      final os = e.occurrenceOn(d);
      if (os != null) out.add(DayEntry(e.title, 2, event: e, occStart: os));
    }
    return s.sortEntries(out); // 설정의 '일정 표시 순서'
  }

  Future<void> _openForm({PersonalEvent? edit}) async {
    final result = await Navigator.push<PersonalEvent>(
      context,
      MaterialPageRoute(builder: (_) => DiaryEventForm(edit: edit, date: d)),
    );
    if (result == null) return;
    await DiaryStore.saveMine(result);
    if (result.alarm >= 0 && mounted) await DiaryWidgetSync.ensureAlarmPermissions(context); // 알림 허용 묻기
    _dirty = true;
    DiaryWidgetSync.push();
  }

  Future<void> _delete(DayEntry en) async {
    final e = en.event;
    if (e == null) return;
    if (e.repeat == 'none') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('일정 삭제'),
          content: Text('"${e.title}" 일정을 삭제할까요?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('삭제')),
          ],
        ),
      );
      if (ok == true) await DiaryStore.deleteMine(e.id);
    } else {
      final os = en.occStart ?? e.start;
      final pick = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('반복 일정입니다. 어떻게 삭제할까요?'),
          children: [
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'one'), child: const Text('이 날짜만 삭제')),
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'all'), child: const Text('반복 전체 삭제')),
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          ],
        ),
      );
      if (pick == 'one') await DiaryStore.skipOccurrence(e, os);
      if (pick == 'all') await DiaryStore.deleteMine(e.id);
    }
    _dirty = true;
    DiaryWidgetSync.push();
  }

  Widget _card(DayEntry en) {
    const names = ['전체 일정', '팀 일정', '내 일정'];
    String kind = names[en.kind];
    if (en.kind == 2) {
      final info = en.event?.infoText() ?? '';
      if (info.isNotEmpty) kind = '$kind · $info';
    } else if (en.who.isNotEmpty) {
      kind = '$kind · 담당 ${en.who}';
    }
    final btn = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: const BorderSide(color: Colors.white),
      minimumSize: const Size(52, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(color: _kindColor(en.kind), borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kind, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text(en.text,
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold, height: 1.35)),
              ],
            ),
          ),
          if (en.kind == 2) ...[
            OutlinedButton(onPressed: () => _openForm(edit: en.event), style: btn, child: const Text('수정')),
            const SizedBox(width: 6),
            OutlinedButton(onPressed: () => _delete(en), style: btn, child: const Text('삭제')),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _entries;
    return _Shell(
      color: c.bg,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text('${d.month}월 ${d.day}일 (${weekName(d)})',
                    style: TextStyle(color: c.text, fontSize: 22, fontWeight: FontWeight.bold)),
              ),
              Text(_loading ? '불러오는 중' : '일정 ${list.length}건', style: TextStyle(color: c.sub, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: c.line),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 12),
              children: [
                for (final en in list) _card(en),
                if (list.isEmpty && !_loading)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text('이 날짜에는 일정이 없습니다.', style: TextStyle(color: c.sub, fontSize: 15)),
                  ),
              ],
            ),
          ),
          if (profile?.canEditTeam ?? false)
            TextButton.icon(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => ScheduleScreen(initialDate: d)));
                DiaryStore.notifyChanged();
                _dirty = true;
                DiaryWidgetSync.push();
              },
              icon: Icon(Icons.edit_calendar, color: c.sub, size: 20),
              label: Text('일정 메뉴에서 전체·팀 일정 수정', style: TextStyle(color: c.sub, fontSize: 14)),
            ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _closePopup,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: c.text,
                  side: BorderSide(color: c.chipOff),
                ),
                child: const Text('닫기', style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () => _openForm(),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: c.todayBg,
                  foregroundColor: c.todayText,
                ),
                child: const Text('내 일정 추가', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
