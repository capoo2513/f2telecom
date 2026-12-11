package com.f2telecom.f2_telecom

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

// ==========================================================
// [다이어리 위젯] 앱을 열지 않아도 약 1시간마다 새 일정을 받아 위젯·알림을 갱신 (2026-11-16)
//  - 화면 없이 앱의 일정 받기 부분(lib/main.dart 의 diaryWidgetBackground)만 잠깐 실행
//  - 인터넷이 될 때만 실행. 안드로이드가 배터리 상황에 따라 간격을 늦출 수 있음
// ==========================================================
class DiarySyncWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    @Volatile
    private var engine: FlutterEngine? = null

    override fun doWork(): Result {
        val main = Handler(Looper.getMainLooper())
        val latch = CountDownLatch(1)
        main.post {
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
                val e = FlutterEngine(applicationContext)
                engine = e
                // 일정 받기가 끝나면 앱 쪽에서 bgDone 신호를 보냄
                DiaryWidgetProvider.registerChannel(e, applicationContext) { latch.countDown() }
                e.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "diaryWidgetBackground")
                )
            } catch (t: Throwable) {
                latch.countDown()
            }
        }
        try {
            latch.await(90, TimeUnit.SECONDS) // 오래 걸리면 그만둠
        } catch (e: InterruptedException) {
        }
        main.post { destroyEngine() }
        return Result.success()
    }

    override fun onStopped() {
        Handler(Looper.getMainLooper()).post { destroyEngine() }
    }

    private fun destroyEngine() {
        try { engine?.destroy() } catch (e: Throwable) { }
        engine = null
    }

    companion object {
        fun schedule(context: Context) {
            try {
                val req = PeriodicWorkRequest.Builder(DiarySyncWorker::class.java, 1, TimeUnit.HOURS)
                    .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                    .build()
                WorkManager.getInstance(context.applicationContext)
                    .enqueueUniquePeriodicWork("diary_widget_sync", ExistingPeriodicWorkPolicy.KEEP, req)
            } catch (e: Throwable) {
            }
        }
    }
}
