// [다이어리] 월·주·일 달력 화면 (2026-11-16)
//  전체(시험팀 전체 일정) / 팀(내가 해당하는 일정) / 내(개인 일정) 를 한 달력에 색으로 구분
//  - 전체·팀 일정은 보기만 (엑셀에서 관리자만 수정), 내 일정만 추가·수정·삭제
//  - 일정 권한 2 미만이면 전체·팀 일정은 보이지 않고 내 일정만 사용
import 'dart:async';
import 'package:flutter/material.dart';
import 'diary_event_form.dart';
import 'diary_models.dart';
import 'diary_store.dart';
import 'diary_widget.dart';
import '../screens/schedule_screen.dart';

class DiaryScreen extends StatefulWidget {
  const DiaryScreen({super.key});

  @override
  State<DiaryScreen> createState() => _DiaryScreenState();
}

class _Seg {
  int start;
  int span = 1;
  final String text;
  final Color color;
  final int order;
  final bool multi;
  bool contL;
  bool contR = false;
  DateTime last;
  final DateTime? occEnd;
  int lane = 0;
  bool tall = false;
  _Seg(this.start, this.text, this.color, this.order, this.multi, this.contL, this.last, this.occEnd);
}

class _DiaryScreenState extends State<DiaryScreen> {
  DiarySettings s = DiarySettings();
  DiaryProfile? profile;
  bool _loading = true;
  DateTime sel = dayOnly(DateTime.now());
  Map<String, List<TeamItem>> team = {};
  List<PersonalEvent> mine = [];
  final Map<int, Map<String, Set<String>>> _holidays = {};
  StreamSubscription? _teamSub;
  StreamSubscription? _mineSub;
  String _teamKey = '';
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);

  DiaryColors get c => s.dark ? DiaryColors.dark : DiaryColors.light;
  bool get canTeam => profile?.canSeeTeam ?? false;
  DateTime get today => dayOnly(DateTime.now());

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
      _refresh(() => mine = list);
    }, onError: (_) {});
    _watchRange();
    DiaryWidgetSync.askNotify(); // 처음 열 때 알림 허용을 물어 둠 (이미 정했으면 창이 안 뜸)
  }

  @override
  void dispose() {
    _teamSub?.cancel();
    _mineSub?.cancel();
    _tick.dispose();
    super.dispose();
  }

  void _refresh(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
    _tick.value++;
    DiaryWidgetSync.schedule(); // 위젯에도 반영
  }

  /// 보고 있는 달(앞뒤 1주 포함)의 전체·팀 일정과 공휴일을 받아 둠
  void _watchRange() {
    final from = addDays(DateTime(sel.year, sel.month, 1), -7);
    final to = addDays(DateTime(sel.year, sel.month + 1, 0), 7);
    for (final y in {from.year, to.year}) {
      if (!_holidays.containsKey(y)) {
        _holidays[y] = {'red': <String>{}, 'blue': <String>{}};
        DiaryStore.loadHolidays(y).then((h) => _refresh(() => _holidays[y] = h));
      }
    }
    if (!canTeam) return;
    final key = ymd(from);
    if (key == _teamKey) return;
    _teamKey = key;
    _teamSub?.cancel();
    _teamSub = DiaryStore.watchTeam(from, to).listen((m) {
      _refresh(() => team = m);
    }, onError: (_) {});
  }

  void _saveSettings() {
    DiaryStore.saveSettings(s).then((_) => DiaryWidgetSync.schedule()); // 색·밝기 등은 위젯에도 반영
  }

  // ---------------- 일정 모으기 ----------------
  Color _kindColor(int kind) => Color(kind == 0 ? s.allColor : (kind == 1 ? s.teamColor : s.myColor));

  List<DayEntry> entriesOn(DateTime d) {
    final out = <DayEntry>[];
    final pf = profile;
    if (pf != null && pf.canSeeTeam) {
      for (final it in team[ymd(d)] ?? const <TeamItem>[]) {
        final k = pf.kindOf(it); // 1 팀 / 0 전체 / -1 안 보임
        if (k < 0) continue;
        if (k == 1 && s.showTeam) {
          out.add(DayEntry(it.text, 1, who: it.name));
        } else if (s.showAll) {
          out.add(DayEntry(it.text, 0, who: it.name));
        }
      }
    }
    if (s.showMine) {
      for (final e in mine) {
        final os = e.occurrenceOn(d);
        if (os != null) out.add(DayEntry(e.title, 2, event: e, occStart: os));
      }
    }
    return s.sortEntries(out); // 설정의 '일정 표시 순서'
  }

  Color _dateColor(DateTime d) {
    final h = _holidays[d.year];
    final k = ymd(d);
    if ((h != null && h['red']!.contains(k)) || d.weekday == DateTime.sunday) return c.sun;
    if ((h != null && h['blue']!.contains(k)) || d.weekday == DateTime.saturday) return c.sat;
    return c.text;
  }

  // ---------------- 이동 ----------------
  void _move(int delta) {
    setState(() {
      if (s.view == 'month') {
        final m = DateTime(sel.year, sel.month + delta, 1);
        sel = (m.year == today.year && m.month == today.month) ? today : m;
      } else {
        sel = addDays(sel, s.view == 'week' ? 7 * delta : delta);
      }
    });
    _watchRange();
  }

  void _goToday() {
    setState(() => sel = today);
    _watchRange();
  }

  DateTime _weekStart(DateTime d) {
    final dow = d.weekday % 7; // 일=0
    final back = (dow - s.weekStart + 7) % 7;
    return addDays(d, -back);
  }

  String get _title {
    if (s.view == 'month') return '${sel.year}년 ${sel.month}월';
    if (s.view == 'week') {
      final a = _weekStart(sel);
      final b = addDays(a, 6);
      return '${a.month}월 ${a.day}일 ~ ${b.month == a.month ? '' : '${b.month}월 '}${b.day}일';
    }
    return '${sel.month}월 ${sel.day}일 (${weekName(sel)})';
  }

  // ---------------- 날짜 누르기 ----------------
  void _tapDay(DateTime d) {
    setState(() => sel = d);
    _watchRange();
    if (entriesOn(d).isEmpty) {
      _openForm(date: d);
    } else {
      _showDaySheet(d);
    }
  }

  Future<void> _openForm({DateTime? date, PersonalEvent? edit}) async {
    final result = await Navigator.push<PersonalEvent>(
      context,
      MaterialPageRoute(
        builder: (_) => DiaryEventForm(edit: edit, date: date ?? sel),
      ),
    );
    if (result == null) return;
    await DiaryStore.saveMine(result);
    if (result.alarm >= 0 && mounted) await DiaryWidgetSync.ensureAlarmPermissions(context); // 알림 허용 묻기
    if (!mounted) return;
    setState(() => sel = result.start);
    _watchRange();
  }

  /// 관리자: 그 날짜의 일정 메뉴(전체·팀 일정 수정 화면) 열기. 고친 내용은 다이어리·위젯에 바로 반영됨
  void _openSchedule(DateTime d) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => ScheduleScreen(initialDate: d)))
        .then((_) => DiaryStore.notifyChanged()); // 고친 내용은 폰 저장분에 이미 반영됨
  }

  Future<void> _deleteEntry(DayEntry en) async {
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
      return;
    }
    final os = en.occStart ?? e.start;
    final pick = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('반복 일정입니다. 어떻게 삭제할까요?'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('${e.title} · ${os.month}월 ${os.day}일'),
          ),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'one'), child: const Text('이 날짜만 삭제')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'all'), child: const Text('반복 전체 삭제')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        ],
      ),
    );
    if (pick == 'one') await DiaryStore.skipOccurrence(e, os);
    if (pick == 'all') await DiaryStore.deleteMine(e.id);
  }

  void _showDaySheet(DateTime d) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.bg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
          child: ValueListenableBuilder<int>(
            valueListenable: _tick,
            builder: (_, __, ___) {
              final list = entriesOn(d);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Text('${d.month}월 ${d.day}일 (${weekName(d)})',
                              style: TextStyle(color: c.text, fontSize: 24, fontWeight: FontWeight.bold)),
                        ),
                        Text('일정 ${list.length}건', style: TextStyle(color: c.sub, fontSize: 13)),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: c.line),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final en in list) _entryCard(en),
                        if (list.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text('이 날짜에는 일정이 없습니다.', style: TextStyle(color: c.sub, fontSize: 15)),
                          ),
                      ],
                    ),
                  ),
                  if (profile?.canEditTeam ?? false)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openSchedule(d);
                      },
                      icon: Icon(Icons.edit_calendar, color: c.sub, size: 20),
                      label: Text('일정 메뉴에서 전체·팀 일정 수정', style: TextStyle(color: c.sub, fontSize: 14)),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Row(children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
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
                          onPressed: () {
                            Navigator.pop(ctx);
                            _openForm(date: d);
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            backgroundColor: c.todayBg,
                            foregroundColor: c.todayText,
                          ),
                          child: const Text('내 일정 추가', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ]),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 일정 한 개 (확대 보기 · 일 단위 화면)
  Widget _entryCard(DayEntry en) {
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
                    style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold, height: 1.35)),
              ],
            ),
          ),
          if (en.kind == 2) ...[
            OutlinedButton(onPressed: () => _openFormFromSheet(en), style: btn, child: const Text('수정')),
            const SizedBox(width: 6),
            OutlinedButton(onPressed: () => _deleteEntry(en), style: btn, child: const Text('삭제')),
          ],
        ],
      ),
    );
  }

  void _openFormFromSheet(DayEntry en) {
    // 확대 보기(아래 창)가 떠 있으면 닫고 수정 화면으로
    if (ModalRoute.of(context)?.isCurrent == false) Navigator.of(context).pop();
    _openForm(edit: en.event);
  }

  // ---------------- 설정 ----------------
  void _showSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        void apply(VoidCallback fn) {
          setState(fn);
          setSheet(() {});
          _saveSettings();
        }

        Widget choice<T>(String label, T value, T current, void Function(T) onPick) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(label: Text(label), selected: value == current, onSelected: (_) => onPick(value)),
            );
        Widget colors(String title, int current, void Function(int) onPick) {
          final name = kPalette.firstWhere((p) => p.value == current, orElse: () => const MapEntry('', 0)).key;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$title: $name', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            Row(children: [
              for (final p in kPalette)
                Semantics(
                  label: p.key,
                  button: true,
                  selected: p.value == current,
                  child: InkWell(
                    onTap: () => onPick(p.value),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 46,
                      height: 46,
                      margin: const EdgeInsets.only(right: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: p.value == current ? const Color(0xFF1B2632) : Colors.transparent, width: 3),
                      ),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: Color(p.value)),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
          ]);
        }

        Widget head(String t) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            );

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                const Text('다이어리 설정', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                head('화면 모드'),
                Row(children: [
                  choice<bool>('어둡게', true, s.dark, (v) => apply(() => s.dark = v)),
                  choice<bool>('밝게', false, s.dark, (v) => apply(() => s.dark = v)),
                ]),
                const SizedBox(height: 14),
                head('주 시작 요일'),
                Row(children: [
                  choice<int>('일요일', 0, s.weekStart, (v) => apply(() => s.weekStart = v)),
                  choice<int>('월요일', 1, s.weekStart, (v) => apply(() => s.weekStart = v)),
                ]),
                const SizedBox(height: 14),
                head('일정 글자 크기'),
                Row(children: [
                  choice<int>('작게', 0, s.size, (v) => apply(() => s.size = v)),
                  choice<int>('보통', 1, s.size, (v) => apply(() => s.size = v)),
                  choice<int>('크게', 2, s.size, (v) => apply(() => s.size = v)),
                ]),
                if (canTeam) ...[
                  const SizedBox(height: 14),
                  head('일정 표시 순서 (다이어리·위젯에서 위에 먼저 보일 일정)'),
                  Row(children: [
                    choice<int>('전체 먼저', 0, s.first, (v) => apply(() => s.first = v)),
                    choice<int>('팀 먼저', 1, s.first, (v) => apply(() => s.first = v)),
                    choice<int>('내 일정 먼저', 2, s.first, (v) => apply(() => s.first = v)),
                  ]),
                ],
                const SizedBox(height: 14),
                head('위젯 배경 투명도 ${s.alpha}% (바탕화면이 비쳐 보이는 정도)'),
                Slider(
                  value: s.alpha.clamp(0, 60).toDouble(),
                  min: 0,
                  max: 60,
                  divisions: 6,
                  label: '${s.alpha}%',
                  onChanged: (v) => apply(() => s.alpha = v.round()),
                ),
                colors('내 일정 색상', s.myColor, (v) => apply(() => s.myColor = v)),
                if (canTeam) colors('팀 일정 색상', s.teamColor, (v) => apply(() => s.teamColor = v)),
                if (canTeam) colors('전체 일정 색상', s.allColor, (v) => apply(() => s.allColor = v)),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: const Text('완료', style: TextStyle(fontSize: 16)),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  // ---------------- 화면 ----------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('다이어리'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                children: [
                  _header(),
                  const SizedBox(height: 6),
                  _tabRow(),
                  const SizedBox(height: 8),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v < -200) _move(1);
                        if (v > 200) _move(-1);
                      },
                      child: s.view == 'month' ? _monthView() : (s.view == 'week' ? _weekView() : _dayView()),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        IconButton(
            onPressed: () => _move(-1),
            tooltip: '이전',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.chevron_left, color: c.text, size: 28)),
        // 연·월(또는 주·일) 제목: 남는 자리를 다 쓰고, 좁으면 글자를 줄여서 끝까지 보이게
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: Text(_title,
                maxLines: 1,
                style: TextStyle(color: c.text, fontSize: s.view == 'month' ? 20 : 17, fontWeight: FontWeight.bold)),
          ),
        ),
        IconButton(
            onPressed: () => _move(1),
            tooltip: '다음',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.chevron_right, color: c.text, size: 28)),
        const SizedBox(width: 4),
        InkWell(
          onTap: _goToday,
          borderRadius: BorderRadius.circular(8),
          child: Semantics(
            label: '오늘로 이동',
            button: true,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border.all(color: c.text, width: 2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('${today.day}',
                      style: TextStyle(color: c.text, fontSize: 12, fontWeight: FontWeight.bold, height: 1.0)),
                ),
              ),
            ),
          ),
        ),
        IconButton(onPressed: _showSettings, tooltip: '설정', icon: Icon(Icons.settings, color: c.text, size: 24)),
      ],
    );
  }

  Widget _tabRow() {
    Widget tab(String label, String key) {
      final on = s.view == key;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: InkWell(
            onTap: () {
              setState(() => s.view = key);
              _saveSettings();
              _watchRange();
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? c.tabOn : Colors.transparent, borderRadius: BorderRadius.circular(10)),
              child: Text(label,
                  style: TextStyle(color: on ? c.text : c.sub, fontSize: 14, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      );
    }

    Widget chip(String label, bool on, Color color, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Semantics(
          label: '$label 일정 보기',
          button: true,
          selected: on,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 44,
              child: Center(
                child: Container(
                  width: 46,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? color : Colors.transparent,
                    border: Border.all(color: on ? color : c.chipOff),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: ExcludeSemantics(
                    child: Text(label,
                        style: TextStyle(
                            color: on ? Colors.white : c.sub, fontSize: 14, fontWeight: FontWeight.bold, height: 1.0)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    void toggle(VoidCallback fn) {
      setState(fn);
      _tick.value++;
      _saveSettings();
    }

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: c.tabBg, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [tab('월', 'month'), tab('주', 'week'), tab('일', 'day')]),
          ),
        ),
        if (canTeam) chip('전체', s.showAll, Color(s.allColor), () => toggle(() => s.showAll = !s.showAll)),
        if (canTeam) chip('팀', s.showTeam, Color(s.teamColor), () => toggle(() => s.showTeam = !s.showTeam)),
        chip('내', s.showMine, Color(s.myColor), () => toggle(() => s.showMine = !s.showMine)),
      ],
    );
  }

  // ---------------- 월 ----------------
  Widget _monthView() {
    final first = DateTime(sel.year, sel.month, 1);
    final gridStart = _weekStart(first);
    final lastDay = DateTime(sel.year, sel.month + 1, 0);
    final weeks = ((daysBetween(gridStart, lastDay) + 1) / 7).ceil();
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.only(bottom: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(
            children: [
              for (int i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(kWeekNames[(i + s.weekStart) % 7],
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: (i + s.weekStart) % 7 == 0 ? c.sun : ((i + s.weekStart) % 7 == 6 ? c.sat : c.sub))),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(builder: (ctx, box) {
            final rowH = box.maxHeight / weeks;
            return Column(
              children: [
                for (int w = 0; w < weeks; w++)
                  SizedBox(height: rowH, child: _weekRow(addDays(gridStart, w * 7), box.maxWidth, rowH, first.month)),
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _weekRow(DateTime start, double width, double height, int month) {
    final fs = const [10.0, 11.0, 13.0][s.size];
    final laneH = fs + 6;
    const topPad = 32.0;
    final maxLanes = (((height - topPad) + 2) / (laneH + 2)).floor().clamp(1, 20).toInt();
    final cw = width / 7;

    // 1) 하루짜리는 칸 하나, 며칠짜리 내 일정은 이어진 막대로 묶기
    final raw = <_Seg>[];
    final open = <String, _Seg>{};
    for (int col = 0; col < 7; col++) {
      final d = addDays(start, col);
      final seen = <String>{};
      for (final en in entriesOn(d)) {
        final e = en.event;
        if (en.kind != 2 || e == null) {
          raw.add(_Seg(col, en.text, _kindColor(en.kind), en.kind, false, false, d, null));
          continue;
        }
        final os = en.occStart ?? e.start;
        final key = '${e.id}_${ymd(os)}';
        seen.add(key);
        final cur = open[key];
        if (cur != null) {
          cur.span++;
          cur.last = d;
        } else {
          final multi = e.isMultiDay;
          final sg = _Seg(col, en.text, _kindColor(2), 2, multi, multi && d.isAfter(os), d,
              multi ? addDays(os, e.spanDays) : null);
          open[key] = sg;
          raw.add(sg);
        }
      }
      open.removeWhere((k, _) => !seen.contains(k));
    }
    for (final r in raw) {
      if (r.multi && r.occEnd != null) r.contR = r.last.isBefore(r.occEnd!);
    }

    // 2) 줄(레인) 배정: 설정한 순서(전체/팀/내)가 먼저인 일정이 위 줄 → 그다음 긴 막대 먼저
    raw.sort((a, b) {
      final r = s.rankOf(a.order) - s.rankOf(b.order);
      if (r != 0) return r;
      if (a.span != b.span) return b.span - a.span;
      return a.start - b.start;
    });
    final lanes = <List<bool>>[];
    for (final r in raw) {
      int lane = 0;
      while (true) {
        if (lanes.length <= lane) lanes.add(List<bool>.filled(7, false));
        bool free = true;
        for (int k = r.start; k < r.start + r.span; k++) {
          if (lanes[lane][k]) free = false;
        }
        if (free) break;
        lane++;
      }
      for (int k = r.start; k < r.start + r.span; k++) {
        lanes[lane][k] = true;
      }
      r.lane = lane;
    }
    final hidden = List<int>.filled(7, 0);
    final shown = <_Seg>[];
    for (final r in raw) {
      if (r.lane >= maxLanes) {
        for (int k = r.start; k < r.start + r.span; k++) {
          hidden[k]++;
        }
        continue;
      }
      // 아래 줄이 비어 있는 하루짜리 일정은 두 줄까지
      if (!r.multi && r.lane + 1 < maxLanes) {
        if (lanes.length <= r.lane + 1) lanes.add(List<bool>.filled(7, false));
        if (!lanes[r.lane + 1][r.start]) {
          lanes[r.lane + 1][r.start] = true;
          r.tall = true;
        }
      }
      shown.add(r);
    }

    return Stack(
      children: [
        Row(
          children: [
            for (int col = 0; col < 7; col++) Expanded(child: _dayCell(addDays(start, col), month, hidden[col])),
          ],
        ),
        for (final r in shown)
          Positioned(
            left: r.start * cw + (r.contL ? 0 : 2),
            top: topPad + r.lane * (laneH + 2),
            width: r.span * cw - (r.contL ? 0 : 2) - (r.contR ? 0 : 2),
            height: r.tall ? laneH * 2 + 2 : laneH,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                alignment: r.multi ? Alignment.center : Alignment.topLeft,
                decoration: BoxDecoration(
                  color: r.color,
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(r.contL ? 0 : 4),
                    right: Radius.circular(r.contR ? 0 : 4),
                  ),
                ),
                child: Text(r.text,
                    maxLines: r.tall ? 2 : 1,
                    softWrap: r.tall,
                    overflow: TextOverflow.clip,
                    style: TextStyle(color: Colors.white, fontSize: fs, height: 1.25)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _dayCell(DateTime d, int month, int hidden) {
    final inMonth = d.month == month;
    final isToday = d == today;
    final isSel = d == sel;
    final count = entriesOn(d).length;
    return Semantics(
      label: '${d.month}월 ${d.day}일 ${weekName(d)}요일, 일정 $count건',
      button: true,
      child: InkWell(
        onTap: () => _tapDay(d),
        borderRadius: BorderRadius.circular(8),
        child: Opacity(
          opacity: inMonth ? 1 : 0.45,
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: isSel ? c.selBorder : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.only(top: 4),
            alignment: Alignment.topCenter,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Container(
                  constraints: const BoxConstraints(minWidth: 24),
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isToday ? c.todayBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: ExcludeSemantics(
                    child: Text('${d.day}',
                        style: TextStyle(
                            color: isToday ? c.todayText : _dateColor(d),
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            height: 1.0)),
                  ),
                ),
                if (hidden > 0)
                  Positioned(
                    right: 1,
                    top: 5,
                    child: ExcludeSemantics(
                      child: Text('+$hidden',
                          style: TextStyle(color: c.sub, fontSize: 10, fontWeight: FontWeight.bold, height: 1.4)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------- 주 ----------------
  Widget _weekView() {
    final start = _weekStart(sel);
    return Column(
      children: [
        for (int i = 0; i < 7; i++) Expanded(child: _weekListRow(addDays(start, i))),
      ],
    );
  }

  Widget _weekListRow(DateTime d) {
    final list = entriesOn(d);
    final isToday = d == today;
    return Semantics(
      label: '${d.month}월 ${d.day}일 ${weekName(d)}요일, 일정 ${list.length}건',
      button: true,
      child: InkWell(
        onTap: () => _tapDay(d),
        child: Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              SizedBox(
                width: 60,
                child: Row(children: [
                  Container(
                    constraints: const BoxConstraints(minWidth: 26),
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isToday ? c.todayBg : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text('${d.day}',
                        style: TextStyle(
                            color: isToday ? c.todayText : _dateColor(d),
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            height: 1.0)),
                  ),
                  const SizedBox(width: 6),
                  Text(weekName(d), style: TextStyle(color: _dateColor(d) == c.text ? c.sub : _dateColor(d), fontSize: 13)),
                ]),
              ),
              Expanded(
                child: ClipRect(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final en in list)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: _kindColor(en.kind), borderRadius: BorderRadius.circular(5)),
                          child: Text(en.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35)),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- 일 ----------------
  Widget _dayView() {
    final list = entriesOn(sel);
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: ListView(
        padding: const EdgeInsets.only(top: 10),
        children: [
          for (final en in list) _entryCard(en),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('이 날짜에는 일정이 없습니다.', style: TextStyle(color: c.sub, fontSize: 15)),
            ),
          if (profile?.canEditTeam ?? false)
            TextButton.icon(
              onPressed: () => _openSchedule(sel),
              icon: Icon(Icons.edit_calendar, color: c.sub, size: 20),
              label: Text('일정 메뉴에서 전체·팀 일정 수정', style: TextStyle(color: c.sub, fontSize: 14)),
            ),
          const SizedBox(height: 4),
          OutlinedButton(
            onPressed: () => _openForm(date: sel),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: c.text,
              side: BorderSide(color: c.chipOff),
            ),
            child: const Text('내 일정 추가', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }
}
