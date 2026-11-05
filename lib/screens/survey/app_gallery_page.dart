import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

// ============================================================
// [방법 A] 앱 자체 갤러리 (개통)
//  - 휴대폰 사진을 앨범·날짜별로 보여줌
//  - 이미 다른 칸에 넣은 사진: 흐리게 + 아래 초록 띠 '✓ 칸 이름'
//  - 지금 고른 사진: 오른쪽 위 ①②③ (고른 순서)
//  - [넣은 사진 숨기기] / '일부 사진만 허용' 이면 [사진 더 고르기]
//  돌려주는 값: 고른 순서대로 AssetEntity 목록 (취소하면 null)
//  사진 권한이 없으면 open() 이 false 를 돌려줌 → 부르는 쪽에서 기본 사진 선택기로
// ============================================================

class AppGallery {
  static const _ch = MethodChannel('f2telecom/gallery');

  /// 사진 읽기 허용 상태 (ask=true 면 아직 '모두 허용'이 아닐 때 안드로이드 허용 창을 띄움)
  ///   반환 {state: all|limited|denied, sdk, images, selected}
  ///   사진(READ_MEDIA_IMAGES)만 묻고 동영상 권한은 묻지 않음 — 사진 부품의 자체 확인은 끔
  static Future<Map<String, dynamic>> perm({bool ask = true}) async {
    final r = await _ch.invokeMethod<Map<dynamic, dynamic>>('mediaPermission', {'ask': ask});
    await PhotoManager.setIgnorePermissionCheck(true);
    return Map<String, dynamic>.from(r ?? const {});
  }

  /// 'all' / 'limited' / 'denied'
  static Future<String> ask() async {
    try {
      return '${(await perm())['state'] ?? 'denied'}';
    } catch (_) {
      return 'denied';
    }
  }

  static Future<void> openSettings() async {
    try {
      await _ch.invokeMethod('openAppSettings');
    } catch (_) {}
  }
}

class AppGalleryPage extends StatefulWidget {
  final String title; // 예: '5G AAU · MUX·SFP'
  final Map<String, String> used; // 사진 id → 이미 들어 있는 칸 이름 ('이 칸' 포함)
  final String? startAlbum; // 처음 열 앨범 이름에 들어 있는 글 (예: 'Screenshot')
  final bool limited; // '일부 사진만 허용' 상태

  const AppGalleryPage({super.key, required this.title, required this.used, this.startAlbum, this.limited = false});

  @override
  State<AppGalleryPage> createState() => _AppGalleryPageState();
}

class _AppGalleryPageState extends State<AppGalleryPage> with WidgetsBindingObserver {
  static const _indigo = Color(0xFF3F51B5);
  static const _green = Color(0xFF2E7D32);
  static const _page = 120;

  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _album;
  final List<AssetEntity> _assets = [];
  int _nextPage = 0;
  bool _end = false;
  bool _loading = false;
  final List<AssetEntity> _sel = [];
  bool _hideUsed = false;
  final Map<String, Future<Uint8List?>> _thumbs = {};
  final ScrollController _sc = ScrollController();
  late bool _limited = widget.limited;
  String _info = ''; // 사진을 못 읽을 때 원인 확인용 (허용 상태 · 안드로이드 버전)
  bool _loaded = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 설정에서 '모두 허용'으로 바꾸고 돌아오면 다시 불러오기
    if (state == AppLifecycleState.resumed) _reload(ask: false);
  }

  Future<void> _reload({required bool ask}) async {
    try {
      final r = await AppGallery.perm(ask: ask);
      if (!mounted) return;
      setState(() => _limited = r['state'] == 'limited');
      _info = '허용 상태 ${r['state']} · 안드로이드 API ${r['sdk']} · 사진 ${r['images'] == true ? '모두' : '안 됨'} · 선택 사진 ${r['selected'] == true ? '있음' : '없음'}';
    } catch (e) {
      _info = '허용 확인 오류: $e';
    }
    _thumbs.clear();
    await _loadAlbums();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 600) _more();
    });
    _loadAlbums();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sc.dispose();
    super.dispose();
  }

  Future<void> _loadAlbums() async {
    List<AssetPathEntity> list;
    try {
      list = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        hasAll: true,
        filterOption: FilterOptionGroup(orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)]),
      );
    } catch (e) {
      list = [];
      _info = '$_info\n앨범 읽기 오류: $e';
    }
    if (!mounted) return;
    _loaded = true;
    if (list.isEmpty && _info.isEmpty) {
      try {
        final r = await AppGallery.perm(ask: false);
        _info = '허용 상태 ${r['state']} · 안드로이드 API ${r['sdk']} · 사진 ${r['images'] == true ? '모두' : '안 됨'} · 선택 사진 ${r['selected'] == true ? '있음' : '없음'}';
      } catch (_) {}
    }
    // '전체' 먼저, 나머지는 이름순 (카메라·스크린샷·F2개통 국소명 폴더 등)
    list.sort((a, b) => a.isAll ? -1 : b.isAll ? 1 : a.name.compareTo(b.name));
    AssetPathEntity? start = list.isEmpty ? null : list.first;
    final want = widget.startAlbum?.toLowerCase();
    if (want != null) {
      for (final a in list) {
        if (!a.isAll && a.name.toLowerCase().contains(want)) {
          start = a;
          break;
        }
      }
    }
    setState(() => _albums = list);
    if (start != null) await _open(start);
  }

  Future<void> _open(AssetPathEntity a) async {
    setState(() {
      _album = a;
      _assets.clear();
      _nextPage = 0;
      _end = false;
    });
    if (_sc.hasClients) _sc.jumpTo(0);
    await _more();
  }

  Future<void> _more() async {
    final a = _album;
    if (a == null || _loading || _end) return;
    _loading = true;
    try {
      final got = await a.getAssetListPaged(page: _nextPage, size: _page);
      if (!mounted || a != _album) return;
      setState(() {
        _assets.addAll(got);
        _nextPage++;
        _end = got.length < _page;
      });
    } finally {
      _loading = false;
    }
  }

  Future<Uint8List?> _thumb(AssetEntity e) =>
      _thumbs.putIfAbsent(e.id, () => e.thumbnailDataWithSize(const ThumbnailSize.square(240), quality: 80));

  String _day(DateTime t) {
    final now = DateTime.now();
    final d0 = DateTime(now.year, now.month, now.day);
    final d = DateTime(t.year, t.month, t.day);
    final diff = d0.difference(d).inDays;
    if (diff == 0) return '오늘';
    if (diff == 1) return '어제';
    return t.year == now.year ? '${t.month}월 ${t.day}일' : '${t.year}년 ${t.month}월 ${t.day}일';
  }

  void _toggle(AssetEntity e) {
    final at = _sel.indexWhere((x) => x.id == e.id);
    setState(() {
      if (at >= 0) {
        _sel.removeAt(at);
      } else {
        _sel.add(e);
      }
    });
    final u = widget.used[e.id];
    if (at < 0 && u != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('이미 $u에 넣은 사진이에요'), duration: const Duration(seconds: 1)));
    }
  }

  // '일부만 허용' → 안드로이드 허용 창을 다시 띄움 (여기서 '모두 허용' 또는 사진 더 고르기)
  Future<void> _addMore() => _reload(ask: true);

  @override
  Widget build(BuildContext context) {
    final shown = _assets.where((e) => !_hideUsed || !widget.used.containsKey(e.id) || _sel.any((x) => x.id == e.id)).toList();
    // 날짜별 묶음
    final groups = <MapEntry<String, List<AssetEntity>>>[];
    for (final e in shown) {
      final d = _day(e.createDateTime);
      if (groups.isEmpty || groups.last.key != d) groups.add(MapEntry(d, []));
      groups.last.value.add(e);
    }
    final usedSel = _sel.where((e) => widget.used.containsKey(e.id)).length;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: _indigo,
        foregroundColor: Colors.white,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('사진 선택', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white70)),
        ]),
      ),
      body: Column(children: [
        if (_limited)
          Material(
            color: const Color(0xFFFFF8E1),
            child: Row(children: [
              const SizedBox(width: 12),
              const Expanded(child: Text('일부 사진만 허용되어 있어요', style: TextStyle(fontSize: 13, color: Color(0xFF8D5A00)))),
              TextButton(onPressed: _addMore, child: const Text('사진 더 고르기')),
              TextButton(onPressed: AppGallery.openSettings, child: const Text('모두 허용')),
            ]),
          ),
        // 앨범
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            children: [
              for (final a in _albums)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(a.isAll ? '전체' : a.name),
                    selected: _album?.id == a.id,
                    onSelected: (_) => _open(a),
                    selectedColor: _indigo,
                    labelStyle: TextStyle(color: _album?.id == a.id ? Colors.white : Colors.black87, fontSize: 13),
                    showCheckmark: false,
                  ),
                ),
            ],
          ),
        ),
        // 안내 + 숨기기
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 8, 4),
          child: Row(children: [
            _dot(_green, '✓'),
            const Text(' 이미 넣은 사진   ', style: TextStyle(fontSize: 12, color: Color(0xFF5F6473))),
            _dot(_indigo, '1'),
            const Text(' 고른 순서', style: TextStyle(fontSize: 12, color: Color(0xFF5F6473))),
            const Spacer(),
            FilterChip(
              label: Text(_hideUsed ? '넣은 사진 보이기' : '넣은 사진 숨기기', style: TextStyle(fontSize: 12, color: _hideUsed ? Colors.white : _green)),
              selected: _hideUsed,
              onSelected: (v) => setState(() => _hideUsed = v),
              selectedColor: _green,
              showCheckmark: false,
              side: const BorderSide(color: _green),
              visualDensity: VisualDensity.compact,
            ),
          ]),
        ),
        Expanded(
          child: _albums.isEmpty && _loaded
              ? _emptyHelp()
              : CustomScrollView(
                  controller: _sc,
                  slivers: [
                    for (final g in groups) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                          child: Text(g.key, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        sliver: SliverGrid(
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
                          delegate: SliverChildBuilderDelegate((_, i) => _tile(g.value[i]), childCount: g.value.length),
                        ),
                      ),
                    ],
                    if (groups.isEmpty && _assets.isNotEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(30),
                          child: Center(child: Text('이 앨범에는 아직 안 넣은 사진이 없어요', style: TextStyle(color: Color(0xFF5F6473)))),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  ],
                ),
        ),
      ]),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Color(0xFFE3E5EC)))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (usedSel > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('고른 것 중 $usedSel장은 이미 넣은 사진이에요', style: const TextStyle(fontSize: 12, color: Color(0xFFE65100))),
            ),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              onPressed: _sel.isEmpty ? null : () => Navigator.pop(context, List<AssetEntity>.of(_sel)),
              style: ElevatedButton.styleFrom(backgroundColor: _indigo, foregroundColor: Colors.white, shape: const StadiumBorder()),
              child: Text(_sel.isEmpty ? '사진을 골라주세요' : '${_sel.length}장 추가', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ]),
      ),
    );
  }

  // 사진이 하나도 안 보일 때: 원인 + 설정 바로가기
  Widget _emptyHelp() => ListView(padding: const EdgeInsets.all(20), children: [
        const SizedBox(height: 40),
        const Icon(Icons.photo_library_outlined, size: 48, color: Color(0xFF9AA0B4)),
        const SizedBox(height: 12),
        const Text('보여줄 사진이 없어요', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('휴대폰 설정 → 애플리케이션 → F2텔레콤 → 권한 → 사진 및 동영상 에서\n\'모두 허용\'을 골라주세요.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Color(0xFF5F6473), height: 1.5)),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: AppGallery.openSettings,
          icon: const Icon(Icons.settings),
          label: const Text('설정 열기'),
          style: ElevatedButton.styleFrom(backgroundColor: _indigo, foregroundColor: Colors.white),
        ),
        TextButton(onPressed: () => _reload(ask: true), child: const Text('다시 불러오기')),
        if (_info.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(_info, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Color(0xFF9AA0B4))),
          ),
      ]);

  Widget _dot(Color c, String t) => Container(
        width: 18,
        height: 18,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
      );

  Widget _tile(AssetEntity e) {
    final at = _sel.indexWhere((x) => x.id == e.id);
    final u = widget.used[e.id];
    return GestureDetector(
      onTap: () => _toggle(e),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(fit: StackFit.expand, children: [
          FutureBuilder<Uint8List?>(
            future: _thumb(e),
            builder: (_, s) => s.data == null
                ? Container(color: const Color(0xFFE3E5EC))
                : Opacity(opacity: u != null && at < 0 ? 0.55 : 1, child: Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true)),
          ),
          if (at >= 0) Container(decoration: BoxDecoration(border: Border.all(color: _indigo, width: 4), borderRadius: BorderRadius.circular(6))),
          Positioned(
            top: 5,
            right: 5,
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: at >= 0 ? _indigo : Colors.black26,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: at >= 0 ? Text('${at + 1}', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)) : null,
            ),
          ),
          if (u != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: _green.withValues(alpha: 0.92),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                child: Text('✓ $u', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ),
        ]),
      ),
    );
  }
}
