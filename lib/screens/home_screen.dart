import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart'; // ★ 버전 확인용 패키지
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';

import 'address_book_screen.dart';
import 'schedule_screen.dart';
import 'process_screen.dart';
import 'du_process_screen.dart';
import 'admin_screen.dart';
import 'account_sheet.dart';
import '../utils/version_util.dart';
import '../utils/notice_service.dart';
import 'survey/survey_screen.dart';
import 'gaetong/gaetong_screen.dart';
import '../diary/diary_screen.dart';
import '../diary/diary_widget.dart';
// import '../utils/suggestion_helper.dart'; // (없으면 주석 처리)

// 임시 페이지
class PlaceholderScreen extends StatelessWidget {
  final String title;
  const PlaceholderScreen({super.key, required this.title});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: Text("$title 화면 준비 중입니다.")),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isDownloading = false;
  bool _isFabExtended = true;
  final ScrollController _scrollController = ScrollController();

  Map<String, dynamic> _myScores = {};
  bool _isAdmin = false;
  bool _scoresLoaded = false; // 권한 정보를 받아왔는지 (받기 전엔 메뉴 숨김)

  // ★ [추가됨] 앱 버전을 저장할 변수
  String _appVersion = "";

  @override
  void initState() {
    super.initState();
    _checkUserStatus();
    _recordLoginTime();
    _listenToSystem();
    _getAppVersion(); // ★ [추가됨] 시작할 때 버전 가져오기
    DiaryWidgetSync.push(); // [다이어리 위젯] 앱을 열 때마다 위젯 자료 새로 저장
    // 공지사항 (관리자 메뉴 → 공지사항): 접속하면 한 장씩 [확인]
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted) NoticeService.showPending(context);
    });

    _scrollController.addListener(() {
      if (_scrollController.position.pixels > 10) {
        if (_isFabExtended) setState(() => _isFabExtended = false);
      } else {
        if (!_isFabExtended) setState(() => _isFabExtended = true);
      }
    });
  }

  // ★ [추가됨] 내 앱 버전 가져오는 함수
  Future<void> _getAppVersion() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _appVersion = packageInfo.version;
      });
    }
  }

  Future<void> _checkUserStatus() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots()
          .listen((doc) {
        if (!mounted) return;
        setState(() {
          if (doc.exists) {
            final data = doc.data()!;
            _myScores = data['access_scores'] ?? {};
            _isAdmin = (_myScores['admin'] == 3) || (data['role'] == 'admin');
          }
          _scoresLoaded = true;
        });
      }, onError: (_) {
        if (mounted) setState(() => _scoresLoaded = true);
      });
    }
  }

  Future<void> _recordLoginTime() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'lastLogin': FieldValue.serverTimestamp(),
        'name': user.displayName ?? '이름없음',
        'email': user.email,
      }, SetOptions(merge: true));
    }
  }

  void _listenToSystem() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    String myVersion = packageInfo.version;

    FirebaseFirestore.instance
        .collection('system')
        .doc('config')
        .snapshots()
        .listen((snapshot) async {
      if (!snapshot.exists) return;
      final data = snapshot.data()!;

      // (1) 공지사항
      if (data['showNotice'] == true && mounted) {
        _showNoticeDialog(
            data['noticeTitle'] ?? '공지사항', data['noticeContent'] ?? '');
      }

      // (2) 앱 버전 체크
      String serverAppVersion = data['android_ver'] ?? '1.0.0'; // 필드명 확인 필요
      String downloadUrl = data['url'] ?? ''; // 필드명 확인 필요

      // 혹시 system/config 문서의 필드명이 다를 수 있으니 안전장치
      if (data.containsKey('latest_app_version')) {
        serverAppVersion = data['latest_app_version'];
      }
      if (data.containsKey('app_download_url')) {
        downloadUrl = data['app_download_url'];
      }

      // 서버 버전이 더 높을 때만 업데이트 팝업
      if (isNewerVersion(serverAppVersion, myVersion) &&
          downloadUrl.isNotEmpty &&
          mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text("앱 업데이트 알림"),
            content: Text(
                "새로운 버전($serverAppVersion)이 출시되었습니다.\n현재 버전: $myVersion\n\n최신 기능 사용을 위해 업데이트해주세요."),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text("나중에"),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (await canLaunchUrl(Uri.parse(downloadUrl))) {
                    await launchUrl(Uri.parse(downloadUrl),
                        mode: LaunchMode.externalApplication);
                  }
                },
                child: const Text("업데이트 하러가기"),
              ),
            ],
          ),
        );
      }

      // (3) 주소록 데이터 강제 업데이트
      if (data['forceUpdate'] == true && data['csvUrl'] != null) {
        final prefs = await SharedPreferences.getInstance();
        String localVersion = prefs.getString('dataVersion') ?? '0.0';
        String serverVersion = data['dataVersion'] ?? '1.0';
        if (serverVersion != localVersion && mounted) {
          _showUpdateDialog(serverVersion, data['csvUrl'], isIndividual: false);
        }
      }
    });

    // 개별 업데이트 감지
    FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .listen((snapshot) {
      if (!snapshot.exists) return;
      final data = snapshot.data()!;
      if (data.containsKey('forceUpdateUrl')) {
        String url = data['forceUpdateUrl'];
        if (url.isNotEmpty && mounted) {
          _showUpdateDialog('최신', url, isIndividual: true);
        }
      }
    });
  }

  void _showNoticeDialog(String title, String content) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(children: [
          const Icon(Icons.campaign, color: Colors.orange),
          const SizedBox(width: 10),
          Text(title)
        ]),
        content: SingleChildScrollView(child: Text(content)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("확인"))
        ],
      ),
    );
  }

  void _showUpdateDialog(String version, String url,
      {required bool isIndividual}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("데이터 업데이트"),
        content: const Text("새로운 주소록 데이터가 있습니다.\n지금 다운로드하시겠습니까?"),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              if (isIndividual) _clearIndividualUpdate();
            },
            child: const Text("나중에"),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _downloadUpdate(url, version, isIndividual);
            },
            child: const Text("다운로드"),
          ),
        ],
      ),
    );
  }

  void _clearIndividualUpdate() {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({'forceUpdateUrl': FieldValue.delete()});
    }
  }

  Future<void> _downloadUpdate(
      String url, String version, bool isIndividual) async {
    setState(() => _isDownloading = true);
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final file = File('${directory.path}/addresses.csv');
        await file.writeAsBytes(response.bodyBytes);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('dataVersion', version);
        if (isIndividual) _clearIndividualUpdate();
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text("업데이트 완료! 앱을 다시 실행해주세요.")));
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("오류: $e")));
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  void _showSuggestionDialogInternal() async {
    final controller = TextEditingController();
    String userName = "익명";

    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        if (userDoc.exists) {
          userName = userDoc.data()?['name'] ?? "이름없음";
        }
      } catch (e) {
        print("이름 불러오기 실패: $e");
      }
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("건의사항"),
        content: TextField(
            controller: controller,
            maxLines: 5,
            decoration: const InputDecoration(
                hintText: "내용 입력", border: OutlineInputBorder())),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
          ElevatedButton(
            onPressed: () async {
              if (controller.text.isNotEmpty) {
                await FirebaseFirestore.instance.collection('suggestions').add({
                  'content': controller.text,
                  'writerEmail': user?.email ?? "익명",
                  'writerName': userName,
                  'createdAt': FieldValue.serverTimestamp(),
                });
                if (mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text("전송 완료")));
                }
              }
            },
            child: const Text("전송"),
          ),
        ],
      ),
    );
  }

  // 홈 화면에는 권한 점수가 1 이상인 메뉴만 표시
  bool _canSee(String key) => ((_myScores[key] ?? 0) as num) > 0;
  // 실사·개통은 '조회' 이상(2점~)만 메뉴가 보이고 사용 가능 (잠금·제한은 안 보임)
  bool _canUse(String key) => ((_myScores[key] ?? 0) as num) >= 2;

  void _handleMenuTap(String key, Widget nextPage) {
    int score = _myScores[key] ?? 0;

    if (score == 0) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("🔒 권한 필요"),
          content: const Text("이 메뉴에 접근할 권한이 없습니다.\n관리자에게 문의하세요."),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text("확인"))
          ],
        ),
      );
    } else {
      Navigator.push(
          context, MaterialPageRoute(builder: (context) => nextPage));
    }
  }

  @override
  Widget build(BuildContext context) {
    // [디자인] C안 파스텔 타일 — 기능·권한 확인은 그대로, 모양만 변경
    final tiles = <Widget>[
      if (_canSee("address"))
        _buildMenuButton("주소록", "국소 주소·연락처", Icons.import_contacts_outlined,
            AppColors.address, "address", const AddressBookScreen()),
      if (_canSee("schedule"))
        _buildMenuButton("일정", "팀 일정 보기", Icons.calendar_month_outlined,
            AppColors.schedule, "schedule", const ScheduleScreen()),
      if (_canSee("process"))
        _buildMenuButton("진행사항", "공사 진행 현황", Icons.assignment_outlined,
            AppColors.process, "process", const ProcessScreen()),
      if (_canSee("du_process"))
        _buildMenuButton("DU 진행", "DU 작업 현황", Icons.router_outlined,
            AppColors.du, "du_process", const DuProcessScreen()),
      if (_canUse("new_process"))
        _buildMenuButton("실사", "사진·항목 → 밴드", Icons.photo_camera_outlined,
            AppColors.survey, "new_process", const SurveyStartScreen()),
      if (_canUse("material"))
        _buildMenuButton("개통", "개통 양식 작성", Icons.cable_outlined,
            AppColors.gaetong, "material", const GaetongStartScreen()),
    ];

    return Scaffold(
      appBar: AppBar(
        // 제목 옆에 버전 표시
        title: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Text('F2 Telecom'),
            const SizedBox(width: 8),
            Text(
              "v$_appVersion",
              style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.muted),
            ),
          ],
        ),
        actions: [
          // 내 정보: 비밀번호 변경 / 이메일 변경 / 로그아웃
          _roundIconButton(Icons.person_outline, '내 정보', () => showAccountSheet(context)),
          if (_isAdmin)
            _roundIconButton(Icons.admin_panel_settings_outlined, '관리자', () =>
                Navigator.push(context,
                    MaterialPageRoute(builder: (context) => const AdminScreen()))),
          const SizedBox(width: 12),
        ],
      ),
      floatingActionButton: _isAdmin
          ? null
          : FloatingActionButton.extended(
              icon: const Icon(Icons.chat_bubble_outline),
              label: _isFabExtended ? const Text("건의사항") : const SizedBox.shrink(),
              extendedIconLabelSpacing: _isFabExtended ? 8 : 0,
              onPressed: _showSuggestionDialogInternal,
            ),
      body: Stack(
        children: [
          !_scoresLoaded
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(DateFormat('M월 d일 EEEE', 'ko').format(DateTime.now()),
                          style: const TextStyle(fontSize: 14, color: AppColors.muted)),
                      const SizedBox(height: 2),
                      const Text("무엇을 할까요?",
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: AppColors.ink)),
                      const SizedBox(height: 16),
                      // 다이어리: 누구나 쓰므로 항상 맨 위에 크게
                      _buildDiaryTile(),
                      const SizedBox(height: 12),
                      if (tiles.isNotEmpty)
                        GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: 2,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          childAspectRatio: 1.3,
                          children: tiles,
                        ),
                    ],
                  ),
                ),
          if (_isDownloading)
            Container(
              color: Colors.black54,
              child: const Center(
                  child: CircularProgressIndicator(color: Colors.white)),
            ),
        ],
      ),
    );
  }

  Widget _roundIconButton(IconData icon, String tooltip, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: IconButton.filledTonal(
        style: IconButton.styleFrom(
            backgroundColor: AppColors.soft, foregroundColor: AppColors.subInk),
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: onTap,
      ),
    );
  }

  // 다이어리 큰 타일 (권한 확인 없이 바로 엶)
  Widget _buildDiaryTile() {
    const tone = AppColors.diary;
    return Material(
      color: tone.bg,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (context) => const DiaryScreen())),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("다이어리",
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF2A2470))),
                    SizedBox(height: 4),
                    Text("내 일정·위젯", style: TextStyle(fontSize: 13, color: Color(0xFF4A3FB5))),
                  ],
                ),
              ),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                    color: Colors.white, borderRadius: BorderRadius.circular(18)),
                child: Icon(Icons.event_note_outlined, size: 28, color: tone.fg),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 권한 있는 메뉴 타일 (누르면 권한 확인 후 이동)
  Widget _buildMenuButton(String title, String sub, IconData icon, MenuTone tone,
      String key, Widget nextPage) {
    return Material(
      color: tone.bg,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => _handleMenuTap(key, nextPage),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, size: 30, color: tone.fg),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.subInk)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
