import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:intl/date_symbol_data_local.dart'; // ✅ 1. 이 줄이 추가되었습니다!
import 'package:f2_telecom/firebase_options.dart';
import 'package:f2_telecom/screens/splash_screen.dart';
import 'package:f2_telecom/diary/diary_popup.dart';
import 'package:f2_telecom/diary/diary_widget.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:f2_telecom/theme/app_theme.dart';

/// [다이어리 위젯] 앱을 열지 않아도 약 1시간마다 화면 없이 실행됨 (DiarySyncWorker.kt)
///  평일 08~18시에만 앞으로 2주 치 일정을 다시 받음
///  로그인돼 있으면 새 일정을 받아 위젯과 알림을 갱신하고 끝냄
@pragma('vm:entry-point')
void diaryWidgetBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    // 자동 갱신은 평일(공휴일 제외) 08~18시에만 — 그 밖의 시간에는 아무것도 읽지 않음
    if (FirebaseAuth.instance.currentUser != null && await DiaryWidgetSync.inAutoHours()) {
      await DiaryWidgetSync.push().timeout(const Duration(seconds: 60));
    }
  } catch (_) {}
  await DiaryWidgetSync.bgDone();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ✅ 2. 이 줄이 추가되었습니다! (날짜 표기법 초기화)
  await initializeDateFormatting();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // [다이어리 위젯] 위젯에서 날짜를 눌러 열린 경우: 앱 본 화면 대신 작은 창만 띄움
  final route = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  if (route.startsWith('/diary_popup')) {
    runApp(DiaryPopupApp(route: route));
    return;
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'F2텔레콤',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light, // [디자인] C안 파스텔 타일 (lib/theme/app_theme.dart)
      // 복사·붙여넣기·전체 선택 등 기본 메뉴와 날짜 선택창을 한글로
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [Locale('ko', 'KR'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // 휴대폰 아래 홈·뒤로가기 버튼(내비게이션 바) 자리를 피해서 모든 화면·목록창·대화상자를 그 위에 그림
      //  (안드로이드 15부터 앱이 화면 맨 아래까지 그려져서 아래쪽 버튼·목록이 가려지던 문제)
      builder: (context, child) => ColoredBox(
        color: Colors.white,
        child: SafeArea(top: false, left: false, right: false, child: child ?? const SizedBox()),
      ),
      home: const SplashScreen(),
    );
  }
}
