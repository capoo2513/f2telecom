package com.f2telecom.f2_telecom

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

// ==========================================================
// [다이어리 알림] 내 일정 알림 (2026-11-16)
//  - 앱(lib/diary/diary_widget.dart)이 앞으로 한 달 안의 알림 목록을 넘겨주면 폰의 알람에 걸어 둠
//  - 폰을 껐다 켜거나 앱을 업데이트하면 저장해 둔 목록으로 다시 걸어 둠
//  - 휴대폰 설정에서 '알람 및 리마인더'가 꺼져 있으면 몇 분 늦게 울릴 수 있음
// ==========================================================
object DiaryAlarms {
    private const val PREF = "diary_alarms"
    private const val BASE = 71000
    const val CHANNEL = "diary_alarm"
    const val ACTION = "com.f2telecom.f2_telecom.DIARY_ALARM"

    fun set(context: Context, json: String) {
        try {
            val p = context.getSharedPreferences(PREF, Context.MODE_PRIVATE)
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val old = p.getInt("count", 0)
            for (i in 0 until old) am.cancel(pending(context, i, null))
            val arr = try { JSONArray(json) } catch (e: Exception) { JSONArray() }
            p.edit().putString("list", arr.toString()).putInt("count", arr.length()).apply()
            arm(context, arr)
        } catch (e: Throwable) {
        }
    }

    fun rearm(context: Context) {
        try {
            val s = context.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString("list", null) ?: return
            arm(context, JSONArray(s))
        } catch (e: Throwable) {
        }
    }

    private fun arm(context: Context, arr: JSONArray) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val now = System.currentTimeMillis()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val at = o.optLong("at", 0L)
            if (at <= now) continue
            val pi = pending(context, i, o)
            try {
                if (Build.VERSION.SDK_INT >= 31 && !am.canScheduleExactAlarms()) {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi) // 정확한 알람 허용이 없으면 조금 늦을 수 있음
                } else {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
                }
            } catch (e: SecurityException) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
            }
        }
    }

    private fun pending(context: Context, i: Int, o: JSONObject?): PendingIntent {
        val intent = Intent(context, DiaryAlarmReceiver::class.java)
            .setAction(ACTION)
            .setData(Uri.parse("f2alarm://item/$i"))
        if (o != null) {
            intent.putExtra("id", BASE + i)
            intent.putExtra("title", o.optString("title", "일정"))
            intent.putExtra("body", o.optString("body", ""))
            intent.putExtra("day", o.optString("day", ""))
        }
        return PendingIntent.getBroadcast(
            context, BASE + i, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}

class DiaryAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val a = intent.action ?: ""
        if (a == Intent.ACTION_BOOT_COMPLETED || a == Intent.ACTION_MY_PACKAGE_REPLACED) {
            DiaryAlarms.rearm(context)
            return
        }
        if (a != DiaryAlarms.ACTION) return
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 26) {
                nm.createNotificationChannel(
                    NotificationChannel(DiaryAlarms.CHANNEL, "다이어리 일정 알림", NotificationManager.IMPORTANCE_HIGH)
                )
            }
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED
            ) return
            val id = intent.getIntExtra("id", 71000)
            val day = intent.getStringExtra("day") ?: ""
            // 알림을 누르면 그 날짜의 작은 창이 열림
            val open = PendingIntent.getActivity(
                context, id,
                Intent(context, DiaryPopupActivity::class.java)
                    .setData(Uri.parse("f2diary://day/$day"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val n = NotificationCompat.Builder(context, DiaryAlarms.CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_my_calendar)
                .setContentTitle(intent.getStringExtra("title") ?: "일정")
                .setContentText(intent.getStringExtra("body") ?: "")
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setContentIntent(open)
                .build()
            nm.notify(id, n)
        } catch (e: Throwable) {
        }
    }
}
