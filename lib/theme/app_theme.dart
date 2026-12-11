import 'package:flutter/material.dart';

/// [디자인] C안 파스텔 타일 — 앱 전체 색·모양을 한곳에서 관리
///  화면마다 색을 직접 쓰지 말고 AppColors / Theme 을 쓰면 나중에 한 번에 바꿀 수 있음
class AppColors {
  AppColors._();

  static const ink = Color(0xFF15171F); // 글자·진한 버튼
  static const subInk = Color(0xFF4A4F60); // 보조 글자
  static const muted = Color(0xFF6B7083); // 흐린 글자
  static const surface = Color(0xFFFFFFFF); // 바탕
  static const soft = Color(0xFFF2F3F7); // 입력칸·아이콘 버튼 바탕
  static const line = Color(0xFFE6E8EF); // 구분선
  static const primary = Color(0xFF4A3FB5); // 대표색(보라 남색)

  // 메뉴별 파스텔 타일 (bg: 타일 바탕, fg: 아이콘·포인트)
  static const address = MenuTone(Color(0xFFE7F0FD), Color(0xFF1F5FBF));
  static const schedule = MenuTone(Color(0xFFE5F5EA), Color(0xFF1E7A3C));
  static const diary = MenuTone(Color(0xFFECEAFB), Color(0xFF4A3FB5));
  static const process = MenuTone(Color(0xFFFFF0E0), Color(0xFFB85400));
  static const du = MenuTone(Color(0xFFFDE8E8), Color(0xFFB42318));
  static const survey = MenuTone(Color(0xFFE0F4F2), Color(0xFF0F766E));
  static const gaetong = MenuTone(Color(0xFFF3E8FB), Color(0xFF7E2FB0));
}

class MenuTone {
  final Color bg;
  final Color fg;
  const MenuTone(this.bg, this.fg);
}

class AppTheme {
  AppTheme._();

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
    );
    final radius12 = BorderRadius.circular(12);
    final radius16 = BorderRadius.circular(16);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.surface,
      splashFactory: InkSparkle.splashFactory,

      // 상단 바: 흰 바탕 + 진한 글자, 그림자 없음
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
            fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
      ),

      // 카드: 그림자 대신 옅은 테두리, 크게 둥글게
      cardTheme: CardThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.line)),
      ),

      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: radius12),
        iconColor: AppColors.subInk,
      ),

      dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),

      // 버튼: 높이 48, 둥근 모서리
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: radius12),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: radius12),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          side: const BorderSide(color: AppColors.line),
          shape: RoundedRectangleBorder(borderRadius: radius12),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: radius12),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: radius16),
      ),

      // 입력칸: 옅은 회색 바탕, 테두리 없이 둥글게 (선택 시 대표색 테두리)
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.soft,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: radius12, borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: radius12, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: radius12,
            borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
        hintStyle: const TextStyle(color: AppColors.muted),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: const TextStyle(
            fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: AppColors.soft,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.ink,
        shape: RoundedRectangleBorder(borderRadius: radius12),
      ),

      tabBarTheme: const TabBarThemeData(
        labelColor: AppColors.ink,
        unselectedLabelColor: AppColors.muted,
        indicatorColor: AppColors.primary,
        dividerColor: AppColors.line,
      ),
    );
  }
}
