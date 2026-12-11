package com.f2telecom.f2_telecom

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.app.AlarmManager
import android.provider.Settings
import android.view.View
import android.widget.RemoteViews
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

// ==========================================================
// [다이어리 위젯] 홈 화면 위젯 (2026-11-16)
//  - 일정 자료는 앱(lib/diary/diary_widget.dart)이 폰에 저장해 둔 것을 읽어서 그림
//    (전체·팀 구분, 반복 일정 펼치기는 앱이 미리 해 둠 → 여기서는 그리기만)
//  - 월/주/일 전환, 이전·다음, 전체/팀/내 켜고 끄기는 위젯 안에서 바로 동작
//  - 날짜를 누르면 바탕화면 위 작은 창(DiaryPopupActivity)이 열림
// ==========================================================
class DiaryWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, mgr: AppWidgetManager, ids: IntArray) {
        for (id in ids) DiaryWidgetDraw.render(context, mgr, id)
    }

    override fun onAppWidgetOptionsChanged(context: Context, mgr: AppWidgetManager, id: Int, newOptions: Bundle) {
        DiaryWidgetDraw.render(context, mgr, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val a = intent.action ?: return
        if (!a.startsWith(PFX)) return
        val p = context.getSharedPreferences(STATE, Context.MODE_PRIVATE)
        val e = p.edit()
        val key = "off_" + (p.getString("view", "month") ?: "month")
        when (a.removePrefix(PFX)) {
            "prev" -> e.putInt(key, p.getInt(key, 0) - 1)
            "next" -> e.putInt(key, p.getInt(key, 0) + 1)
            "today" -> { e.putInt("off_month", 0); e.putInt("off_week", 0); e.putInt("off_day", 0) }
            "v_month" -> e.putString("view", "month")
            "v_week" -> e.putString("view", "week")
            "v_day" -> e.putString("view", "day")
            "t_all" -> e.putBoolean("showAll", !p.getBoolean("showAll", true))
            "t_team" -> e.putBoolean("showTeam", !p.getBoolean("showTeam", true))
            "t_mine" -> e.putBoolean("showMine", !p.getBoolean("showMine", true))
        }
        e.apply()
        updateAll(context)
    }

    companion object {
        const val PFX = "com.f2telecom.f2_telecom.DIARY_"
        const val STATE = "diary_widget_state"

        fun updateAll(context: Context) {
            try {
                val mgr = AppWidgetManager.getInstance(context)
                val ids = mgr.getAppWidgetIds(ComponentName(context, DiaryWidgetProvider::class.java))
                for (id in ids) DiaryWidgetDraw.render(context, mgr, id)
            } catch (e: Throwable) {
            }
        }

        // 앱 ↔ 위젯 연결: update = 위젯 다시 그리기, openApp = 앱 본 화면 열기
        fun registerChannel(engine: FlutterEngine, context: Context, onDone: (() -> Unit)? = null) {
            val app = context.applicationContext
            DiarySyncWorker.schedule(app) // 약 1시간마다 새 일정 받기 예약 (이미 있으면 그대로)
            MethodChannel(engine.dartExecutor.binaryMessenger, "f2telecom/diary_widget")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "update" -> { updateAll(app); result.success(true) }
                        // 화면 없이 실행된 일정 받기가 끝났다는 신호
                        "bgDone" -> { result.success(true); onDone?.invoke() }
                        // 정확한 시각 알람이 허용돼 있는지 (안드로이드 12 이상)
                        "exactState" -> {
                            val ok = try {
                                Build.VERSION.SDK_INT < 31 ||
                                    (app.getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
                            } catch (e: Throwable) { true }
                            result.success(ok)
                        }
                        // 휴대폰 설정의 '알람 및 리마인더' 화면 열기
                        "openExactSettings" -> {
                            try {
                                if (Build.VERSION.SDK_INT >= 31) {
                                    app.startActivity(
                                        Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:" + app.packageName))
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    )
                                }
                                result.success(true)
                            } catch (e: Throwable) {
                                result.success(false)
                            }
                        }
                        // 내 일정 알림 목록을 폰 알람에 걸기
                        "setAlarms" -> { DiaryAlarms.set(app, (call.arguments as? String) ?: "[]"); result.success(true) }
                        // 알림 허용 묻기 (안드로이드 13 이상, 아직 허용 안 했을 때만 창이 뜸)
                        "askNotify" -> {
                            try {
                                val act = context as? Activity
                                if (Build.VERSION.SDK_INT >= 33 && act != null &&
                                    act.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED
                                ) {
                                    act.requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 7399)
                                }
                            } catch (e: Throwable) {
                            }
                            result.success(true)
                        }
                        "openApp" -> {
                            try {
                                val i = app.packageManager.getLaunchIntentForPackage(app.packageName)
                                if (i != null) {
                                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    app.startActivity(i)
                                }
                                result.success(i != null)
                            } catch (e: Throwable) {
                                result.success(false)
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
        }
    }
}

object DiaryWidgetDraw {
    private class Ent(val text: String, val kind: Int) // 0 전체 / 1 팀 / 2 내
    private class Occ(val s: Int, val e: Int, val t: String) // 내 일정 한 회차 (시작일~종료일)
    private class Seg(var start: Int, val text: String, val color: Int, val order: Int, val multi: Boolean,
                      val contL: Boolean, var contR: Boolean) {
        var span = 1
        var lane = 0
        var tall = false
        var dim = false // 이전 달·다음 달 날짜의 일정 (희미하게)
    }

    private class Theme(val bg: Int, val text: Int, val sub: Int, val line: Int, val tabBg: Int, val tabOn: Int,
                        val sun: Int, val sat: Int, val todayBg: Int, val todayText: Int, val chipOff: Int)

    private val DARK = Theme(0x1B2632, 0xFFFFFF, 0xC9D6E2, 0x3A4B5C, 0x101820, 0x3A4B5C,
        0xFF8A8A, 0x7FB4FF, 0xFFFFFF, 0x1B2632, 0x8A9AA9)
    private val LIGHT = Theme(0xFFFFFF, 0x1B2632, 0x4A5A69, 0xD3DAE1, 0xE4E9EE, 0xFFFFFF,
        0xC62828, 0x1558B0, 0x1B2632, 0xFFFFFF, 0x7A8996)
    private val WEEK = arrayOf("일", "월", "화", "수", "목", "금", "토")

    // ---------------- 날짜 계산 (1970-01-01 부터 며칠째인지로 다룸) ----------------
    private fun utc(): Calendar = Calendar.getInstance(TimeZone.getTimeZone("UTC"))
    private fun epoch(y: Int, m: Int, d: Int): Int {
        val c = utc(); c.clear(); c.set(y, m - 1, d)
        return (c.timeInMillis / 86400000L).toInt()
    }
    private fun ymd(ep: Int): IntArray {
        val c = utc(); c.timeInMillis = ep.toLong() * 86400000L
        return intArrayOf(c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))
    }
    private fun key(ep: Int): String {
        val a = ymd(ep)
        return String.format("%04d-%02d-%02d", a[0], a[1], a[2])
    }
    private fun parse(s: String): Int {
        return try {
            epoch(s.substring(0, 4).toInt(), s.substring(5, 7).toInt(), s.substring(8, 10).toInt())
        } catch (e: Exception) { Int.MIN_VALUE }
    }
    private fun dow(ep: Int): Int = ((ep + 4) % 7 + 7) % 7 // 일=0
    private fun todayEp(): Int {
        val c = Calendar.getInstance()
        return epoch(c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))
    }

    private fun col(rgb: Int, alpha: Int = 255): Int = Color.argb(alpha, (rgb shr 16) and 255, (rgb shr 8) and 255, rgb and 255)

    // ---------------- 그리기 상태 ----------------
    private class Ctx(val c: Canvas, val u: Float, val W: Float, val H: Float, val th: Theme, val data: JSONObject?,
                      val showAll: Boolean, val showTeam: Boolean, val showMine: Boolean, val canTeam: Boolean,
                      val colAll: Int, val colTeam: Int, val colMine: Int, val size: Int, val ws: Int,
                      val red: HashSet<String>, val blue: HashSet<String>, val occ: List<Occ>, val today: Int,
                      val first: Int = 0) {
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        // 일정 표시 순서 (다이어리 설정): 0 전체→팀→내 / 1 팀→내→전체 / 2 내→팀→전체 — 작을수록 위·앞
        private val orders = arrayOf(intArrayOf(0, 1, 2), intArrayOf(1, 2, 0), intArrayOf(2, 1, 0))
        fun rank(kind: Int): Int { val r = orders[first.coerceIn(0, 2)].indexOf(kind); return if (r < 0) 9 else r }
        // 그 날짜의 일정 전부 (전체·팀 + 내), 설정한 순서로
        fun allOn(ep: Int): List<Ent> {
            val items = ArrayList<Ent>()
            items.addAll(teamOn(ep))
            for (o in mineOn(ep)) items.add(Ent(o.t, 2))
            return items.sortedBy { rank(it.kind) } // sortedBy 는 같은 순위끼리 원래 순서 유지
        }
        fun text(s: String, x: Float, cy: Float, sizeDp: Float, color: Int, bold: Boolean = false,
                 align: Paint.Align = Paint.Align.LEFT, alpha: Int = 255) {
            p.style = Paint.Style.FILL
            p.textSize = sizeDp * u
            p.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            p.color = if (Color.alpha(color) == 0) col(color, alpha) else color
            p.textAlign = align
            c.drawText(s, x, cy - (p.ascent() + p.descent()) / 2f, p)
        }
        fun rr(l: Float, t: Float, r: Float, b: Float, rad: Float, color: Int, stroke: Float = 0f) {
            p.color = color
            if (stroke > 0f) { p.style = Paint.Style.STROKE; p.strokeWidth = stroke } else p.style = Paint.Style.FILL
            c.drawRoundRect(RectF(l, t, r, b), rad, rad, p)
            p.style = Paint.Style.FILL
        }
        fun kindColor(k: Int): Int = col(if (k == 0) colAll else if (k == 1) colTeam else colMine)
        fun dateColor(ep: Int): Int {
            val k = key(ep)
            val d = dow(ep)
            return if (red.contains(k) || d == 0) th.sun else if (blue.contains(k) || d == 6) th.sat else th.text
        }
        // 그 날짜의 전체·팀 일정 (켜고 끈 상태 반영)
        fun teamOn(ep: Int): List<Ent> {
            val out = ArrayList<Ent>()
            if (!canTeam) return out
            val arr = data?.optJSONObject("days")?.optJSONArray(key(ep)) ?: return out
            for (i in 0 until arr.length()) {
                val it = arr.optJSONArray(i) ?: continue
                val flag = it.optInt(0, 0) // 0 전체에만 / 1 내 팀 / 2 빈 줄 아래 일정 중 내 것(전체에는 안 나옴)
                val t = it.optString(1, "")
                if (flag >= 1 && showTeam) out.add(Ent(t, 1)) else if (showAll && flag != 2) out.add(Ent(t, 0))
            }
            return out
        }
        fun mineOn(ep: Int): List<Occ> = if (!showMine) emptyList() else occ.filter { ep >= it.s && ep <= it.e }
    }

    fun render(context: Context, mgr: AppWidgetManager, id: Int) {
        try {
            renderInner(context, mgr, id)
        } catch (e: Throwable) {
            // 그리기 실패해도 위젯이 죽지 않게
        }
    }

    private fun renderInner(context: Context, mgr: AppWidgetManager, id: Int) {
        val opt = mgr.getAppWidgetOptions(id)
        val portrait = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        var wDp = opt.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 0)
        var hDp = opt.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
        if (wDp <= 0) wDp = 320
        if (hDp <= 0) hDp = 420
        var u = context.resources.displayMetrics.density
        while (wDp * u * hDp * u > 1500000f && u > 1f) u *= 0.9f // 그림이 너무 커지지 않게
        val W = wDp * u
        val H = hDp * u

        // 앱이 저장해 둔 자료
        val raw = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.diary_widget_data", null)
        val data: JSONObject? = try { if (raw != null) JSONObject(raw) else null } catch (e: Exception) { null }
        val st = data?.optJSONObject("st")
        val state = context.getSharedPreferences(DiaryWidgetProvider.STATE, Context.MODE_PRIVATE)
        val view = state.getString("view", "month") ?: "month"
        val th = if (st?.optBoolean("dark", true) != false) DARK else LIGHT
        val red = HashSet<String>()
        val blue = HashSet<String>()
        data?.optJSONArray("red")?.let { for (i in 0 until it.length()) red.add(it.optString(i)) }
        data?.optJSONArray("blue")?.let { for (i in 0 until it.length()) blue.add(it.optString(i)) }
        val occ = ArrayList<Occ>()
        data?.optJSONArray("mine")?.let {
            for (i in 0 until it.length()) {
                val a = it.optJSONArray(i) ?: continue
                val s = parse(a.optString(0)); val e = parse(a.optString(1))
                if (s != Int.MIN_VALUE && e != Int.MIN_VALUE) occ.add(Occ(s, maxOf(s, e), a.optString(2)))
            }
        }

        val bmp = Bitmap.createBitmap(W.toInt().coerceAtLeast(1), H.toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val g = Ctx(Canvas(bmp), u, W, H, th, data,
            state.getBoolean("showAll", true), state.getBoolean("showTeam", true), state.getBoolean("showMine", true),
            data?.optBoolean("canTeam", false) ?: false,
            st?.optInt("all", 0x2A7A74) ?: 0x2A7A74, st?.optInt("team", 0x2563C9) ?: 0x2563C9, st?.optInt("my", 0x6A4FD0) ?: 0x6A4FD0,
            (st?.optInt("size", 1) ?: 1).coerceIn(0, 2), if ((st?.optInt("ws", 0) ?: 0) == 1) 1 else 0,
            red, blue, occ, todayEp(), (st?.optInt("first", 0) ?: 0).coerceIn(0, 2))

        // 배경 (설정의 투명도 반영)
        val alphaPct = (st?.optInt("alpha", 0) ?: 0).coerceIn(0, 60)
        g.rr(0f, 0f, W, H, 22f * u, col(th.bg, 255 - alphaPct * 255 / 100))

        val pad = 10f * u
        val bodyTop = pad + 76f * u
        val bodyBottom = H - pad
        val views = RemoteViews(context.packageName, R.layout.diary_widget)

        // ---- 기준 날짜와 제목
        val t = g.today
        val ty = ymd(t)
        var title: String
        var rows = 6
        var gridStart = 0
        var month = 0
        var weekStart = 0
        var dayEp = t
        if (view == "month") {
            val first = epoch(ty[0], ty[1] + state.getInt("off_month", 0), 1)
            val fy = ymd(first)
            val daysIn = epoch(fy[0], fy[1] + 1, 1) - first
            val back = (dow(first) - g.ws + 7) % 7
            gridStart = first - back
            rows = (back + daysIn + 6) / 7
            month = fy[1]
            title = "${fy[0]}년 ${fy[1]}월"
        } else if (view == "week") {
            val base = t + 7 * state.getInt("off_week", 0)
            weekStart = base - (dow(base) - g.ws + 7) % 7
            val a = ymd(weekStart); val b = ymd(weekStart + 6)
            title = "${a[1]}월 ${a[2]}일 ~ ${if (b[1] == a[1]) "" else "${b[1]}월 "}${b[2]}일"
        } else {
            dayEp = t + state.getInt("off_day", 0)
            val a = ymd(dayEp)
            title = "${a[1]}월 ${a[2]}일 (${WEEK[dow(dayEp)]})"
        }

        drawHeader(g, pad, title, ty[2])
        drawTabs(g, pad, pad + 40f * u, view)
        when (view) {
            "month" -> drawMonth(g, pad, bodyTop, bodyBottom, gridStart, rows, month)
            "week" -> drawWeek(g, pad, bodyTop, bodyBottom, weekStart)
            else -> drawDay(g, pad, bodyTop, bodyBottom, dayEp)
        }
        if (data == null) {
            g.rr(pad, H / 2f - 22f * u, W - pad, H / 2f + 22f * u, 10f * u, col(th.tabBg, 235))
            g.text("앱에서 다이어리를 한 번 열어 주세요", W / 2f, H / 2f, 13f, col(th.text), true, Paint.Align.CENTER)
        }

        // ---- 누름 영역 연결
        views.setImageViewBitmap(R.id.dw_img, bmp)
        views.setOnClickPendingIntent(R.id.dw_prev, bc(context, "prev"))
        views.setOnClickPendingIntent(R.id.dw_next, bc(context, "next"))
        views.setOnClickPendingIntent(R.id.dw_today, bc(context, "today"))
        views.setOnClickPendingIntent(R.id.dw_title, bc(context, "today"))
        views.setOnClickPendingIntent(R.id.dw_gear, popup(context, "full/settings"))
        views.setOnClickPendingIntent(R.id.dw_vm, bc(context, "v_month"))
        views.setOnClickPendingIntent(R.id.dw_vw, bc(context, "v_week"))
        views.setOnClickPendingIntent(R.id.dw_vd, bc(context, "v_day"))
        views.setOnClickPendingIntent(R.id.dw_ta, bc(context, "t_all"))
        views.setOnClickPendingIntent(R.id.dw_tt, bc(context, "t_team"))
        views.setOnClickPendingIntent(R.id.dw_tm, bc(context, "t_mine"))
        views.setViewVisibility(R.id.dw_month, if (view == "month") View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.dw_week, if (view == "week") View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.dw_day, if (view == "day") View.VISIBLE else View.GONE)
        val res = context.resources
        val pkg = context.packageName
        if (view == "month") {
            for (r in 0 until 6) {
                views.setViewVisibility(res.getIdentifier("dw_r$r", "id", pkg), if (r < rows) View.VISIBLE else View.GONE)
            }
            for (i in 0 until rows * 7) {
                views.setOnClickPendingIntent(res.getIdentifier("dw_c$i", "id", pkg), popup(context, "day/" + key(gridStart + i)))
            }
        } else if (view == "week") {
            for (i in 0 until 7) {
                views.setOnClickPendingIntent(res.getIdentifier("dw_w$i", "id", pkg), popup(context, "day/" + key(weekStart + i)))
            }
        } else {
            views.setOnClickPendingIntent(R.id.dw_day, popup(context, "day/" + key(dayEp)))
        }
        mgr.updateAppWidget(id, views)
    }

    private fun bc(context: Context, action: String): PendingIntent {
        val i = Intent(context, DiaryWidgetProvider::class.java).setAction(DiaryWidgetProvider.PFX + action)
        return PendingIntent.getBroadcast(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun popup(context: Context, path: String): PendingIntent {
        val i = Intent(context, DiaryPopupActivity::class.java)
            .setData(Uri.parse("f2diary://$path"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        return PendingIntent.getActivity(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    // ---------------- 윗줄: ‹ 제목 › [오늘] 설정 ----------------
    private fun drawHeader(g: Ctx, pad: Float, title: String, todayNum: Int) {
        val u = g.u
        val cy = pad + 20f * u
        val tc = col(g.th.text)
        fun chevron(cx: Float, dir: Float) {
            val path = Path()
            path.moveTo(cx + dir * 4f * u, cy - 8f * u)
            path.lineTo(cx - dir * 4f * u, cy)
            path.lineTo(cx + dir * 4f * u, cy + 8f * u)
            g.p.color = tc; g.p.style = Paint.Style.STROKE; g.p.strokeWidth = 2.2f * u
            g.p.strokeCap = Paint.Cap.ROUND; g.p.strokeJoin = Paint.Join.ROUND
            g.c.drawPath(path, g.p)
            g.p.style = Paint.Style.FILL
        }
        val right = g.W - pad
        chevron(pad + 18f * u, 1f)
        chevron(right - 80f * u - 18f * u, -1f)
        // 제목: 자리가 좁으면 글자를 줄임
        val x0 = pad + 36f * u
        val x1 = right - 80f * u - 36f * u
        var size = 18f
        g.p.typeface = Typeface.DEFAULT_BOLD
        g.p.textSize = size * u
        while (size > 10f && g.p.measureText(title) > x1 - x0) { size -= 1f; g.p.textSize = size * u }
        g.text(title, (x0 + x1) / 2f, cy, size, tc, true, Paint.Align.CENTER)
        // 오늘로 이동
        val bx = right - 60f * u
        g.rr(bx - 12f * u, cy - 12f * u, bx + 12f * u, cy + 12f * u, 5f * u, tc, 2f * u)
        g.text(todayNum.toString(), bx, cy, 11f, tc, true, Paint.Align.CENTER)
        // 설정 (세 줄 조절 막대 모양)
        val sx = right - 20f * u
        g.p.color = tc; g.p.strokeWidth = 2f * u; g.p.strokeCap = Paint.Cap.ROUND
        for (k in -1..1) {
            val y = cy + k * 6f * u
            g.c.drawLine(sx - 9f * u, y, sx + 9f * u, y, g.p)
            g.c.drawCircle(sx + (if (k == 0) -3f else 4f) * u, y, 2.6f * u, g.p)
        }
    }

    // ---------------- 둘째 줄: 월/주/일 + 전체/팀/내 ----------------
    private fun drawTabs(g: Ctx, pad: Float, top: Float, view: String) {
        val u = g.u
        val th = g.th
        val cy = top + 18f * u
        val gx0 = pad
        val gx1 = g.W - pad - 132f * u
        g.rr(gx0, top + 2f * u, gx1 - 4f * u, top + 34f * u, 10f * u, col(th.tabBg))
        val tw = (gx1 - gx0) / 3f
        val names = arrayOf("월", "주", "일")
        val keys = arrayOf("month", "week", "day")
        for (i in 0..2) {
            val on = view == keys[i]
            val l = gx0 + tw * i
            val r = l + tw - (if (i == 2) 4f * u else 0f)
            if (on) g.rr(l + 3f * u, top + 5f * u, r - 3f * u, top + 31f * u, 8f * u, col(th.tabOn))
            g.text(names[i], (l + r) / 2f, cy, 13f, col(if (on) th.text else th.sub), true, Paint.Align.CENTER)
        }
        val labels = arrayOf("전체", "팀", "내")
        val ons = booleanArrayOf(g.showAll && g.canTeam, g.showTeam && g.canTeam, g.showMine)
        for (i in 0..2) {
            val cx = gx1 + 44f * u * i + 22f * u
            val l = cx - 20f * u; val r = cx + 20f * u
            if (ons[i]) {
                g.rr(l, cy - 14f * u, r, cy + 14f * u, 14f * u, g.kindColor(i))
                g.text(labels[i], cx, cy, 12.5f, Color.WHITE, true, Paint.Align.CENTER)
            } else {
                g.rr(l, cy - 14f * u, r, cy + 14f * u, 14f * u, col(th.chipOff), 1f * u)
                g.text(labels[i], cx, cy, 12.5f, col(th.sub), true, Paint.Align.CENTER)
            }
        }
    }

    private fun chipFont(g: Ctx): Float = floatArrayOf(9f, 10.5f, 12f)[g.size]

    // 칸 안에 글자를 그림 (칸 밖으로 나가는 부분은 잘림). lines = 1 또는 2
    private fun chipText(g: Ctx, s: String, l: Float, t: Float, r: Float, b: Float, sizeDp: Float, center: Boolean, lines: Int,
                         textAlpha: Int = 255) {
        val u = g.u
        g.p.typeface = Typeface.DEFAULT
        g.p.textSize = sizeDp * u
        g.p.color = Color.argb(textAlpha, 255, 255, 255)
        g.p.style = Paint.Style.FILL
        g.c.save()
        g.c.clipRect(l, t, r, b)
        val inner = r - l - 5f * u
        val lh = sizeDp * u + 2f * u
        if (lines <= 1) {
            val w = g.p.measureText(s)
            val cy = (t + b) / 2f
            if (center && w <= inner) {
                g.p.textAlign = Paint.Align.CENTER
                g.c.drawText(s, (l + r) / 2f, cy - (g.p.ascent() + g.p.descent()) / 2f, g.p)
            } else {
                g.p.textAlign = Paint.Align.LEFT
                g.c.drawText(s, l + 2.5f * u, cy - (g.p.ascent() + g.p.descent()) / 2f, g.p)
            }
        } else {
            g.p.textAlign = Paint.Align.LEFT
            val n = g.p.breakText(s, true, inner, null).coerceAtLeast(1).coerceAtMost(s.length)
            val y1 = t + 2f * u + lh / 2f
            g.c.drawText(s.substring(0, n), l + 2.5f * u, y1 - (g.p.ascent() + g.p.descent()) / 2f, g.p)
            if (n < s.length) {
                g.c.drawText(s.substring(n), l + 2.5f * u, y1 + lh - (g.p.ascent() + g.p.descent()) / 2f, g.p)
            }
        }
        g.c.restore()
    }

    // ---------------- 월 ----------------
    private fun drawMonth(g: Ctx, pad: Float, top: Float, bottom: Float, gridStart: Int, rows: Int, month: Int) {
        val u = g.u
        val th = g.th
        val x0 = pad
        val cw = (g.W - pad * 2f) / 7f
        // 요일
        for (i in 0..6) {
            val d = (i + g.ws) % 7
            g.text(WEEK[d], x0 + cw * i + cw / 2f, top + 9f * u, 11.5f,
                col(if (d == 0) th.sun else if (d == 6) th.sat else th.sub), false, Paint.Align.CENTER)
        }
        g.p.color = col(th.line); g.p.strokeWidth = 1f * u
        g.c.drawLine(x0, top + 19f * u, g.W - pad, top + 19f * u, g.p)
        val gridTop = top + 20f * u
        val rh = (bottom - gridTop) / rows
        val fs = chipFont(g)
        val rowPx = fs * u + 4f * u
        val gap = 2f * u
        val numH = 22f * u
        for (w in 0 until rows) {
            val wt = gridTop + rh * w
            val ws = gridStart + w * 7
            val maxLanes = (((rh - numH - 2f * u) + gap) / (rowPx + gap)).toInt().coerceAtLeast(1)
            // 날짜 숫자
            val raw = ArrayList<Seg>()
            val openSegs = HashMap<Occ, Seg>()
            var prevIn: Boolean? = null
            val segOcc = ArrayList<Pair<Occ, Seg>>() // 내 일정 조각 → 원래 일정 (오른쪽 이어짐 계산용)
            for (c in 0..6) {
                val ep = ws + c
                val a = ymd(ep)
                val inMonth = a[1] == month
                val alpha = if (inMonth) 255 else 110
                val cx = x0 + cw * c + cw / 2f
                val isToday = ep == g.today
                if (isToday) g.rr(cx - 11f * u, wt + 2f * u, cx + 11f * u, wt + 20f * u, 6f * u, col(th.todayBg))
                g.text(a[2].toString(), cx, wt + 11f * u, 12.5f,
                    col(if (isToday) th.todayText else g.dateColor(ep), alpha), true, Paint.Align.CENTER)
                // 이전 달·다음 달 날짜도 일정을 그림 (희미하게) — 이번 달이 끝난 뒤에도 일정이 있다는 걸 미리 보여 줌
                // 이번 달 ↔ 다른 달이 바뀌는 곳에서 여러 날 일정은 끊어서 따로 그림 (진하기를 다르게)
                if (prevIn != null && prevIn != inMonth) openSegs.clear()
                prevIn = inMonth
                for (e in g.teamOn(ep)) raw.add(Seg(c, e.text, g.kindColor(e.kind), e.kind, false, false, false).also { it.dim = !inMonth })
                for (o in g.mineOn(ep)) {
                    val s = openSegs[o]
                    if (s != null) s.span++
                    else {
                        val ns = Seg(c, o.t, g.kindColor(2), 2, o.e > o.s, o.e > o.s && ep > o.s, false)
                        ns.dim = !inMonth
                        openSegs[o] = ns
                        segOcc.add(Pair(o, ns))
                        raw.add(ns)
                    }
                }
            }
            for ((o, s) in segOcc) if (s.multi) s.contR = o.e > ws + s.start + s.span - 1
            // 설정한 순서(전체/팀/내)가 먼저인 일정이 위 줄 → 그다음 긴 막대 먼저
            raw.sortWith(compareBy<Seg>({ g.rank(it.order) }, { -it.span }, { it.start }))
            val lanes = ArrayList<BooleanArray>()
            for (s in raw) {
                var lane = 0
                while (true) {
                    if (lanes.size <= lane) lanes.add(BooleanArray(7))
                    var free = true
                    for (k in s.start until s.start + s.span) if (lanes[lane][k]) free = false
                    if (free) break
                    lane++
                }
                for (k in s.start until s.start + s.span) lanes[lane][k] = true
                s.lane = lane
            }
            val hidden = IntArray(7)
            for (s in raw) {
                if (s.lane >= maxLanes) {
                    for (k in s.start until s.start + s.span) hidden[k]++
                    continue
                }
                if (!s.multi && s.lane + 1 < maxLanes && !(lanes.size > s.lane + 1 && lanes[s.lane + 1][s.start])) {
                    if (lanes.size <= s.lane + 1) lanes.add(BooleanArray(7))
                    lanes[s.lane + 1][s.start] = true
                    s.tall = true
                }
                val l = x0 + cw * s.start + (if (s.contL) 0f else 1.5f * u)
                val r = x0 + cw * (s.start + s.span) - (if (s.contR) 0f else 1.5f * u)
                val t = wt + numH + s.lane * (rowPx + gap)
                val b = t + (if (s.tall) rowPx * 2f + gap else rowPx)
                // 다른 달 일정: 칸 색과 글자를 반쯤 투명하게
                val fill = if (s.dim) Color.argb(95, Color.red(s.color), Color.green(s.color), Color.blue(s.color)) else s.color
                g.rr(l, t, r, b, 3.5f * u, fill)
                // 이어지는 쪽 끝은 각지게
                if (s.contL) { g.p.color = fill; g.c.drawRect(l, t, l + 4f * u, b, g.p) }
                if (s.contR) { g.p.color = fill; g.c.drawRect(r - 4f * u, t, r, b, g.p) }
                chipText(g, s.text, l, t, r, b, fs, s.multi, if (s.tall) 2 else 1, if (s.dim) 150 else 255)
            }
            for (c in 0..6) {
                if (hidden[c] > 0) {
                    g.text("+${hidden[c]}", x0 + cw * (c + 1) - 1.5f * u, wt + 11f * u, 8.5f, col(th.sub), true, Paint.Align.RIGHT)
                }
            }
        }
    }

    // ---------------- 주 ----------------
    private fun drawWeek(g: Ctx, pad: Float, top: Float, bottom: Float, weekStart: Int) {
        val u = g.u
        val th = g.th
        val rh = (bottom - top) / 7f
        val fs = chipFont(g) + 1.5f
        val ch = fs * u + 6f * u
        for (i in 0..6) {
            val ep = weekStart + i
            val t = top + rh * i
            g.p.color = col(th.line); g.p.strokeWidth = 1f * u
            g.c.drawLine(pad, t, g.W - pad, t, g.p)
            val a = ymd(ep)
            val cy = t + rh / 2f
            val isToday = ep == g.today
            if (isToday) g.rr(pad + 2f * u, cy - 12f * u, pad + 28f * u, cy + 12f * u, 6f * u, col(th.todayBg))
            g.text(a[2].toString(), pad + 15f * u, cy, 14f, col(if (isToday) th.todayText else g.dateColor(ep)), true, Paint.Align.CENTER)
            val d = dow(ep)
            g.text(WEEK[d], pad + 34f * u, cy, 12f, col(if (d == 0) th.sun else if (d == 6) th.sat else th.sub))
            // 일정 칸: 옆으로 이어 놓고 넘치면 다음 줄 (설정한 순서로)
            val items = g.allOn(ep)
            val x0 = pad + 54f * u
            val x1 = g.W - pad
            g.p.typeface = Typeface.DEFAULT
            g.p.textSize = fs * u
            val lines = ((rh - 4f * u + 3f * u) / (ch + 3f * u)).toInt().coerceAtLeast(1)
            val totalH = lines * ch + (lines - 1) * 3f * u
            var x = x0
            var line = 0
            g.c.save()
            g.c.clipRect(x0, t + 1f * u, x1, t + rh - 1f * u)
            for (e in items) {
                g.p.textSize = fs * u
                var w = g.p.measureText(e.text) + 10f * u
                if (w > x1 - x0) w = x1 - x0
                if (x + w > x1 && x > x0) { line++; x = x0 }
                if (line >= lines) break
                val ct = cy - totalH / 2f + line * (ch + 3f * u)
                g.rr(x, ct, x + w, ct + ch, 4f * u, g.kindColor(e.kind))
                chipText(g, e.text, x + 2.5f * u, ct, x + w, ct + ch, fs, false, 1)
                x += w + 4f * u
            }
            g.c.restore()
        }
    }

    // ---------------- 일 ----------------
    private fun drawDay(g: Ctx, pad: Float, top: Float, bottom: Float, ep: Int) {
        val u = g.u
        val th = g.th
        g.p.color = col(th.line); g.p.strokeWidth = 1f * u
        g.c.drawLine(pad, top, g.W - pad, top, g.p)
        val items = g.allOn(ep) // 설정한 순서로
        if (items.isEmpty()) {
            g.text("일정이 없습니다. 눌러서 내 일정을 추가하세요.", g.W / 2f, top + 30f * u, 12.5f, col(th.sub), false, Paint.Align.CENTER)
            return
        }
        val names = arrayOf("전체 일정", "팀 일정", "내 일정")
        val ch = 44f * u
        var y = top + 8f * u
        g.c.save()
        g.c.clipRect(pad, top, g.W - pad, bottom)
        for (e in items) {
            if (y > bottom) break
            g.rr(pad, y, g.W - pad, y + ch, 9f * u, g.kindColor(e.kind))
            g.text(names[e.kind], pad + 10f * u, y + 12f * u, 9.5f, Color.WHITE)
            chipText(g, e.text, pad + 7.5f * u, y + 19f * u, g.W - pad - 6f * u, y + ch - 3f * u, 14f, false, 1)
            y += ch + 6f * u
        }
        g.c.restore()
    }
}
