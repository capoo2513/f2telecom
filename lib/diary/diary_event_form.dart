// [다이어리] 내 일정 추가·수정 화면 (2026-11-16)
//  기본값: 시작=종료=선택한 날짜, 오전 8시~9시, 반복 안 함, 알림 없음(설정의 기본 알림)
//  시작 시간을 바꾸면 종료 = 시작+1시간, 시작 날짜를 바꾸면 종료 날짜도 같은 기간만큼 이동
import 'package:flutter/material.dart';
import 'diary_models.dart';

class DiaryEventForm extends StatefulWidget {
  final PersonalEvent? edit; // 수정이면 기존 일정
  final DateTime date; // 새 일정의 날짜
  final int defaultAlarm;
  const DiaryEventForm({super.key, this.edit, required this.date, this.defaultAlarm = -1});

  @override
  State<DiaryEventForm> createState() => _DiaryEventFormState();
}

class _DiaryEventFormState extends State<DiaryEventForm> {
  late PersonalEvent e;
  late TextEditingController _title;
  int _untilMonths = 0; // 0 계속 / -1 기존 종료일 유지 / n 개월 후
  String? _err;

  @override
  void initState() {
    super.initState();
    if (widget.edit != null) {
      e = widget.edit!.copy();
      if (e.startTime.isEmpty) e.startTime = '08:00';
      if (e.endTime.isEmpty) e.endTime = '09:00';
      _untilMonths = e.until == null ? 0 : -1;
    } else {
      final d = dayOnly(widget.date);
      e = PersonalEvent(start: d, end: d, alarm: widget.defaultAlarm);
    }
    if (!kAlarmNames.containsKey(e.alarm)) e.alarm = -1;
    if (!kRepeatNames.containsKey(e.repeat)) e.repeat = 'none';
    _title = TextEditingController(text: e.title);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  String _dateLabel(DateTime d) => '${d.year}. ${d.month}. ${d.day}. (${weekName(d)})';

  TimeOfDay _tod(String t) {
    final p = t.split(':');
    return TimeOfDay(hour: int.tryParse(p.first) ?? 8, minute: p.length > 1 ? (int.tryParse(p[1]) ?? 0) : 0);
  }

  String _hm(TimeOfDay t) => '${two(t.hour)}:${two(t.minute)}';

  Future<void> _pickDate(bool isStart) async {
    final init = isStart ? e.start : e.end;
    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040, 12, 31),
    );
    if (picked == null) return;
    setState(() {
      _err = null;
      if (isStart) {
        final span = daysBetween(e.start, e.end);
        e.start = dayOnly(picked);
        e.end = addDays(e.start, span < 0 ? 0 : span);
      } else {
        e.end = dayOnly(picked);
      }
    });
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _tod(isStart ? e.startTime : e.endTime),
    );
    if (picked == null) return;
    setState(() {
      _err = null;
      if (isStart) {
        e.startTime = _hm(picked);
        // 종료 = 시작 + 1시간 (밤 11시대면 23:59)
        e.endTime = picked.hour >= 23 ? '23:59' : '${two(picked.hour + 1)}:${two(picked.minute)}';
      } else {
        e.endTime = _hm(picked);
      }
    });
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _err = '일정 내용을 입력해 주세요.');
      return;
    }
    if (e.end.isBefore(e.start)) {
      setState(() => _err = '종료 날짜가 시작 날짜보다 빠릅니다.');
      return;
    }
    if (!e.allDay && !e.end.isAfter(e.start) && e.endTime.compareTo(e.startTime) < 0) {
      setState(() => _err = '종료 시간이 시작 시간보다 빠릅니다.');
      return;
    }
    e.title = title;
    if (e.repeat == 'none') {
      e.until = null;
    } else if (_untilMonths == 0) {
      e.until = null;
    } else if (_untilMonths > 0) {
      e.until = DateTime(e.start.year, e.start.month + _untilMonths, e.start.day);
    }
    // 날짜나 반복 방식이 바뀌면 '이 날짜만 삭제' 기록은 의미가 없어지므로 비움
    final old = widget.edit;
    if (old != null && (old.start != e.start || old.repeat != e.repeat)) e.skip = [];
    Navigator.pop(context, e);
  }

  Widget _box({required String label, required String value, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
        child: Text(value, style: const TextStyle(fontSize: 16)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.edit != null;
    final untilItems = <DropdownMenuItem<int>>[
      if (_untilMonths == -1 && e.until != null)
        DropdownMenuItem(value: -1, child: Text('${e.until!.year}. ${e.until!.month}. ${e.until!.day}. 까지')),
      for (final c in kUntilChoices) DropdownMenuItem(value: c.value, child: Text(c.key)),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? '내 일정 수정' : '내 일정 추가'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            autofocus: !isEdit,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: '일정 내용',
              hintText: '예: 차량 점검',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_err != null) setState(() => _err = null);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('하루 종일'),
            value: e.allDay,
            onChanged: (v) => setState(() {
              e.allDay = v;
              _err = null;
            }),
          ),
          Row(children: [
            Expanded(flex: 3, child: _box(label: '시작 날짜', value: _dateLabel(e.start), onTap: () => _pickDate(true))),
            if (!e.allDay) ...[
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _box(label: '시작 시간', value: fmtTime(e.startTime), onTap: () => _pickTime(true))),
            ],
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(flex: 3, child: _box(label: '종료 날짜', value: _dateLabel(e.end), onTap: () => _pickDate(false))),
            if (!e.allDay) ...[
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _box(label: '종료 시간', value: fmtTime(e.endTime), onTap: () => _pickTime(false))),
            ],
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: e.repeat,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '반복', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'none', child: Text('반복 안 함')),
                  DropdownMenuItem(value: 'daily', child: Text('매일')),
                  DropdownMenuItem(value: 'weekly', child: Text('매주')),
                  DropdownMenuItem(value: 'monthly', child: Text('매월')),
                  DropdownMenuItem(value: 'yearly', child: Text('매년')),
                ],
                onChanged: (v) => setState(() => e.repeat = v ?? 'none'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<int>(
                value: e.alarm,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '알림', border: OutlineInputBorder()),
                items: [
                  for (final a in kAlarmNames.entries) DropdownMenuItem(value: a.key, child: Text(a.value)),
                ],
                onChanged: (v) => setState(() => e.alarm = v ?? -1),
              ),
            ),
          ]),
          if (e.repeat != 'none') ...[
            const SizedBox(height: 14),
            DropdownButtonFormField<int>(
              value: _untilMonths,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '반복 종료', border: OutlineInputBorder()),
              items: untilItems,
              onChanged: (v) => setState(() => _untilMonths = v ?? 0),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: 12),
            Text(_err!, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 14)),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: const Text('닫기', style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: const Text('저장', style: TextStyle(fontSize: 16)),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
