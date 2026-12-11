import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'survey_photo_service.dart';
import 'photo_viewer_page.dart';

/// 앱 안 연속 촬영 카메라
/// 셔터를 누를 때마다 1장씩 저장되고, [완료]를 누르면 찍은 사진 목록을 돌려줍니다.
class SurveyCameraScreen extends StatefulWidget {
  final String station;
  final String baseName; // 파일명 가운데 부분 (예: 정류기1_정류기 전면)
  final String label; // 화면 위 안내 (예: 정류기1 · 정류기 전면)
  final int startNumber; // 이 항목의 다음 사진 번호
  final String? rootFolder; // 사진첩 폴더 (기본 F2실사, 개통은 F2개통)
  final String? stamp; // 갤러리 저장본 위쪽에 새길 글자 (개통 선번 등, 없으면 안 새김)

  const SurveyCameraScreen({
    super.key,
    required this.station,
    required this.baseName,
    required this.label,
    required this.startNumber,
    this.rootFolder,
    this.stamp,
  });

  @override
  State<SurveyCameraScreen> createState() => _SurveyCameraScreenState();
}

class _SurveyCameraScreenState extends State<SurveyCameraScreen>
    with WidgetsBindingObserver {
  CameraController? _ctrl;
  bool _initializing = false;
  bool _busy = false;
  bool _flash = false; // 촬영 순간 화면 깜빡임
  // 플래시: 끄기 ↔ 켜기 (찍을 때 터짐). 앱을 켜 둔 동안 마지막 선택을 기억
  static FlashMode _savedFlash = FlashMode.off;
  FlashMode _flashMode = _savedFlash;
  bool _feedbackWarned = false;
  String? _error;
  static const _feedbackChannel = MethodChannel('f2telecom/camera');
  final List<String> _taken = [];
  int _shotCount = 0; // 파일 번호용 (사진을 빼도 번호가 겹치지 않게 계속 올라감)
  String _lastName = '';
  double _zoom = 1; // 확대 배율 (0.6X / 1X / 2X / 3X)
  double _maxZoom = 1;
  double _minZoom = 1; // 1 보다 작으면 광각(0.6X 등) 가능한 폰
  List<CameraDescription> _backs = []; // 뒤 카메라 목록 (광각 렌즈가 따로 잡히는 폰 대비)
  int _camIdx = 0; // 지금 쓰는 뒤 카메라 번호 (0 = 기본)
  bool _wideByLens = false; // true: 광각을 다른 렌즈로 바꿔서 쓰는 중
  Offset? _focusAt; // 눌러서 초점 맞춘 자리 (화면에 잠깐 네모 표시)

  // 가로 촬영 (2026-12-01): 삼성 카메라처럼 화면 배치는 세로로 고정하고,
  //  휴대폰을 실제로 돌린 각도(센서, 0/90/180/270)에 맞춰 글자·버튼만 돌림 + 사진은 가로로 저장
  int _devDeg = 0;
  double get _turns => switch (_devDeg) { 90 => -0.25, 270 => 0.25, 180 => 0.5, _ => 0.0 };
  Widget _rot(Widget w) => AnimatedRotation(turns: _turns, duration: const Duration(milliseconds: 200), child: w);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _feedbackChannel.setMethodCallHandler((call) async {
      if (call.method == 'orientation' && mounted) setState(() => _devDeg = (call.arguments as int?) ?? 0);
    });
    _feedbackChannel.invokeMethod<int>('orientationStart').then((d) {
      if (mounted && d != null) setState(() => _devDeg = d);
    }).catchError((_) {});
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _feedbackChannel.invokeMethod('orientationStop').catchError((_) {});
    _feedbackChannel.setMethodCallHandler(null);
    SystemChrome.setPreferredOrientations([]); // 다른 화면은 예전처럼 휴대폰 방향 따라감
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    if (_initializing) return;
    _initializing = true;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) setState(() => _error = '사용할 수 있는 카메라가 없습니다.');
        return;
      }
      _backs = cams.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      if (_backs.isEmpty) _backs = [cams.first];
      if (_camIdx >= _backs.length) _camIdx = 0;
      final back = _backs[_camIdx];
      final c = CameraController(back, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      double maxZ = 1;
      double minZ = 1;
      try {
        maxZ = await c.getMaxZoomLevel();
      } catch (_) {}
      try {
        minZ = await c.getMinZoomLevel();
      } catch (_) {}
      // 자동 초점·자동 노출 (기본 카메라처럼 계속 초점을 맞춤)
      try {
        await c.setFocusMode(FocusMode.auto);
        await c.setExposureMode(ExposureMode.auto);
      } catch (_) {}
      // 플래시 (렌즈를 바꿔도 같은 설정 유지)
      //  켜기 = 계속 켜진 불빛(torch). 찍는 순간에만 터지는 방식(always)은 일부 폰에서
      //  사진이 먼저 찍히고 플래시가 나중에 터져서 (2026-11-06) 계속 켜 두는 방식으로 바꿈
      if (_flashMode == FlashMode.always || _flashMode == FlashMode.auto) _flashMode = FlashMode.torch;
      try {
        await c.setFlashMode(_flashMode);
      } catch (_) {}
      setState(() {
        _ctrl = c;
        _error = null;
        _maxZoom = maxZ;
        _minZoom = minZ;
        _zoom = _wideByLens ? _wideMark : 1;
      });
    } on CameraException catch (e) {
      if (mounted) {
        setState(() => _error = e.code.contains('AccessDenied')
            ? '카메라 권한이 거부되었습니다.\n휴대폰 설정 > 애플리케이션 > F2텔레콤 > 권한에서 카메라를 허용해주세요.'
            : '카메라 오류: ${e.description ?? e.code}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = '카메라 오류: $e');
    } finally {
      _initializing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      final c = _ctrl;
      if (c != null) {
        _ctrl = null;
        c.dispose();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_ctrl == null && _error == null) _init();
    }
  }

  Future<void> _shoot() async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized || _busy) return;
    setState(() {
      _busy = true;
      _flash = true;
    });
    _shutterFeedback();
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _flash = false);
    });
    final deg = _devDeg; // 누른 순간의 휴대폰 방향
    try {
      final shot = await c.takePicture();
      // 가로로 들고 찍었으면 사진도 가로로 보이게 (이미 가로면 그대로)
      try {
        await _feedbackChannel.invokeMethod('fixRotation', {'path': shot.path, 'deg': deg});
      } catch (_) {}
      final res = await SurveyPhotoService.saveCaptured(
        srcPath: shot.path,
        station: widget.station,
        baseName: widget.baseName,
        number: widget.startNumber + _shotCount,
        folder: widget.rootFolder,
        stamp: widget.stamp,
      );
      _taken.add(res.path);
      _shotCount++;
      _lastName = res.path.split('/').last;
      if (res.galleryError != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('갤러리 저장 실패 (앱에는 추가됨): ${res.galleryError}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('촬영 실패: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 찰칵 소리 + 진동 (휴대폰 기본 셔터음)
  Future<void> _shutterFeedback() async {
    String status;
    try {
      status = await _feedbackChannel.invokeMethod<String>('shutter') ?? 'null';
    } catch (e) {
      status = '안드로이드 기능 호출 실패: $e';
    }
    if (status == 'ok') return;
    // 안드로이드 쪽 기능을 못 쓰면 기본 소리/진동이라도
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.click);
    if (!_feedbackWarned && mounted) {
      _feedbackWarned = true; // 처음 한 번만 알림
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 8),
          content: Text('셔터음/진동 문제: $status')));
    }
  }

  void _done() => Navigator.pop(context, _taken);

  // 왼쪽 아래 작은 사진: 이번에 찍은 사진을 크게 (마지막 사진부터) · 좌우로 넘기기 · 빼기
  Future<void> _openTaken() async {
    if (_taken.isEmpty) return;
    await PhotoViewerPage.open(
      context,
      photos: _taken,
      start: _taken.length - 1,
      title: '이번 촬영',
      removeMessage: '이번에 찍은 사진 목록에서 빠지고, 입력 화면에도 안 들어가요.\n(휴대폰 갤러리에 저장된 사진은 그대로예요)',
      onRemove: (i) {
        final p = _taken[i];
        setState(() => _taken.removeAt(i));
        try {
          File(p).deleteSync(); // 앱 폴더 사본만 지움
        } catch (_) {}
      },
    );
    if (mounted) setState(() {});
  }

  /// 화면을 눌러 그 자리에 초점·밝기 맞추기
  Future<void> _tapFocus(TapUpDetails d, BoxConstraints box) async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized) return;
    final p = Offset(
      (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
      (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
    );
    setState(() => _focusAt = d.localPosition);
    try {
      if (c.value.focusPointSupported) {
        await c.setFocusMode(FocusMode.auto);
        await c.setFocusPoint(p);
      }
      if (c.value.exposurePointSupported) await c.setExposurePoint(p);
    } catch (_) {}
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusAt = null);
    });
  }

  static const double _wideMark = 0.6; // 광각 버튼 표시용

  /// 이 폰에서 광각을 쓸 수 있는지
  ///  1) 배율을 1 아래로 내릴 수 있는 폰 → 그 배율(0.6X 등)
  ///  2) 광각이 다른 렌즈로 따로 잡히는 폰 → 렌즈 바꾸기
  bool get _hasWide => _minZoom < 0.95 || _backs.length > 1;

  /// 렌즈 바꾸기 (광각 렌즈 ↔ 기본 렌즈)
  Future<void> _switchLens(int idx, {required bool wide}) async {
    final old = _ctrl;
    setState(() {
      _ctrl = null;
      _camIdx = idx;
      _wideByLens = wide;
    });
    await old?.dispose();
    await _init();
  }

  /// 배율 바꾸기: 0.6X(광각) / 1X / 2X / 3X
  Future<void> _setZoom(double z) async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized) return;
    // 광각
    if (z < 1) {
      if (_minZoom < 0.95) {
        try {
          await c.setZoomLevel(_minZoom);
          if (mounted) setState(() => _zoom = z);
        } catch (e) {
          _zoomError(e);
        }
      } else if (_backs.length > 1) {
        await _switchLens(_camIdx == 0 ? 1 : 0, wide: _camIdx == 0);
      }
      return;
    }
    // 광각 렌즈로 바꿔 둔 상태면 기본 렌즈로 돌아온 뒤 확대
    if (_wideByLens) {
      await _switchLens(0, wide: false);
      if (z == 1) return;
    }
    final cc = _ctrl;
    if (cc == null || !cc.value.isInitialized) return;
    final v = z > _maxZoom ? _maxZoom : z;
    try {
      await cc.setZoomLevel(v);
      if (mounted) setState(() => _zoom = z);
    } catch (e) {
      _zoomError(e);
    }
  }

  void _zoomError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('배율 변경 실패: $e')));
  }

  String _zoomText(double z) {
    if (z < 1) {
      // 배율로 되는 폰은 실제 최소 배율 (예: 0.6X, 0.5X), 렌즈 바꾸는 폰은 '광각'
      return _minZoom < 0.95 ? '${_minZoom.toStringAsFixed(1)}X' : '광각';
    }
    return '${z.toInt()}X';
  }

  /// 플래시 버튼 누를 때마다: 끄기 ↔ 켜기
  Future<void> _nextFlash() async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized) return;
    // 켜기 = 계속 켜진 불빛 (화면에서 밝기를 보면서 찍고, 찍는 순간에도 확실히 밝음)
    final next = _flashMode == FlashMode.off ? FlashMode.torch : FlashMode.off;
    try {
      await c.setFlashMode(next);
      _savedFlash = next;
      if (mounted) setState(() => _flashMode = next);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('이 렌즈는 플래시를 쓸 수 없어요 ($e)')));
      }
    }
  }

  Widget _flashButton() {
    final on = _flashMode != FlashMode.off;
    final icon = on ? Icons.flash_on : Icons.flash_off;
    final text = on ? '켜기' : '끄기';
    return Semantics(
      button: true,
      label: '플래시 $text',
      child: GestureDetector(
        onTap: _nextFlash,
        child: Container(
          width: 56,
          height: 54,
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(16)),
          child: _rot(Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: on ? Colors.amber : Colors.white, size: 24),
            Text(text, style: TextStyle(color: on ? Colors.amber : Colors.white, fontSize: 11)),
          ])),
        ),
      ),
    );
  }

  Widget _zoomBar() {
    final levels = <double>[if (_hasWide) _wideMark, 1.0, 2.0, 3.0];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final z in levels)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Opacity(
              opacity: z <= _maxZoom || z < 1 ? 1 : 0.35,
              child: GestureDetector(
                onTap: z <= _maxZoom || z < 1 ? () => _setZoom(z) : null,
                child: Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _zoom == z ? Colors.amber : Colors.white24,
                  ),
                  child: _rot(Text(_zoomText(z),
                      style: TextStyle(
                          color: _zoom == z ? Colors.black : Colors.white,
                          fontSize: z < 1 ? 13 : 15,
                          fontWeight: FontWeight.bold))),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _done(); // 뒤로가기 = 완료 (찍은 사진 유지)
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('카메라 · 연속 촬영',
                              style: TextStyle(color: Colors.white60, fontSize: 13)),
                          Text(widget.label,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70)),
                        )
                      : (c == null || !c.value.isInitialized)
                          ? const CircularProgressIndicator(color: Colors.white)
                          : Stack(
                              alignment: Alignment.center,
                              children: [
                                // 화면을 누르면 그 자리에 초점
                                CameraPreview(
                                  c,
                                  child: LayoutBuilder(
                                    builder: (ctx, box) => GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTapUp: (d) => _tapFocus(d, box),
                                      child: Stack(children: [
                                        if (_focusAt != null)
                                          Positioned(
                                            left: _focusAt!.dx - 36,
                                            top: _focusAt!.dy - 36,
                                            child: IgnorePointer(
                                              child: Container(
                                                width: 72,
                                                height: 72,
                                                decoration: BoxDecoration(
                                                  border: Border.all(color: Colors.amber, width: 2),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ]),
                                    ),
                                  ),
                                ),
                                if (_flash)
                                  Positioned.fill(
                                    child: Container(color: Colors.white70),
                                  ),
                              ],
                            ),
                ),
              ),
              // 플래시 + 확대 버튼 (1X · 2X · 3X) — 촬영 버튼 바로 위
              if (c != null && c.value.isInitialized)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _flashButton(),
                    const SizedBox(width: 8),
                    Flexible(child: _zoomBar()),
                  ]),
                ),
              if (_lastName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(
                      '저장됨: DCIM/${widget.rootFolder ?? SurveyPhotoService.rootFolder}/${SurveyPhotoService.safeName(widget.station)}/$_lastName',
                      style: const TextStyle(color: Colors.lightGreenAccent, fontSize: 12)),
                ),
              SizedBox(
                height: 130,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    SizedBox(
                      width: 90,
                      child: _taken.isEmpty
                          ? _rot(const Text('0장 촬영',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white, fontSize: 15)))
                          : _rot(GestureDetector(
                              // 누르면 이번에 찍은 사진 크게 보기 (좌우로 넘기기 · 빼기)
                              onTap: _openTaken,
                              child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.file(File(_taken.last),
                                      width: 48, height: 48, fit: BoxFit.cover, cacheWidth: 120),
                                ),
                                const SizedBox(height: 4),
                                Text('${_taken.length}장 촬영',
                                    style: const TextStyle(color: Colors.white, fontSize: 14)),
                              ],
                            ))),
                    ),
                    Semantics(
                      button: true,
                      label: '촬영',
                      child: GestureDetector(
                        onTap: _shoot,
                        child: Container(
                          width: 78,
                          height: 78,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _busy ? Colors.grey : Colors.white,
                            border: Border.all(color: Colors.white70, width: 5),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 90,
                      child: TextButton(
                        onPressed: _done,
                        child: _rot(const Text('완료',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.bold))),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
