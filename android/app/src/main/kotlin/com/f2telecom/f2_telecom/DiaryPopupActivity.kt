package com.f2telecom.f2_telecom

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine

// [다이어리 위젯] 위젯에서 날짜·설정을 누르면 바탕화면 위에 뜨는 작은 창
//  앱 본 화면(로그인·생체인식)을 거치지 않고 다이어리 팝업만 띄움 → lib/diary/diary_popup.dart
class DiaryPopupActivity : FlutterActivity() {
    // 위젯이 넘긴 주소: f2diary://day/2026-11-16  또는  f2diary://full/settings
    override fun getInitialRoute(): String {
        val mode = intent?.data?.host ?: "day"
        val arg = intent?.data?.lastPathSegment ?: ""
        return "/diary_popup?mode=$mode&date=$arg"
    }

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun getRenderMode(): RenderMode = RenderMode.texture

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DiaryWidgetProvider.registerChannel(flutterEngine, this)
    }
}
