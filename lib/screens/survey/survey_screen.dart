import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:csv/csv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:photo_manager/photo_manager.dart';

import 'survey_templates.dart';
import 'survey_photo_service.dart';
import 'survey_camera_screen.dart';
import 'survey_draft_store.dart';
import 'record_list_sheet.dart';
import 'photo_viewer_page.dart';
import 'app_gallery_page.dart';
import 'gallery_move_store.dart';
import '../gaetong/site_names.dart' show SiteNameService;
import '../gaetong/gaetong_store.dart' show CenterService;

const _bandGreen = Color(0xFF00A032);

// 국소명은 여러 줄로 넣을 수 있음 (예: 청화아파트WRU / (아)(캠)청화아파트AAUE_1 ...)
//  - 사진 폴더·파일명은 첫 줄 이름
//  - 화면 위쪽·임시저장 목록은 '첫 줄 외 N'
//  - 밴드 본문은 모든 줄
List<String> _stationLines(String s) =>
    s.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
String _firstStation(String s) {
  final l = _stationLines(s);
  return l.isEmpty ? '' : l.first;
}
String _shortStation(String s) {
  final l = _stationLines(s);
  if (l.isEmpty) return '';
  return l.length > 1 ? '${l.first} 외 ${l.length - 1}' : l.first;
}

// ==================================================================
// 1. 실사 시작 화면 : 임시저장 목록 → 국소명 → 층 → 상면/입전 → 4G/5G
// ==================================================================
class SurveyStartScreen extends StatefulWidget {
  const SurveyStartScreen({super.key});

  @override
  State<SurveyStartScreen> createState() => _SurveyStartScreenState();
}

class _SurveyStartScreenState extends State<SurveyStartScreen> {
  final Map<String, String> _addressByName = {};
  final _stationCtrl = TextEditingController();
  final _floorCtrl = TextEditingController();
  String _kind = ''; // 상면 / 입전 / 집중통 / 일반 ('' = 첫 화면: 실사 종류 고르기)
  SurveyTemplate? _selected;
  List<SurveyDraft> _drafts = [];
  List<String> _centerNames = []; // 엑셀 통합국 시트 E열 중심국명 (Firebase CenterData)
  final _stationFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _loadAddresses();
    _loadDrafts();
    // 국소명 자동완성용 중심국 목록 (실패해도 직접 입력은 가능)
    CenterService.load(force: true).then((list) {
      if (mounted) setState(() => _centerNames = list.map((c) => c.name).toList());
    }).catchError((_) {});
    _stationFocus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  /// 입력한 글자가 들어간 중심국명 (띄어쓰기·대소문자 무시, 앞부분 일치 먼저, 최대 8개)
  List<String> _centerMatches() {
    String norm(String x) => x.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    // 리모트·일반 실사는 자동완성 없음 (직접 입력)
    if (!(_selected?.autoName ?? false)) return [];
    final last = _stationCtrl.text;
    final q = norm(last);
    if (q.isEmpty) return [];
    final hit = _centerNames.where((n) => norm(n).contains(q)).toList();
    if (hit.length == 1 && hit.first == last.trim()) return []; // 이미 골랐음
    hit.sort((a, b) {
      final pa = norm(a).startsWith(q) ? 0 : 1, pb = norm(b).startsWith(q) ? 0 : 1;
      return pa != pb ? pa - pb : a.compareTo(b);
    });
    return hit.take(8).toList();
  }

  @override
  void dispose() {
    _stationCtrl.dispose();
    _stationFocus.dispose();
    _floorCtrl.dispose();
    super.dispose();
  }

  // 주소록 CSV에서 주소만 찾아 쓰기 (국소명이 정확히 같을 때 본문에 주소 표시)
  Future<void> _loadAddresses() async {
    try {
      String csvString;
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/addresses.csv');
      if (await file.exists()) {
        csvString = await file.readAsString();
      } else {
        csvString = await rootBundle.loadString('assets/addresses.csv');
      }
      final rows = const CsvToListConverter().convert(csvString);
      if (rows.isNotEmpty) rows.removeAt(0);
      for (final r in rows) {
        if (r.isEmpty) continue;
        final name = r[0].toString().trim();
        if (name.isEmpty) continue;
        _addressByName[name] = r.length > 1 ? r[1].toString() : '';
      }
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('주소 목록 로드 실패: $e');
    }
  }

  Future<void> _loadDrafts() async {
    final list = await SurveyDraftStore.loadAll();
    if (mounted) setState(() => _drafts = list);
  }

  /// 국소명 (한 개만 입력)
  String get _station => _stationLines(_stationCtrl.text).join(' ');

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openForm(SurveyTemplate tpl, String station, String floor,
      SurveyDraft? draft) async {
    // 입력 화면에서 돌아왔을 때 국소명 칸에 커서가 다시 들어가 키패드가 뜨지 않게
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SurveyFormScreen(
          station: station,
          floor: floor,
          address: _addressByName[_firstStation(station)] ?? '',
          template: tpl,
          draft: draft,
        ),
      ),
    );
    _loadDrafts();
  }

  Future<void> _start() async {
    if (_kind.isEmpty) return _snack('실사 종류를 선택해주세요.');
    final tpl = _selected;
    if (tpl == null) {
      return _snack(_kind == '집중통'
          ? '집·중·통 / 리모트 를 선택해주세요.'
          : '4G / 5G 구분을 선택해주세요.');
    }
    if (_station.isEmpty) return _snack('국소명을 입력해주세요.');

    final existing = await SurveyDraftStore.find(_station, tpl.id);
    if (!mounted) return;
    if (existing == null) {
      return _openForm(tpl, _station, _floorCtrl.text.trim(), null);
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('임시저장된 실사가 있습니다'),
        content: Text(
            '$_station\n${DateFormat('MM/dd HH:mm').format(existing.savedAt)} 에 저장된 내용이 있어요.\n이어서 할까요?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, 'cancel'),
              child: const Text('취소')),
          TextButton(
              onPressed: () => Navigator.pop(c, 'new'),
              child: const Text('지우고 새로 시작',
                  style: TextStyle(color: Colors.red))),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, 'resume'),
              child: const Text('이어서 하기')),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'resume') {
      _openForm(tpl, existing.station, existing.floor, existing);
    } else if (choice == 'new') {
      await SurveyDraftStore.remove(existing.id);
      if (!mounted) return;
      _openForm(tpl, _station, _floorCtrl.text.trim(), null);
    }
  }

  Future<bool> _deleteDraft(SurveyDraft d) async {
    final t = templateById(d.templateId);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('임시저장 삭제'),
        content: Text('${_shortStation(d.station)} · ${t?.name ?? d.templateId}${d.floor.isNotEmpty ? ' · ${d.floor}층' : ''}\n'
            '${DateFormat('M/d HH:mm').format(d.savedAt)} 저장 · 사진 ${d.photoCount}장\n\n'
            '이 임시저장을 지울까요?\n입력한 내용이 모두 지워지고 되돌릴 수 없어요. (휴대폰 갤러리 사진은 남아요)'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('취소')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('삭제', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return false;
    await SurveyDraftStore.remove(d.id);
    await _loadDrafts();
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('임시저장을 지웠어요')));
    }
    return true;
  }

  // 임시저장 목록: 버튼을 누르면 아래에서 올라옴 (국소명 검색, 최근 순, 날짜별)
  void _showDrafts() {
    showRecordListSheet(
      context,
      title: (n) => '임시저장된 실사 $n건',
      sub: '최근 저장 순 · [이어서] 누르면 하던 곳부터',
      color: Colors.brown.shade700,
      entries: [
        for (final d in _drafts)
          RecordEntry(
            station: d.station,
            sub: '${templateById(d.templateId)?.name ?? d.templateId}${d.floor.isNotEmpty ? ' · ${d.floor}층' : ''} · '
                '${DateFormat('M/d HH:mm').format(d.savedAt)} 저장 · 사진 ${d.photoCount}장',
            at: d.savedAt,
            action: '이어서',
            onOpen: () async {
              final t = templateById(d.templateId);
              if (t != null) await _openForm(t, d.station, d.floor, d);
            },
            onDelete: () => _deleteDraft(d),
          ),
      ],
    );
  }

  // 실사 종류 버튼 [id, 이름, 안내]
  static const _kinds = [
    ['상면', '랙증설 상면실사', '4G / 5G'],
    ['입전', '입전 실사', '4G / 5G · 기존랙'],
    ['집중통', '집·중·통 / 리모트 실사', '집·중·통 · 리모트'],
    ['일반', '일반 실사', '형태 · 출입방법 · 전화번호 · 기타 · 사진'],
  ];

  String get _kindName => _kind.isEmpty ? '실사' : _kinds.firstWhere((k) => k[0] == _kind)[1];

  /// 실사 종류를 누르면 그 실사 화면으로 (구분 · 국소명 · 층). 일반 실사는 구분 없이 바로 양식 선택
  void _enterKind(String k) {
    final list = kSurveyTemplates.where((t) => t.place == k).toList();
    // 실사 종류마다 따로: 다른 종류에서 넣던 국소명·층은 비움
    _stationCtrl.clear();
    _floorCtrl.clear();
    setState(() {
      _kind = k;
      _selected = list.length == 1 ? list.first : null;
    });
  }

  void _leaveKind() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _kind = '';
      _selected = null;
    });
  }

  Widget _title(String t, {double top = 22}) => Padding(
        padding: EdgeInsets.only(top: top, bottom: 8),
        child: Text(t,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 실사 종류 화면 안에서 뒤로 → 첫 화면(실사 종류 고르기)으로
      canPop: _kind.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveKind();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_kindName),
        ),
        body: SafeArea(child: _kind.isEmpty ? _buildKindList() : _buildKindScreen()),
      ),
    );
  }

  // ----- 첫 화면: 임시저장 + 실사 종류 -----
  Widget _buildKindList() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        if (_drafts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: RecordCountButton(
              icon: Icons.save_outlined,
              label: '임시저장된 실사',
              count: _drafts.length,
              hint: '눌러서 목록 보기 · 이어서 하기 ›',
              bg: Colors.amber.shade50,
              border: Colors.amber.shade300,
              fg: Colors.brown.shade700,
              onTap: _showDrafts,
            ),
          ),
        _title('실사 종류를 선택하세요', top: 0),
        for (final k in _kinds)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _KindButton(label: k[1], sub: k[2], selected: false, onTap: () => _enterKind(k[0])),
          ),
        const SizedBox(height: 16),
        // 설치된 앱이 최신인지 확인용 (코드 바꿀 때마다 올림)
        const Center(
          child: Text('실사 빌드 2026-12-12 #37',
              style: TextStyle(fontSize: 11, color: Colors.grey)),
        ),
      ],
    );
  }

  // ----- 실사 종류 안: 구분 · 국소명 · 층 + 맨 아래 [실사 시작] -----
  //  시작 버튼은 목록 밖 맨 아래 → 키패드가 올라오면 버튼도 키패드 바로 위로 같이 올라감 (스크롤 불필요)
  Widget _buildKindScreen() {
    final address = _addressByName[_station] ?? '';
    final floor = _floorCtrl.text.trim();
    final tplList = kSurveyTemplates.where((t) => t.place == _kind).toList();
    final hasChoice = tplList.length > 1;
    final auto = _selected?.autoName ?? false;
    final matches = _stationFocus.hasFocus ? _centerMatches() : const <String>[];
    var no = 0;
    String num() => const ['①', '②', '③', '④'][no++];

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              // ----- 구분 (4G / 5G, 집·중·통 / 리모트) — 한 줄에 나란히 -----
              if (hasChoice) ...[
                _title('${num()} 구분', top: 0),
                Row(
                  children: [
                    for (int i = 0; i < tplList.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 52,
                          child: _selected?.id == tplList[i].id
                              ? ElevatedButton(
                                  onPressed: () => setState(() => _selected = tplList[i]),
                                  style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.indigo,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                                  child: Text(tplList[i].choiceName,
                                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                                )
                              : OutlinedButton(
                                  onPressed: () => setState(() => _selected = tplList[i]),
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.black87,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                                  child: Text(tplList[i].choiceName,
                                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                                ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_selected != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text('항목: ${_selected!.summary}',
                        style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ),
              ],

              // 구분을 고르면 국소명 · 층
              if (_selected != null) ...[
                // ----- 국소명 (한 개) -----
                _title('${num()} 국소명', top: hasChoice ? 22 : 0),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                      auto ? '통합국 목록에서 검색 · 일부만 쳐도 비슷한 국소명이 아래에 떠요' : '직접 입력 (자동완성 없음)',
                      style: TextStyle(fontSize: 12, color: auto ? Colors.indigo : Colors.grey)),
                ),
                TextField(
                  controller: _stationCtrl,
                  focusNode: _stationFocus,
                  // 칸 밖을 누르면 키패드 닫힘
                  onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: auto ? '국소명 검색' : '국소명 직접 입력',
                    prefixIcon: const Icon(Icons.cell_tower),
                    border: const OutlineInputBorder(),
                    suffixIcon: _stationCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() => _stationCtrl.clear()),
                          ),
                  ),
                ),
                if (matches.isNotEmpty)
                  // 목록은 국소명 칸과 한 묶음 (목록을 눌러도 '칸 밖'으로 치지 않음)
                  TextFieldTapRegion(
                    child: Container(
                      margin: const EdgeInsets.only(top: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.indigo.shade100),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          for (final n in matches)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.location_city, size: 20, color: Colors.indigo),
                              title: Text(n, style: const TextStyle(fontSize: 15)),
                              onTap: () {
                                _stationCtrl.text = n;
                                _stationCtrl.selection = TextSelection.collapsed(offset: n.length);
                                FocusScope.of(context).unfocus();
                                setState(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                if (address.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text('주소: $address', style: const TextStyle(color: Colors.grey)),
                  ),

                // ----- 층 -----
                _title('${num()} 층'),
                TextField(
                  controller: _floorCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: '숫자만 입력 (예: 3)',
                    prefixIcon: Icon(Icons.stairs),
                    suffixText: '층',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (floor.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text("밴드에는 '$floor층'으로 표시돼요", style: const TextStyle(color: Colors.grey)),
                  ),
              ],
            ],
          ),
        ),
        // ----- 맨 아래 고정 [실사 시작] -----
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: const BoxDecoration(
              color: Colors.white, border: Border(top: BorderSide(color: Color(0xFFE3E5EC)))),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.arrow_forward),
              label: Text(_selected != null ? '${_selected!.name} 실사 시작' : '실사 시작',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    _selected != null && _station.isNotEmpty ? Colors.indigo : const Color(0xFF9FA8DA),
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 전화번호 입력 시 '-' 자동 (010-1234-5678 / 02-123-4567 ...)
class _PhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = formatPhoneNumber(newValue.text);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

class _KindButton extends StatelessWidget {
  final String label;
  final String sub;
  final bool selected;
  final VoidCallback onTap;
  const _KindButton(
      {required this.label,
      required this.sub,
      required this.selected,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.indigo : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: selected ? Colors.indigo : Colors.grey.shade300),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: 72, // 버튼 높이 통일
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: selected ? Colors.white : Colors.black87)),
              const SizedBox(height: 4),
              Text(sub,
                  style: TextStyle(
                      fontSize: 12,
                      color: selected ? Colors.white70 : Colors.grey.shade700)),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================================================================
// 2. 실사 입력 화면
// ==================================================================

/// 화면에 그려질 섹션 1개 (예: 정류기2 > 축전지1)
class _Inst {
  final SectionDef def;
  final String path; // 데이터 저장 키 (예: rectifier2/battery1/)
  final String name; // 예: 축전지1
  final String display; // 예: 정류기2 > 축전지1
  final String fileLabel; // 예: 정류기2_축전지1
  final int depth;
  _Inst(this.def, this.path, this.name, this.display, this.fileLabel, this.depth);
}

class SurveyFormScreen extends StatefulWidget {
  final String station;
  final String floor;
  final String address;
  final SurveyTemplate template;
  final SurveyDraft? draft;

  const SurveyFormScreen({
    super.key,
    required this.station,
    required this.floor,
    required this.address,
    required this.template,
    this.draft,
  });

  @override
  State<SurveyFormScreen> createState() => _SurveyFormScreenState();
}

class _SurveyFormScreenState extends State<SurveyFormScreen> {
  final Map<String, int> _counts = {}; // 반복 섹션 개수
  final Map<String, String> _values = {}; // 입력값
  final Map<String, List<String>> _photos = {}; // 사진 경로
  final Map<String, TextEditingController> _ctrls = {};
  Timer? _saveTimer;
  bool _discarded = false; // 저장 안 하고 나가기 / 완료 처리 후에는 다시 저장하지 않음

  SurveyTemplate get _tpl => widget.template;
  String get _draftId => SurveyDraftStore.makeId(widget.station, _tpl.id);

  @override
  void initState() {
    super.initState();
    final d = widget.draft;
    if (d != null) {
      _counts.addAll(d.counts);
      _values.addAll(d.values);
      d.photos.forEach((k, v) => _photos[k] = List<String>.from(v));
    }
  }

  @override
  void dispose() {
    final pending = _saveTimer?.isActive ?? false;
    _saveTimer?.cancel();
    if (pending && !_discarded) _saveDraft(); // 마지막 입력 저장
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------- 임시저장 ----------------
  bool get _hasAnyInput =>
      _values.values.any((v) => v.trim().isNotEmpty) ||
      _photos.values.any((l) => l.isNotEmpty);

  /// 입력이 바뀔 때마다 호출 → 0.8초 뒤 자동 임시저장
  void _changed() {
    if (_discarded) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _saveDraft);
  }

  Future<void> _saveDraft() async {
    if (_discarded || !_hasAnyInput) return;
    await SurveyDraftStore.save(SurveyDraft(
      station: widget.station,
      floor: widget.floor,
      templateId: _tpl.id,
      counts: Map.of(_counts),
      values: Map.of(_values),
      photos: _photos.map((k, v) => MapEntry(k, List<String>.from(v))),
      savedAt: DateTime.now(),
    ));
  }

  void _setValue(String key, String? v) {
    setState(() {
      if (v == null || v.isEmpty) {
        _values.remove(key);
      } else {
        _values[key] = v;
      }
    });
    _changed();
  }

  // ---------------- 키 / 인스턴스 계산 ----------------
  String _countKey(String parentPath, SectionDef def) => '$parentPath${def.id}';
  int _countOf(String parentPath, SectionDef def) =>
      def.repeatable ? (_counts[_countKey(parentPath, def)] ?? 1) : 1;

  _Inst _inst(SectionDef def, int n, String parentPath, String parentDisplay,
      String parentFile, int depth) {
    final name = def.repeatable ? '${def.title}$n' : def.title;
    return _Inst(
      def,
      '$parentPath${def.id}$n/',
      name,
      parentDisplay.isEmpty ? name : '$parentDisplay > $name',
      parentFile.isEmpty ? name : '${parentFile}_$name',
      depth,
    );
  }

  /// 모든 섹션 인스턴스를 화면 순서대로 (본문/사진 순서용)
  List<_Inst> _allInstances() {
    final out = <_Inst>[];
    void walk(SectionDef def, String pp, String pd, String pf, int depth) {
      final n = _countOf(pp, def);
      for (int i = 1; i <= n; i++) {
        final inst = _inst(def, i, pp, pd, pf, depth);
        out.add(inst);
        for (final c in def.children) {
          walk(c, inst.path, inst.display, inst.fileLabel, depth + 1);
        }
      }
    }

    for (final s in _tpl.sections) {
      walk(s, '', '', '', 0);
    }
    return out;
  }

  String _vKey(String path, int r, int f) => '${path}r${r}f$f';
  String _pKey(String path, int r) => '${path}r$r';
  String _cPrefix(int c) => 'check/c$c';
  String _cKey(int c, int f) => '${_cPrefix(c)}f$f';
  String _needKey(int c) => '${_cPrefix(c)}need';

  TextEditingController _ctrl(String key) =>
      _ctrls.putIfAbsent(key, () => TextEditingController(text: _values[key]));

  /// showIf 조건 (예: GPS 가 '증설필요'일 때만 케이블길이 표시)
  bool _visible(FieldDef f, String prefix) {
    if (f.showIfIndex == null) return true;
    return (_values['${prefix}f${f.showIfIndex}'] ?? '') == f.showIfValue;
  }

  // ---------------- 반복 섹션 추가/삭제 ----------------
  void _addInstance(String parentPath, SectionDef def) {
    final n = _countOf(parentPath, def);
    if (n >= def.max) return;
    setState(() => _counts[_countKey(parentPath, def)] = n + 1);
    _changed();
  }

  Future<void> _removeLastInstance(String parentPath, SectionDef def) async {
    final n = _countOf(parentPath, def);
    if (n <= 1) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${def.title}$n 삭제'),
        content: const Text('입력한 내용과 사진 목록이 지워집니다.\n(휴대폰에 저장된 사진은 남아있습니다)'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('취소')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('삭제', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    final prefix = '$parentPath${def.id}$n/';
    setState(() {
      _values.removeWhere((k, _) => k.startsWith(prefix));
      _photos.removeWhere((k, _) => k.startsWith(prefix));
      _counts.removeWhere((k, _) => k.startsWith(prefix));
      final dead = _ctrls.keys.where((k) => k.startsWith(prefix)).toList();
      for (final k in dead) {
        _ctrls.remove(k)?.dispose();
      }
      _counts[_countKey(parentPath, def)] = n - 1;
    });
    _changed();
  }

  // ---------------- 사진 ----------------
  /// 사진 이름 표시 (Fuse 줄은 FA3 처럼 퓨즈번호)
  String _photoLabel(_Inst inst, int r) {
    final row = inst.def.rows[r];
    String label = row.photo ?? '사진';
    final fi = row.fields.indexWhere((f) => f.type == FieldType.fuse);
    if (fi >= 0) {
      final fv = _fmt(row.fields[fi], _vKey(inst.path, r, fi));
      if (fv.isNotEmpty) label = fv;
    }
    return label;
  }

  /// 파일명 가운데 부분 (카메라·갤러리 같은 규칙)
  String _photoBase(_Inst inst, int r) {
    final row = inst.def.rows[r];
    final label = _photoLabel(inst, r);
    final fi = row.fields.indexWhere((f) => f.type == FieldType.fuse);
    return fi >= 0 ? '${inst.display.split(' > ').first}_$label' : '${inst.fileLabel}_$label';
  }

  Future<void> _takePhotos(_Inst inst, int r) async {
    final key = _pKey(inst.path, r);
    final label = _photoLabel(inst, r);
    final base = _photoBase(inst, r);

    final list = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => SurveyCameraScreen(
          station: SiteNameService.folderName(widget.station), // 사진 폴더·파일명: 첫 줄, 긴 이름은 줄임 (장비 글자는 남김)
          baseName: base,
          label: '${inst.name} · $label',
          startNumber: (_photos[key]?.length ?? 0) + 1,
        ),
      ),
    );
    if (list == null || list.isEmpty || !mounted) return;
    setState(() => (_photos[key] ??= []).addAll(list));
    _changed();
  }

  // ---------------- 갤러리 (개통과 같은 방식: 앱 자체 갤러리, 2026-11-06 #26) ----------------
  // 사진 허용(모두/일부)이면 F2 앱 갤러리: 이미 넣은 사진 ✓ · 고른 순서 번호 → 고른 원본은 국소명 폴더로 옮김
  //   ('매번 묻지 않게 설정' = 휴대폰 설정 > 미디어 관리 앱 > F2텔레콤 허용 → 다음부터 안내·확인창 없이 바로 옮김)
  // 허용 안 하면 예전처럼 휴대폰 기본 사진 선택기 + 국소명 폴더에 복사
  String get _photoStation => SiteNameService.folderName(widget.station);
  static const _album = SurveyPhotoService.rootFolder; // F2실사

  void _msg(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  // 앱 폴더 사본 이름 'ga<사진id>_원래이름' 에서 사진 id 꺼내기 (✓ 표시용)
  static final _gaId = RegExp(r'/ga(\d+)_[^/]*$');
  String? _assetId(String path) => _gaId.firstMatch(path)?.group(1);

  /// 사진 칸 이름 (✓ 표시·중복 알림용, 예: 정류기1 · 정류기)
  String _slotName(String key) {
    for (final inst in _allInstances()) {
      for (int r = 0; r < inst.def.rows.length; r++) {
        if (_pKey(inst.path, r) == key) return '${inst.display} · ${_photoLabel(inst, r)}';
      }
    }
    return '다른 칸';
  }

  Future<void> _pickPhotos(_Inst inst, int r) async {
    final key = _pKey(inst.path, r);
    final base = _photoBase(inst, r);
    final st = await AppGallery.ask(); // all / limited / denied
    if (!mounted) return;
    if (st == 'denied') return _pickSystem(key, base);
    final station = _photoStation;
    final used = <String, String>{};
    _photos.forEach((k, l) {
      for (final p in l) {
        final id = _assetId(p);
        if (id != null) used.putIfAbsent(id, () => k == key ? '이 칸' : _slotName(k));
      }
    });
    final picked = await Navigator.push<List<AssetEntity>>(
      context,
      MaterialPageRoute(
        builder: (_) => AppGalleryPage(
          title: '${inst.name} · ${_photoLabel(inst, r)}',
          used: used,
          limited: st == 'limited',
        ),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    try {
      final paths = <String>[];
      final assets = <String, AssetEntity>{};
      for (final e in picked) {
        final f = await e.originFile ?? await e.file;
        if (f == null) continue;
        final p = await SurveyPhotoService.importFile(f, station, 'ga${e.id}_${SurveyPhotoService.safeName(e.title ?? 'photo.jpg')}');
        paths.add(p);
        assets[p] = e;
      }
      PhotoManager.clearFileCache().catchError((_) {});
      if (paths.isEmpty || !mounted) return;
      final add = await _checkDuplicates(key, paths);
      if (add == null || add.isEmpty || !mounted) return;
      final before = _photos[key]?.length ?? 0;
      final have = await _sigsExcept(add);
      setState(() => (_photos[key] ??= []).addAll(add));
      _changed();
      await _moveToFolder(add, assets, have, base, before + 1);
    } catch (e) {
      _msg('사진 불러오기 오류: $e');
    }
  }

  // 고른 원본 사진을 갤러리 DCIM/F2실사/<국소명>/ 폴더로 옮김 (안드로이드가 '수정 허용' 확인창을 한 번 띄움)
  //   이름은 카메라 사진과 같은 규칙, 이미 그 폴더에 있는 사진은 그대로
  //   거부하거나 안드로이드 10 이하면 옮기지 않고 국소명 폴더에 복사
  Future<void> _moveToFolder(List<String> add, Map<String, AssetEntity> assets, Set<String> have, String base, int firstNo) async {
    final folder = SurveyPhotoService.safeName(_photoStation);
    final target = 'DCIM/$_album/$folder';
    final ids = <String>[], names = <String>[], paths = <String>[];
    var no = firstNo;
    for (final p in add) {
      final n = no++;
      final e = assets[p];
      if (e == null) continue;
      final rp = (e.relativePath ?? '').replaceAll(RegExp(r'/+$'), '');
      if (rp == target) continue; // 이미 국소명 폴더에 있는 사진
      if (ids.contains(e.id)) continue;
      final t = e.title ?? '';
      final dot = t.lastIndexOf('.');
      final ext = dot > 0 ? t.substring(dot).toLowerCase() : '.jpg';
      ids.add(e.id);
      names.add('${folder}_${SurveyPhotoService.safeName(base)}_${n.toString().padLeft(2, '0')}$ext');
      paths.add(p);
    }
    if (ids.isEmpty) return;
    const ch = MethodChannel('f2telecom/gallery');
    Future<Map<dynamic, dynamic>> manage() async {
      try {
        return await ch.invokeMethod<Map<dynamic, dynamic>>('canManageMedia') ?? const {};
      } catch (_) {
        return const {};
      }
    }

    final mm = await manage();
    if (!mounted) return;
    if (mm['granted'] != true) {
      final supported = mm['supported'] == true;
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: Text('사진 ${ids.length}장을 국소 폴더로 옮길까요?'),
          content: Text('갤러리의 $_album/$folder 폴더로 정리합니다.\n\n'
              '• 옮기기: 다음에 뜨는 안드로이드 확인창에서 [허용]을 누르면 원본 사진이 이 폴더로 옮겨져요. (카메라 앨범에서는 빠져요)\n'
              '  확인창에서 [거부]를 누르면 원본은 그대로 두고 이 폴더에 복사해요.\n'
              '• 복사만: 확인창 없이 원본은 그대로 두고 이 폴더에 복사해요.'
              '${supported ? '\n• 매번 묻지 않게 설정: 휴대폰 설정에서 F2텔레콤을 한 번 허용해 두면, 다음부터 이 안내와 확인창 없이 바로 옮겨요.' : ''}'),
          actions: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (supported)
                ElevatedButton(
                  onPressed: () => Navigator.pop(c, 'setup'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.indigo, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(46)),
                  child: const Text('매번 묻지 않게 설정 (추천)', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              const SizedBox(height: 6),
              supported
                  ? OutlinedButton(
                      onPressed: () => Navigator.pop(c, 'move'),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.indigo, minimumSize: const Size.fromHeight(44)),
                      child: const Text('이번만 옮기기'),
                    )
                  : ElevatedButton(
                      onPressed: () => Navigator.pop(c, 'move'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(46)),
                      child: const Text('옮기기'),
                    ),
              TextButton(onPressed: () => Navigator.pop(c, 'copy'), child: const Text('복사만')),
            ]),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'copy' || choice == null) {
        await _copyToFolder(paths, have, base, firstNo);
        return;
      }
      if (choice == 'setup') {
        try {
          await ch.invokeMethod('openManageMedia');
        } catch (_) {}
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            title: const Text('매번 묻지 않게 설정'),
            content: const Text('열린 설정 화면에서 F2텔레콤을 [허용]으로 바꾼 뒤 이 화면으로 돌아와 [계속]을 눌러주세요.\n'
                '(설정 > 애플리케이션 > 특별한 접근 > 미디어 관리 앱 > F2텔레콤)'),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(c),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                child: const Text('계속'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if ((await manage())['granted'] == true) _msg('설정 완료 · 다음부터는 묻지 않고 바로 옮겨요');
      }
    }
    // 빼기 하면 원래 자리로 되돌릴 수 있게 원래 폴더·이름 적어 두기
    await GalleryMoveStore.remember({
      for (final p in paths)
        if (assets[p] != null) assets[p]!.id: (assets[p]!.relativePath ?? '', assets[p]!.title ?? ''),
    });
    Map<dynamic, dynamic> res;
    try {
      res = await ch.invokeMethod<Map<dynamic, dynamic>>(
              'moveImages', {'ids': ids, 'album': '$_album/$folder', 'names': names}) ??
          const {};
    } catch (e) {
      res = {'status': 'error: $e'};
    }
    if (!mounted) return;
    final st = '${res['status'] ?? ''}';
    final moved = (res['moved'] as int?) ?? 0;
    if (st == 'ok' && moved > 0) {
      _msg('갤러리 $_album/$folder 폴더로 $moved장 옮겼어요${moved < ids.length ? ' (${ids.length - moved}장은 못 옮김)' : ''}');
      return;
    }
    // 옮기기를 거부했거나 못 하는 휴대폰 → 원본은 그대로 두고 국소명 폴더에 복사
    await _copyToFolder(paths, have, base, firstNo);
  }

  // 휴대폰 기본 사진 선택기 (사진 허용을 안 했을 때) + 국소명 폴더에 복사
  Future<void> _pickSystem(String key, String base) async {
    try {
      final paths = await SurveyPhotoService.pickFromGallery(_photoStation);
      if (paths.isEmpty || !mounted) return;
      final add = await _checkDuplicates(key, paths);
      if (add == null || add.isEmpty || !mounted) return;
      final before = _photos[key]?.length ?? 0;
      final have = await _sigsExcept(add);
      setState(() => (_photos[key] ??= []).addAll(add));
      _changed();
      await _copyToFolder(add, have, base, before + 1);
    } catch (e) {
      _msg('사진 선택 오류: $e');
    }
  }

  // 지금 칸들에 들어 있는 사진들의 지문 (새로 고른 것 빼고) — 이미 폴더에 복사된 사진은 또 복사 안 하려고
  Future<Set<String>> _sigsExcept(List<String> add) async {
    final out = <String>{};
    for (final l in _photos.values) {
      for (final p in l) {
        if (add.contains(p)) continue;
        final g = await _sig(p);
        if (g.isNotEmpty) out.add(g);
      }
    }
    return out;
  }

  // 갤러리에서 고른 사진을 국소명 폴더(DCIM/F2실사/<국소명>/)에 한 장 더 저장 (원본은 그대로)
  Future<void> _copyToFolder(List<String> add, Set<String> have, String baseName, int firstNo) async {
    final station = _photoStation;
    var no = firstNo, copied = 0, skipped = 0, failed = 0;
    for (final p in add) {
      final n = no++;
      final g = await _sig(p);
      if (g.isNotEmpty && !have.add(g)) {
        skipped++; // 이미 다른 칸에 넣어서 폴더에 있는 사진
        continue;
      }
      final err = await SurveyPhotoService.copyToAlbum(
          path: p, station: station, baseName: baseName, number: n, folder: _album);
      if (err == null) {
        copied++;
      } else {
        failed++;
      }
    }
    final folder = SurveyPhotoService.safeName(station);
    _msg(failed > 0
        ? '국소명 폴더 복사 $copied장 · 실패 $failed장 (사진은 앱에 들어갔어요)'
        : copied > 0
            ? '갤러리 $_album/$folder 폴더에 $copied장 복사했어요${skipped > 0 ? ' (이미 있는 $skipped장 제외)' : ''}'
            : '이미 국소명 폴더에 있는 사진이에요');
  }

  // ---------------- 갤러리 중복 확인 ----------------
  // 고른 사진이 이미 이 칸이나 다른 칸에 있으면 알려주고, 그래도 넣을지 물어봄
  //  같은 사진 판단: 파일 크기 + 앞·뒤 일부 내용 (또는 같은 원래 파일 이름)
  final Map<String, String> _sigCache = {};

  Future<String> _sig(String path) async {
    final hit = _sigCache[path];
    if (hit != null) return hit;
    var out = '';
    try {
      final f = File(path);
      final len = await f.length();
      final raf = await f.open();
      const n = 16384;
      final head = await raf.read(len < n ? len : n);
      var tail = <int>[];
      if (len > n * 2) {
        await raf.setPosition(len - n);
        tail = await raf.read(n);
      }
      await raf.close();
      var h = 0x811c9dc5;
      for (final b in [...head, ...tail]) {
        h ^= b;
        h = (h * 0x01000193) & 0xffffffff;
      }
      out = '$len-$h';
    } catch (_) {}
    _sigCache[path] = out;
    return out;
  }

  String _origName(String path) {
    var n = path.split('/').last;
    if (n.startsWith('gallery_')) n = n.substring(8);
    return n.replaceAll(RegExp(r'_\d{13}(?=\.[^.]+$)'), '');
  }

  /// 고른 사진 중 이미 있는 것 확인 → 넣을 사진 목록 (null = 취소)
  Future<List<String>?> _checkDuplicates(String key, List<String> picked) async {
    final dupAt = <String, String>{};
    final existing = <(String, String)>[for (final e in _photos.entries) for (final p in e.value) (e.key, p)];
    for (final p in picked) {
      final sig = await _sig(p), name = _origName(p);
      for (final ex in existing) {
        if (ex.$2 == p) continue;
        if ((sig.isNotEmpty && sig == await _sig(ex.$2)) || name == _origName(ex.$2)) {
          dupAt[p] = ex.$1;
          break;
        }
      }
    }
    if (dupAt.isEmpty || !mounted) return picked;
    final count = <String, int>{};
    for (final k in dupAt.values) {
      count[k] = (count[k] ?? 0) + 1;
    }
    final lines = [
      for (final e in count.entries) '• ${e.key == key ? '이 칸 (${_slotName(key)})' : _slotName(e.key)} : ${e.value}장',
    ];
    final fresh = picked.where((p) => !dupAt.containsKey(p)).toList();
    final c = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('이미 넣은 사진 ${dupAt.length}장이 있어요'),
        content: Text('고른 ${picked.length}장 중 ${dupAt.length}장은 이미 아래 칸에 들어 있어요.\n\n${lines.join('\n')}\n\n그래도 추가할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'cancel'), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.pop(c, 'all'), child: const Text('그래도 모두 추가')),
          if (fresh.isNotEmpty)
            ElevatedButton(onPressed: () => Navigator.pop(c, 'fresh'), child: Text('겹치는 것 빼고 ${fresh.length}장 추가')),
        ],
      ),
    );
    final add = c == 'all' ? picked : (c == 'fresh' ? fresh : <String>[]);
    for (final p in picked.where((x) => !add.contains(x))) {
      try {
        await File(p).delete();
      } catch (_) {}
    }
    return c == null || c == 'cancel' ? null : add;
  }

  // 뺀 사진이 갤러리에서 옮겨 온 원본이고, 다른 칸에도 없으면 원래 폴더(카메라 등)로 되돌림
  Future<void> _restoreIfUnused(String removed) async {
    final id = GalleryMoveStore.idOf(removed);
    if (id == null) return;
    for (final l in _photos.values) {
      for (final p in l) {
        if (GalleryMoveStore.idOf(p) == id) return; // 다른 칸에서 아직 쓰는 사진
      }
    }
    final msg = await GalleryMoveStore.restore(removed);
    if (msg != null) _msg(msg);
  }

  // 작은 사진을 누르면 크게 보기 (좌우로 넘기기 · 확대 · 빼기) — 개통과 같은 화면
  void _viewPhoto(String key, int idx, [String title = '']) {
    final list = _photos[key];
    if (list == null || list.isEmpty) return;
    PhotoViewerPage.open(
      context,
      photos: list,
      start: idx,
      title: title,
      removeMessage: '이 칸의 사진 목록에서 빠지고, 밴드에도 안 올라가요.\n'
          '(갤러리에서 가져와 국소 폴더로 옮긴 사진은 원래 폴더로 되돌려요)',
      onRemove: (i) {
        final p = list[i];
        setState(() => list.removeAt(i));
        _changed();
        _restoreIfUnused(p);
      },
    );
  }


  // ---------------- 값 표시 (단위/접두어) ----------------
  String _fmt(FieldDef f, String key) {
    if (f.type == FieldType.chipMemo) {
      // 상시가능 / 관리실 열쇠 수령
      final a = (_values[key] ?? '').trim();
      final b = (_values['$key.memo'] ?? '').trim();
      return a.isNotEmpty && b.isNotEmpty ? '$a / $b' : (a.isNotEmpty ? a : b);
    }
    final v = (_values[key] ?? '').trim();
    if (v.isEmpty) return '';
    if (f.type == FieldType.cascade) {
      final sub = (_values['$key.sub'] ?? '').trim();
      return sub.isEmpty ? v : '$v $sub';
    }
    if (f.type == FieldType.fuse) {
      return v + (_values['$key.num'] ?? '').trim();
    }
    if (f.type == FieldType.choiceEtc) {
      final etc = (_values['$key.etc'] ?? '').trim();
      return v == '기타' && etc.isNotEmpty ? etc : v;
    }
    if (f.type == FieldType.phone) return v;
    String out = v;
    if (f.prefix.isNotEmpty &&
        !out.toUpperCase().startsWith(f.prefix.toUpperCase())) {
      out = f.prefix + out;
    }
    final sx = f.suffix.trim();
    if (sx.isNotEmpty && !out.toUpperCase().endsWith(sx.toUpperCase())) {
      out = out + f.suffix;
    }
    return out;
  }

  // ---------------- 밴드 본문 만들기 ----------------
  String buildBody() {
    if (_tpl.flat) return _buildFlatBody();
    final sb = StringBuffer();
    sb.writeln('[실사] ${widget.station}');
    sb.writeln('구분: ${_tpl.gubun}');
    if (widget.floor.isNotEmpty) sb.writeln('층: ${widget.floor}층');
    if (widget.address.isNotEmpty) sb.writeln('주소: ${widget.address}');
    // 실사일은 넣지 않음 (밴드 올린 날 = 실사일)

    for (final inst in _allInstances()) {
      final lines = <String>[];
      int photoCount = 0;
      for (int r = 0; r < inst.def.rows.length; r++) {
        final row = inst.def.rows[r];
        photoCount += _photos[_pKey(inst.path, r)]?.length ?? 0;
        for (int f = 0; f < row.fields.length; f++) {
          final field = row.fields[f];
          final v = _fmt(field, _vKey(inst.path, r, f));
          if (v.isEmpty) continue;
          lines.add(field.type == FieldType.memo
              ? '- ${field.label}:\n$v'
              : '- ${field.label}: $v');
        }
      }
      if (lines.isEmpty && photoCount == 0) continue;
      sb.writeln();
      sb.writeln('■ ${inst.display}${photoCount > 0 ? ' (사진 $photoCount장)' : ''}');
      for (final l in lines) {
        sb.writeln(l);
      }
    }

    // 확인필요사항: [필요] 로 고른 것만
    final checkLines = <String>[];
    for (int c = 0; c < _tpl.checks.length; c++) {
      if (_values[_needKey(c)] != '1') continue;
      final chk = _tpl.checks[c];
      final parts = <String>[];
      for (int f = 0; f < chk.fields.length; f++) {
        final field = chk.fields[f];
        if (!_visible(field, _cPrefix(c))) continue;
        final v = _fmt(field, _cKey(c, f));
        if (v.isEmpty) continue;
        // GPS: 증설필요 처럼 항목명과 칸 이름이 같으면 값만
        parts.add(field.label == chk.label ? v : '${field.label} $v');
      }
      checkLines.add('- ${chk.label}: ${parts.isEmpty ? '필요' : parts.join(' / ')}');
    }
    if (checkLines.isNotEmpty) {
      sb.writeln();
      sb.writeln('■ 확인필요사항');
      for (final l in checkLines) {
        sb.writeln(l);
      }
    }
    return sb.toString().trimRight();
  }

  /// 리모트 / 집·중·통 본문
  /// [리모트 실사]
  /// 국소명
  /// (빈 줄)
  /// 위치 : 5층 옥탑
  /// 출입방법 : 상시가능 / ...
  /// 전화번호 : 010-1234-5678
  /// 기타 : (내용 있을 때만)
  String _buildFlatBody() {
    final lines = <String>['[${_tpl.title}]', widget.station, ''];
    final fl = widget.floor.isNotEmpty ? '${widget.floor}층' : '';
    final insts = _allInstances();
    final hasShape = insts.any((i) => i.def.rows.any((r) => r.fields.any((f) => f.label == '형태')));
    if (!hasShape && fl.isNotEmpty) lines.add('위치 : $fl');
    for (final inst in insts) {
      for (int r = 0; r < inst.def.rows.length; r++) {
        final row = inst.def.rows[r];
        for (int f = 0; f < row.fields.length; f++) {
          final field = row.fields[f];
          final v = _fmt(field, _vKey(inst.path, r, f));
          if (field.label == '형태') {
            lines.add('위치 : ${[fl, v].where((x) => x.isNotEmpty).join(' ')}');
            continue;
          }
          if (field.label == '기타' && v.isEmpty) continue;
          if (field.type == FieldType.memo && v.isEmpty) continue; // 집·중·통 내용 비었으면 생략
          lines.add('${field.label} : $v');
        }
      }
    }
    return lines.join('\n').trimRight();
  }

  List<String> allPhotoPaths() {
    final out = <String>[];
    for (final inst in _allInstances()) {
      for (int r = 0; r < inst.def.rows.length; r++) {
        out.addAll(_photos[_pKey(inst.path, r)] ?? const []);
      }
    }
    return out;
  }

  /// 사진마다 속한 묶음 이름 (allPhotoPaths 와 같은 순서) — 밴드에 묶음마다 제목 띠를 끼우는 데 씀
  ///   예: 정류기 / IPD / IPD > Fuse1 / 축전지1 (리모트·일반·집·중·통은 '사진')
  List<String> allPhotoGroups() {
    final out = <String>[];
    for (final inst in _allInstances()) {
      for (int r = 0; r < inst.def.rows.length; r++) {
        final n = _photos[_pKey(inst.path, r)]?.length ?? 0;
        for (int i = 0; i < n; i++) {
          out.add(_tpl.flat ? '사진' : inst.display);
        }
      }
    }
    return out;
  }

  Future<void> _goPreview() async {
    await _saveDraft();
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SurveyPreviewScreen(
          station: widget.station,
          body: buildBody(),
          photos: allPhotoPaths(),
          photoGroups: allPhotoGroups(),
          draftId: _draftId,
          onCompleted: () {
            _discarded = true;
            _saveTimer?.cancel();
          },
          onUndoCompleted: () {
            _discarded = false;
            _saveDraft();
          },
          // 미리보기에서 뺀 사진은 입력 화면 목록에서도 빼고, 갤러리에서 옮겨 온 원본은 원래 폴더로
          onRemovePhoto: (path) {
            if (mounted) {
              setState(() {
                for (final l in _photos.values) {
                  l.remove(path);
                }
              });
            }
            _changed();
            _restoreIfUnused(path);
          },
        ),
      ),
    );
  }

  Future<void> _onBack() async {
    if (!_hasAnyInput) {
      Navigator.pop(context);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('나가기'),
        content: const Text(
            '입력한 내용을 임시저장할까요?\n실사 첫 화면에서 언제든 이어서 할 수 있어요.\n(촬영한 사진은 휴대폰에 항상 남아있습니다)'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, 'stay'),
              child: const Text('계속 입력')),
          TextButton(
              onPressed: () => Navigator.pop(c, 'discard'),
              child: const Text('저장 안 하고 나가기',
                  style: TextStyle(color: Colors.red))),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, 'save'),
              child: const Text('임시저장하고 나가기')),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      _saveTimer?.cancel();
      await _saveDraft();
      if (mounted) Navigator.pop(context);
    } else if (choice == 'discard') {
      _discarded = true;
      _saveTimer?.cancel();
      await SurveyDraftStore.remove(_draftId);
      if (mounted) Navigator.pop(context);
    }
  }

  // ---------------- UI ----------------
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_shortStation(widget.station), style: const TextStyle(fontSize: 17)),
              Text(
                  '${_tpl.name}${widget.floor.isNotEmpty ? ' · ${widget.floor}층' : ''}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF6B7083))),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                _saveTimer?.cancel();
                await _saveDraft();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('임시저장되었습니다.')));
                }
              },
              child: const Text('임시저장'),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 100),
          children: [
            ..._tpl.sections.map((s) => Card(
                  elevation: 2,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: _buildSection(s, '', '', '', 0),
                  ),
                )),
            if (_tpl.checks.isNotEmpty) _buildChecks(),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _goPreview,
                icon: const Icon(Icons.preview),
                label: Text('밴드 본문 미리보기 (사진 ${allPhotoPaths().length}장)',
                    style: const TextStyle(fontSize: 16)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _bandGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSection(SectionDef def, String pp, String pd, String pf, int depth) {
    final n = _countOf(pp, def);
    final widgets = <Widget>[];

    for (int i = 1; i <= n; i++) {
      final inst = _inst(def, i, pp, pd, pf, depth);
      widgets.add(_buildInstance(inst, isLast: i == n, total: n, parentPath: pp));
    }

    if (def.repeatable && n < def.max) {
      widgets.add(Padding(
        padding: EdgeInsets.only(left: depth * 12.0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _addInstance(pp, def),
            icon: const Icon(Icons.add_circle_outline),
            label: Text('${def.title} 추가 (${n + 1}/${def.max})'),
          ),
        ),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widgets);
  }

  Widget _buildInstance(_Inst inst,
      {required bool isLast, required int total, required String parentPath}) {
    final def = inst.def;
    final headerColor = inst.depth == 0 ? Colors.indigo : Colors.teal.shade700;

    return Container(
      margin: EdgeInsets.only(left: inst.depth * 8.0, bottom: 8),
      padding: inst.depth > 0 ? const EdgeInsets.all(8) : EdgeInsets.zero,
      decoration: inst.depth > 0
          ? BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(8),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!def.noHeader)
          Row(
            children: [
              Icon(inst.depth == 0 ? Icons.label : Icons.subdirectory_arrow_right,
                  color: headerColor, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(inst.name,
                    style: TextStyle(
                        fontSize: inst.depth == 0 ? 18 : 16,
                        fontWeight: FontWeight.bold,
                        color: headerColor)),
              ),
              if (def.repeatable && isLast && total > 1)
                IconButton(
                  tooltip: '${inst.name} 삭제',
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                  onPressed: () => _removeLastInstance(parentPath, def),
                ),
            ],
          ),
          if (def.note != null)
            Padding(
              padding: const EdgeInsets.only(left: 26, bottom: 4),
              child: Text('※ ${def.note}',
                  style: const TextStyle(color: Colors.deepOrange, fontSize: 12)),
            ),
          for (int r = 0; r < def.rows.length; r++) _buildRow(inst, r),
          for (final child in def.children)
            _buildSection(child, inst.path, inst.display, inst.fileLabel, inst.depth + 1),
        ],
      ),
    );
  }

  Widget _buildRow(_Inst inst, int r) {
    final row = inst.def.rows[r];
    final pKey = _pKey(inst.path, r);
    final photos = _photos[pKey] ?? const <String>[];

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (row.photo != null)
            Row(
              children: [
                Icon(Icons.circle,
                    size: 10, color: photos.isEmpty ? Colors.grey : Colors.green),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(row.photo!,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 15)),
                ),
                IconButton(
                  tooltip: '카메라 (연속 촬영)',
                  icon: const Icon(Icons.photo_camera, color: Colors.indigo),
                  onPressed: () => _takePhotos(inst, r),
                ),
                IconButton(
                  tooltip: '갤러리 (여러 장 선택)',
                  icon: const Icon(Icons.photo_library, color: Colors.indigo),
                  onPressed: () => _pickPhotos(inst, r),
                ),
              ],
            ),
          if (photos.isNotEmpty)
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: photos.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => GestureDetector(
                  onTap: () => _viewPhoto(pKey, i, row.photo ?? ''),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.file(File(photos[i]),
                        width: 64, height: 64, fit: BoxFit.cover, cacheWidth: 160),
                  ),
                ),
              ),
            ),
          for (int f = 0; f < row.fields.length; f++)
            if (_visible(row.fields[f], pKey))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _buildField(row.fields[f], _vKey(inst.path, r, f)),
              ),
        ],
      ),
    );
  }

  Widget _buildField(FieldDef f, String key) {
    switch (f.type) {
      case FieldType.choice:
        return _choiceChips(f.label, f.options, key);
      case FieldType.cascade:
        final first = _values[key];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _choiceChips(f.label, f.cascade.keys.toList(), key, clearSub: true),
            if (first != null && first.isNotEmpty && f.cascade[first] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 12),
                child: _choiceChips('$first 용량', f.cascade[first]!, '$key.sub'),
              ),
          ],
        );
      case FieldType.fuse:
        final numKey = '$key.num';
        final fuseShown = _fmt(f, key);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${f.label} (FA/FB 선택 후 숫자 입력)',
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            Row(
              children: [
                ...f.options.map((o) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(o),
                        selected: _values[key] == o,
                        selectedColor: Colors.indigo.shade100,
                        onSelected: (_) =>
                            _setValue(key, _values[key] == o ? null : o),
                      ),
                    )),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _ctrl(numKey),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (v) => _setValue(numKey, v),
                    decoration: const InputDecoration(
                      hintText: '숫자',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(_values[key] == null ? '' : fuseShown,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.indigo)),
              ],
            ),
          ],
        );
      case FieldType.choiceEtc:
        // 옥상 / 옥탑 / 기타 → 기타면 직접 입력 (예: 피트실내)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _choiceChips(f.label, f.options, key),
            if (_values[key] == '기타')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: TextField(
                  controller: _ctrl('$key.etc'),
                  onChanged: (v) => _setValue('$key.etc', v),
                  decoration: const InputDecoration(
                    labelText: '기타 내용 직접 입력 (예: 피트실내)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
          ],
        );
      case FieldType.chipMemo:
        // [상시가능] 버튼 + 내용 직접 입력 (둘 다 가능)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _choiceChips(f.label, f.options, key),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextField(
                controller: _ctrl('$key.memo'),
                keyboardType: TextInputType.multiline,
                maxLines: 3,
                onChanged: (v) => _setValue('$key.memo', v),
                decoration: const InputDecoration(
                  labelText: '내용 직접 입력',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        );
      case FieldType.phone:
        return TextField(
          controller: _ctrl(key),
          keyboardType: TextInputType.phone,
          inputFormatters: [_PhoneFormatter()],
          onChanged: (v) => _setValue(key, v),
          decoration: InputDecoration(
            labelText: f.label,
            hintText: "숫자만 입력 ( '-' 자동)",
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        );
      case FieldType.text:
      case FieldType.number:
      case FieldType.memo:
        final hasUnit = f.prefix.isNotEmpty || f.suffix.isNotEmpty;
        final shown = hasUnit ? _fmt(f, key) : '';
        String label = f.label;
        if (f.prefix.isNotEmpty) label += ' (앞에 ${f.prefix} 자동)';
        if (f.suffix.trim().isNotEmpty) label += ' (${f.suffix.trim()})';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _ctrl(key),
              keyboardType: f.type == FieldType.number
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : (f.type == FieldType.memo
                      ? TextInputType.multiline
                      : TextInputType.text),
              maxLines: f.type == FieldType.memo ? 4 : 1,
              onChanged: (v) => _setValue(key, v),
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            if (shown.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, left: 2),
                child: Text('밴드 표시: $shown',
                    style: TextStyle(fontSize: 12, color: Colors.green.shade800)),
              ),
          ],
        );
    }
  }

  Widget _choiceChips(String label, List<String> options, String key,
      {bool clearSub = false}) {
    final cur = _values[key];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        Wrap(
          spacing: 6,
          children: options.map((o) {
            final sel = cur == o;
            return ChoiceChip(
              label: Text(o),
              selected: sel,
              selectedColor: Colors.indigo.shade100,
              onSelected: (_) {
                setState(() {
                  if (sel) {
                    _values.remove(key);
                  } else {
                    _values[key] = o;
                  }
                  if (clearSub) _values.remove('$key.sub');
                });
                _changed();
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildChecks() {
    return Card(
      elevation: 2,
      color: Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.checklist, color: Colors.deepOrange),
                SizedBox(width: 6),
                Text('확인필요사항',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.deepOrange)),
              ],
            ),
            const SizedBox(height: 6),
            for (int c = 0; c < _tpl.checks.length; c++)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: _buildCheck(c),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCheck(int c) {
    final chk = _tpl.checks[c];
    final on = _values[_needKey(c)] == '1';
    final visibleFields = <int>[
      for (int f = 0; f < chk.fields.length; f++)
        if (_visible(chk.fields[f], _cPrefix(c))) f
    ];
    final hasChoice = chk.fields.any((f) => f.type == FieldType.choice);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(chk.label,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            ),
            ChoiceChip(
              label: const Text('불필요'),
              selected: !on,
              selectedColor: Colors.indigo.shade100,
              onSelected: (_) => _setValue(_needKey(c), null),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('필요'),
              selected: on,
              selectedColor: Colors.orange.shade200,
              onSelected: (_) => _setValue(_needKey(c), '1'),
            ),
          ],
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: hasChoice
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final f in visibleFields)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _buildField(chk.fields[f], _cKey(c, f)),
                        ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final f in visibleFields) ...[
                        if (f != visibleFields.first) const SizedBox(width: 8),
                        Expanded(child: _buildField(chk.fields[f], _cKey(c, f))),
                      ],
                    ],
                  ),
          ),
      ],
    );
  }
}

// ==================================================================
// 3. 밴드 미리보기 / 업로드 화면
// ==================================================================
class SurveyPreviewScreen extends StatefulWidget {
  final String station;
  final String body;
  final List<String> photos;
  final String draftId;
  final VoidCallback? onCompleted;
  final VoidCallback? onUndoCompleted; // 완료 처리 뒤 [못 올림] → 임시저장으로 되돌리기
  final String kind; // 실사 / 개통
  final List<String>? photoLabels; // 사진마다 위쪽에 새길 글자 (photos 와 같은 순서, 없으면 안 새김)
  final void Function(String path)? onRemovePhoto; // 미리보기에서 사진을 뺐을 때 (입력 화면 목록에서도 빼기)
  final List<String>? photoNotes; // 사진마다 표시 (예: '광함체에도 있음', '중복') — 없으면 표시 안 함
  final List<String>? photoGroups; // 사진마다 묶음 이름 (실사) — 있으면 밴드에 묶음마다 제목 띠 사진을 끼움

  const SurveyPreviewScreen({
    super.key,
    required this.station,
    required this.body,
    required this.photos,
    required this.draftId,
    this.onCompleted,
    this.onUndoCompleted,
    this.kind = '실사',
    this.photoLabels,
    this.onRemovePhoto,
    this.photoNotes,
    this.photoGroups,
  });

  @override
  State<SurveyPreviewScreen> createState() => _SurveyPreviewScreenState();
}

class _SurveyPreviewScreenState extends State<SurveyPreviewScreen> with WidgetsBindingObserver {
  // '완료 처리했어요' 창: 밴드를 연 뒤 10분이 지나 앱으로 돌아오면 창 없이 처음 화면으로
  static const _doneAskLimit = Duration(minutes: 10);
  DateTime? _bandOpenedAt;
  BuildContext? _doneDlgCtx;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final at = _bandOpenedAt, c = _doneDlgCtx;
    if (at == null || c == null) return;
    if (DateTime.now().difference(at) >= _doneAskLimit && c.mounted) {
      Navigator.pop(c, false); // [확인] 과 같음 → 처음 화면으로
    }
  }
  late final TextEditingController _bodyCtrl =
      TextEditingController(text: widget.body);
  // 첨부 사진 (미리보기에서 뺄 수 있음)
  late final List<String> _photos = List.of(widget.photos);
  late final List<String> _labels = [
    for (var i = 0; i < widget.photos.length; i++)
      (widget.photoLabels != null && i < widget.photoLabels!.length) ? widget.photoLabels![i] : '',
  ];
  late final List<String> _notes = [
    for (var i = 0; i < widget.photos.length; i++)
      (widget.photoNotes != null && i < widget.photoNotes!.length) ? widget.photoNotes![i] : '',
  ];
  late final List<String> _groups = [
    for (var i = 0; i < widget.photos.length; i++)
      (widget.photoGroups != null && i < widget.photoGroups!.length) ? widget.photoGroups![i] : '',
  ];

  // ---------------- 밴드 사진 묶음 제목 띠 (2026-12-01) ----------------
  // 밴드는 사진 사이에 글을 넣을 수 없어서, 묶음 맨 앞에 가늘고 긴 '제목 띠' 사진을 한 장 끼움
  //  검은 바탕 · 위 작은 회색 '실사 사진 · 6장' · 아래 굵은 흰 글자 '정류기' (1080×240, 화면을 많이 차지하지 않게)
  int get _groupCount {
    var n = 0;
    String? prev;
    for (final g in _groups) {
      if (g.isNotEmpty && g != prev) n++;
      prev = g;
    }
    return n;
  }

  Future<String> _makeGroupCard(String title, int count, int no) async {
    const w = 1080.0, h = 240.0;
    final rec = ui.PictureRecorder();
    final cv = Canvas(rec);
    cv.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF111111));
    cv.drawRect(const Rect.fromLTWH(0, 0, 14, h), Paint()..color = const Color(0xFF3F51B5));
    final small = TextPainter(
      text: TextSpan(
          text: '${widget.kind} 사진 · $count장',
          style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 40)),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: w - 110);
    final big = TextPainter(
      text: TextSpan(
          text: title,
          style: const TextStyle(color: Colors.white, fontSize: 66, fontWeight: FontWeight.bold)),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: w - 110);
    final top = (h - small.height - 10 - big.height) / 2;
    small.paint(cv, Offset(60, top));
    big.paint(cv, Offset(60, top + small.height + 10));
    final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/band_card_${DateTime.now().millisecondsSinceEpoch}_$no.png');
    await f.writeAsBytes(data!.buffer.asUint8List(), flush: true);
    return f.path;
  }

  /// 밴드에 넘길 사진 목록 (묶음이 바뀔 때마다 제목 띠를 앞에 끼움)
  Future<List<Map<String, String>>> _bandItems() async {
    final out = <Map<String, String>>[];
    String? prev;
    var no = 0;
    for (var i = 0; i < _photos.length; i++) {
      final g = _groups[i];
      if (g.isNotEmpty && g != prev) {
        var cnt = 0;
        for (var j = i; j < _photos.length && _groups[j] == g; j++) {
          cnt++;
        }
        try {
          out.add({'path': await _makeGroupCard(g, cnt, ++no), 'label': ''});
        } catch (_) {} // 띠를 못 만들면 사진만
      }
      prev = g;
      out.add({'path': _photos[i], 'label': _labels[i]});
    }
    return out;
  }

  /// 첨부 사진 크게 보기 (좌우로 넘기기 · 빼기)
  Future<void> _openViewer(int start) async {
    await PhotoViewerPage.open(
      context,
      photos: _photos,
      start: start,
      labelOf: (i) => i < _labels.length ? _labels[i] : '',
      noteOf: (i) => i < _notes.length ? _notes[i] : '',
      removeMessage: '밴드에 올릴 사진에서 빠지고, 입력 화면의 사진 목록에서도 빠져요.\n(휴대폰 갤러리에 저장된 사진은 그대로예요)',
      onRemove: (i) {
        final path = _photos[i];
        setState(() {
          _photos.removeAt(i);
          _labels.removeAt(i);
          _notes.removeAt(i);
          _groups.removeAt(i);
        });
        widget.onRemovePhoto?.call(path);
      },
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _shareToBand() async {
    final text = _bodyCtrl.text;
    // 밴드가 공유 본문을 못 받는 경우를 대비해 클립보드에도 복사
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;

    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('밴드에 올리기'),
        content: Text('본문이 복사되었습니다.\n\n'
            '1. 밴드 앱이 바로 열립니다.\n'
            '2. 올릴 밴드를 고르면 사진 ${_photos.length}장${_groupCount > 0 ? '(+ 묶음 제목 띠 $_groupCount장)' : ''}과 본문이 들어갑니다.\n'
            '3. 본문이 비어 있으면 입력칸을 길게 눌러 [붙여넣기] 하세요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('취소')),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('밴드 열기')),
        ],
      ),
    );
    if (go != true) return;

    // 묶음마다 제목 띠를 끼운 사진 목록 (실사)
    final items = await _bandItems();

    // 1) 밴드 앱으로 바로 열기
    String status;
    try {
      status = await const MethodChannel('f2telecom/band').invokeMethod<String>(
            'shareToBand',
            {
              // label 이 비어 있으면 사진에 글자를 새기지 않고 원본 그대로 전달
              'items': items,
              'text': text,
            },
          ) ??
          'null';
    } catch (e) {
      status = 'error: $e';
    }
    if (status == 'ok') {
      if (mounted) _askCompleted();
      return;
    }

    // 2) 밴드가 없거나 실패하면 일반 공유 창으로 (이유를 함께 표시)
    final reason = status == 'no_band'
        ? '밴드 앱이 설치되어 있지 않습니다'
        : status == 'no_activity'
            ? '밴드 앱이 공유를 받지 않습니다'
            : status;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('밴드 바로 열기 실패'),
        content: Text('이유: $reason\n\n확인을 누르면 공유 창이 열립니다. [밴드]를 선택하세요.\n(이 화면을 캡처해서 보내주시면 원인을 고칠 수 있어요)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('확인')),
        ],
      ),
    );
    if (!mounted) return;
    try {
      // subject(제목)를 같이 넘기면 밴드가 본문 위에 한 번 더 붙이므로 본문만 전달
      if (_photos.isEmpty) {
        await Share.share(text);
      } else {
        await Share.shareXFiles(
          items.map((m) => XFile(m['path']!)).toList(),
          text: text,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('공유 실패: $e')));
      }
      return;
    }
    if (!mounted) return;
    _askCompleted();
  }

  // 밴드는 글이 올라갔는지 앱에 알려주지 않음 → 밴드를 연 순간 바로 완료 처리
  //   (밴드에 올린 뒤 앱으로 안 돌아오거나 화면을 닫아도 완료로 남음)
  //   못 올렸으면 돌아와서 [못 올림] → 임시저장으로 되돌림
  Future<void> _askCompleted() async {
    _bandOpenedAt = DateTime.now();
    widget.onCompleted?.call();
    await SurveyDraftStore.remove(widget.draftId);
    if (!mounted) return;
    final undo = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) {
        _doneDlgCtx = c;
        return AlertDialog(
        title: Text('${widget.kind} 완료 처리했어요'),
        content: const Text('밴드를 열면서 완료로 저장했습니다.\n'
            '밴드에 못 올렸거나 취소했으면 [못 올림]을 누르세요. 임시저장으로 되돌려 다시 올릴 수 있어요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('못 올림 (되돌리기)')),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('확인')),
        ],
      );
      },
    );
    _doneDlgCtx = null;
    _bandOpenedAt = null;
    if (!mounted) return;
    if (undo == true) {
      widget.onUndoCompleted?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('임시저장으로 되돌렸어요. 다시 올릴 수 있어요.')));
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${widget.kind} 완료!')));
    Navigator.popUntil(context, (route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('밴드 본문 미리보기'),
        actions: [
          IconButton(
            tooltip: '본문 복사',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _bodyCtrl.text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('본문이 복사되었습니다.')));
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text('본문 (여기서 바로 고칠 수 있어요)',
              style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 4),
          TextField(
            controller: _bodyCtrl,
            maxLines: null,
            style: const TextStyle(fontSize: 14, height: 1.4),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Text('첨부 사진 ${_photos.length}장 · 누르면 크게 보기',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            primary: false,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: [
              for (var i = 0; i < _photos.length; i++)
                GestureDetector(
                  onTap: () => _openViewer(i),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.file(File(_photos[i]), fit: BoxFit.cover, cacheWidth: 200),
                    // 겹친 사진 표시 (다른 칸에도 있으면 주황, 같은 칸에 두 번이면 빨강)
                    if (_notes[i].isNotEmpty) ...[
                      Container(
                        decoration: BoxDecoration(
                            border: Border.all(color: _notes[i] == '중복' ? const Color(0xFFD32F2F) : const Color(0xFFEF6C00), width: 3)),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          color: (_notes[i] == '중복' ? const Color(0xFFD32F2F) : const Color(0xFFEF6C00)).withValues(alpha: 0.85),
                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                          child: Text(_notes[i],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold, height: 1.1)),
                        ),
                      ),
                    ],
                    Positioned(
                      left: 3,
                      top: 3,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                        child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ]),
                ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _shareToBand,
              icon: const Icon(Icons.upload),
              label: const Text('밴드에 올리기', style: TextStyle(fontSize: 17)),
              style: ElevatedButton.styleFrom(
                backgroundColor: _bandGreen,
                foregroundColor: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

