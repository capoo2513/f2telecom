package com.f2telecom.f2_telecom

import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Typeface
import android.media.AudioAttributes
import android.media.ExifInterface
import android.media.MediaScannerConnection
import android.media.SoundPool
import android.media.AudioManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

// 생체인식(local_auth)은 FlutterFragmentActivity 에서만 동작
class MainActivity : FlutterFragmentActivity() {
    private val galleryChannel = "f2telecom/gallery"
    private val bandChannel = "f2telecom/band"
    private val bandPackage = "com.nhn.android.band"
    private val cameraChannel = "f2telecom/camera"
    private val pickerChannel = "f2telecom/picker"
    private val pickShotsCode = 7301
    private var pickShotsResult: MethodChannel.Result? = null
    // [개통] 갤러리에서 고른 사진을 국소명 폴더로 옮기기 (안드로이드 11 이상, 사용자 확인 후)
    private val moveCode = 7302
    private var moveResult: MethodChannel.Result? = null
    private var moveUris: List<Uri> = emptyList()
    private var moveAlbum = ""
    private var moveNames: List<String> = emptyList()
    // [개통] 앱 갤러리용 사진 읽기 허용 (사진만 — 동영상 권한은 묻지 않음)
    private val permCode = 7303
    private var permResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // [다이어리 위젯] 앱에서 일정이 바뀌면 위젯을 다시 그리게 함
        DiaryWidgetProvider.registerChannel(flutterEngine, this)

        // [실사] 촬영 사진을 휴대폰 갤러리의 DCIM/F2실사(F2개통)/<국소명>/ 에 지정한 파일명으로 저장
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, galleryChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "saveImage") {
                    val path = call.argument<String>("path")
                    val album = call.argument<String>("album")
                    val name = call.argument<String>("name")
                    val label = call.argument<String>("label") ?: ""
                    if (path == null || album == null || name == null) {
                        result.error("ARG", "path/album/name 누락", null)
                    } else {
                        try {
                            // label 이 있으면 사진 위쪽에 글자를 새긴 사본을 갤러리에 저장 (개통 선번 등)
                            var src = path
                            var tmp: File? = null
                            if (label.isNotEmpty()) {
                                try {
                                    tmp = File(cacheDir, "stamp_" + System.currentTimeMillis() + ".jpg")
                                    makeLabeledCopy(File(path), label, tmp)
                                    src = tmp.absolutePath
                                } catch (e: Exception) {
                                    src = path // 글자 새기기 실패 시 원본 그대로
                                }
                            }
                            saveImage(src, album, name)
                            tmp?.delete()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SAVE", e.message, null)
                        }
                    }
                } else if (call.method == "mediaPermission") {
                    // 반환: {state: all|limited|denied, sdk, images, selected}
                    val ask = call.argument<Boolean>("ask") ?: true
                    if (!ask || mediaPermState() == "all") {
                        result.success(mediaPermInfo())
                    } else {
                        permResult?.success(mediaPermInfo())
                        permResult = result
                        ActivityCompat.requestPermissions(this, mediaPerms(), permCode)
                    }
                } else if (call.method == "openAppSettings") {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "canManageMedia") {
                    // 매번 묻지 않게 설정('미디어 관리 앱')이 되어 있는지: {supported: 12 이상인지, granted: 허용됐는지}
                    val sup = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    val ok = sup && MediaStore.canManageMedia(this)
                    result.success(mapOf("supported" to sup, "granted" to ok))
                } else if (call.method == "openManageMedia") {
                    // 휴대폰 설정의 '미디어 관리 앱 → F2텔레콤' 화면 열기
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            startActivity(Intent(Settings.ACTION_REQUEST_MANAGE_MEDIA, Uri.parse("package:$packageName")))
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "moveImages") {
                    // ids: 사진 id(MediaStore) / album: F2개통/<국소명> / names: 바꿀 파일 이름
                    // 반환: {status: ok|denied|unsupported|error..., moved: 옮긴 장수}
                    val ids = call.argument<List<String>>("ids") ?: emptyList()
                    val album = call.argument<String>("album") ?: ""
                    val names = call.argument<List<String>>("names") ?: emptyList()
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || ids.isEmpty() || album.isEmpty()) {
                        result.success(mapOf("status" to "unsupported", "moved" to 0))
                    } else {
                        try {
                            val uris = ids.map { ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, it.toLong()) }
                            // 다른 앱(카메라)이 찍은 사진은 수정 허락(createWriteRequest)을 받아야 옮길 수 있음
                            //  '미디어 관리 앱'(매번 묻지 않게)을 허용해 두었으면 안드로이드가 확인창 없이 바로 허락해 줌
                            //  단 안드로이드는 '사진 위치 정보 접근'(ACCESS_MEDIA_LOCATION)까지 있어야 확인창을 건너뜀
                            //  → 없으면 먼저 받고(창 없이 같이 허용됨) 진행 (2026-11-06 수정)
                            moveResult?.success(mapOf("status" to "replaced", "moved" to 0))
                            moveResult = result
                            moveUris = uris
                            moveAlbum = album
                            moveNames = names
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && !granted(permLocation)) {
                                ActivityCompat.requestPermissions(this, arrayOf(permLocation), locCode)
                            } else {
                                startWriteRequest()
                            }
                        } catch (e: Exception) {
                            moveResult = null
                            result.success(mapOf("status" to "error: ${e.message}", "moved" to 0))
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }

        // [실사] 공유 창 없이 밴드 앱으로 바로 사진+본문 전달
        // 반환값: true = 밴드 열림 / false = 밴드 미설치 (앱에서 일반 공유 창으로 대체)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, bandChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "shareToBand") {
                    val items = call.argument<List<Map<String, String>>>("items") ?: emptyList()
                    val text = call.argument<String>("text") ?: ""
                    // 사진에 글자 새기기는 시간이 걸리므로 백그라운드에서
                    Thread {
                        try {
                            val status = shareToBand(items, text)
                            runOnUiThread { result.success(status) }
                        } catch (e: Throwable) {
                            runOnUiThread { result.success("error: ${e.javaClass.simpleName} ${e.message}") }
                        }
                    }.start()
                } else {
                    result.notImplemented()
                }
            }

        // [개통] 센싱: 휴대폰 스크린샷 폴더(DCIM/Screenshots)를 바로 열어 여러 장 선택
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pickerChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "pickScreenshots") {
                    pickShotsResult?.success(null) // 이전 요청이 남아 있으면 정리
                    pickShotsResult = result
                    try {
                        startActivityForResult(screenshotIntent(), pickShotsCode)
                    } catch (e: Exception) {
                        pickShotsResult = null
                        result.error("PICK", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        // [실사] 촬영 시 찰칵 소리 + 진동 (소리 파일 미리 준비)
        try { quietPool.hashCode() } catch (e: Throwable) { }
        val camCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cameraChannel)
        camMethod = camCh
        camCh.setMethodCallHandler { call, result ->
                if (call.method == "shutter") {
                    result.success(playShutterFeedback()) // "ok" 또는 실패 이유
                } else if (call.method == "orientationStart") {
                    // 카메라 화면은 세로로 고정 → 휴대폰을 실제로 몇 도 돌렸는지는 센서로 알려줌 (0/90/180/270)
                    startOrientation()
                    result.success(lastOri)
                } else if (call.method == "orientationStop") {
                    oriListener?.disable()
                    oriListener = null
                    result.success(null)
                } else if (call.method == "fixRotation") {
                    // 가로로 들고 찍은 사진이 세로로 저장됐으면 사진 회전 정보(EXIF)를 고쳐 가로로 보이게
                    val path = call.argument<String>("path") ?: ""
                    val deg = call.argument<Int>("deg") ?: 0
                    result.success(fixRotation(path, deg))
                } else {
                    result.notImplemented()
                }
            }
    }

    // ---------------- [카메라] 가로 촬영 (2026-12-01) ----------------
    // 삼성 카메라처럼 화면 배치는 세로 그대로, 휴대폰 방향만 센서로 읽어 글자·버튼을 돌리고 사진 방향을 맞춤
    //  90 = 왼쪽 옆면이 위 (시계 방향으로 돌림), 270 = 오른쪽 옆면이 위, 180 = 거꾸로
    private var camMethod: MethodChannel? = null
    private var oriListener: android.view.OrientationEventListener? = null
    private var lastOri = 0

    private fun startOrientation() {
        if (oriListener != null) return
        val l = object : android.view.OrientationEventListener(this) {
            override fun onOrientationChanged(o: Int) {
                if (o == ORIENTATION_UNKNOWN) return
                // 경계에서 왔다 갔다 하지 않게: 지금 방향에서 60도 넘게 벗어날 때만 바꿈
                var d = Math.abs(o - lastOri) % 360
                if (d > 180) d = 360 - d
                if (d < 60) return
                val b = ((o + 45) / 90 * 90) % 360
                if (b != lastOri) {
                    lastOri = b
                    camMethod?.invokeMethod("orientation", b)
                }
            }
        }
        if (l.canDetectOrientation()) l.enable()
        oriListener = l
    }

    private fun fixRotation(path: String, deg: Int): String {
        val add = ((deg % 360) + 360) % 360
        if (path.isEmpty() || add == 0) return "skip"
        return try {
            val exif = ExifInterface(path)
            val tag = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            val cur = when (tag) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
            val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, o)
            var w = o.outWidth
            var h = o.outHeight
            if (cur == 90 || cur == 270) { val t = w; w = h; h = t }
            // 가로로 들고 찍었는데 이미 가로로 저장돼 있으면 그대로 (두 번 돌리지 않게)
            if ((add == 90 || add == 270) && w >= h) return "already"
            val nd = (cur + add) % 360
            val nt = when (nd) {
                90 -> ExifInterface.ORIENTATION_ROTATE_90
                180 -> ExifInterface.ORIENTATION_ROTATE_180
                270 -> ExifInterface.ORIENTATION_ROTATE_270
                else -> ExifInterface.ORIENTATION_NORMAL
            }
            exif.setAttribute(ExifInterface.TAG_ORIENTATION, nt.toString())
            exif.saveAttributes()
            "ok"
        } catch (e: Exception) {
            "error: ${e.message}"
        }
    }

    // 찰칵 소리: 휴대폰 기본 셔터 소리 파일을 작게(볼륨 25%) 재생 — 진동이 있어서 소리는 작게
    private val shutterVolume = 0.25f
    private var quietId = 0
    private var quietReady = false
    private val quietPool: SoundPool by lazy {
        SoundPool.Builder()
            .setMaxStreams(1)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .build().apply {
                setOnLoadCompleteListener { _, _, status -> quietReady = status == 0 }
                val f = listOf(
                    "/system/media/audio/ui/camera_click.ogg",
                    "/system/media/audio/ui/Shutter.ogg",
                    "/product/media/audio/ui/camera_click.ogg"
                ).map { File(it) }.firstOrNull { it.exists() }
                if (f != null) quietId = load(f.absolutePath, 1)
            }
    }

    /// 찰칵 소리 + 진동. 반환: "ok" 또는 실패 이유(진단용)
    private fun playShutterFeedback(): String {
        val problems = ArrayList<String>()
        try {
            val pool = quietPool
            if (quietId != 0 && quietReady) {
                pool.play(quietId, shutterVolume, shutterVolume, 1, 0, 1f)
            } else {
                // 셔터 소리 파일이 없는 휴대폰: 작은 '삑' 소리로 대신
                val tone = ToneGenerator(AudioManager.STREAM_SYSTEM, 30)
                tone.startTone(ToneGenerator.TONE_PROP_BEEP, 60)
                android.os.Handler(mainLooper).postDelayed({ tone.release() }, 200)
            }
        } catch (e: Throwable) {
            problems.add("소리: ${e.javaClass.simpleName} ${e.message}")
        }
        try {
            val vibrator = getVibrator()
            if (!vibrator.hasVibrator()) {
                problems.add("진동: 진동 모터 없음")
            } else {
                vibrateStrong(vibrator)
            }
        } catch (e: Throwable) {
            problems.add("진동: ${e.javaClass.simpleName} ${e.message}")
        }
        return if (problems.isEmpty()) "ok" else problems.joinToString(" / ")
    }

    /// 휴대폰의 '터치 진동' 설정이 꺼져 있어도 느껴지도록 알람 용도로 짧고 강하게 진동
    @Suppress("DEPRECATION")
    private fun vibrateStrong(vibrator: Vibrator) {
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> {
                val effect = VibrationEffect.createOneShot(120, 255)
                vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
            }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> {
                val amp = if (vibrator.hasAmplitudeControl()) 255 else VibrationEffect.DEFAULT_AMPLITUDE
                val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
                vibrator.vibrate(VibrationEffect.createOneShot(120, amp), attrs)
            }
            else -> vibrator.vibrate(120)
        }
    }

    @Suppress("DEPRECATION")
    private fun getVibrator(): Vibrator {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            getSystemService(VIBRATOR_SERVICE) as Vibrator
        }
    }

    /// 사진 위쪽에 항목 이름 띠를 새긴 사본 만들기 (원본은 그대로)
    private fun makeLabeledCopy(src: File, label: String, dst: File) {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(src.absolutePath, bounds)
        var sample = 1
        val maxDim = 2560
        while (bounds.outWidth / sample > maxDim || bounds.outHeight / sample > maxDim) sample *= 2
        val decoded = BitmapFactory.decodeFile(
            src.absolutePath,
            BitmapFactory.Options().apply { inSampleSize = sample }
        ) ?: throw Exception("사진을 읽을 수 없습니다: ${src.name}")

        // 카메라 사진의 회전 정보(EXIF) 반영
        val orientation = try {
            ExifInterface(src.absolutePath).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL
            )
        } catch (e: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val degrees = when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
        val rotated = if (degrees != 0f) {
            val m = Matrix().apply { postRotate(degrees) }
            Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, m, true)
        } else decoded
        val bmp = if (rotated.isMutable) rotated else rotated.copy(Bitmap.Config.ARGB_8888, true)

        val canvas = Canvas(bmp)
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = bmp.width * 0.045f
            typeface = Typeface.DEFAULT_BOLD
        }
        val pad = textPaint.textSize * 0.5f
        val textH = textPaint.descent() - textPaint.ascent()
        val barH = textH + pad * 2
        val bgPaint = Paint().apply { color = Color.argb(170, 0, 0, 0) }
        canvas.drawRect(0f, 0f, bmp.width.toFloat(), barH, bgPaint)

        // 글자가 너무 길면 뒤를 줄임
        var t = label
        val maxW = bmp.width - pad * 2
        if (textPaint.measureText(t) > maxW) {
            while (t.length > 1 && textPaint.measureText("$t…") > maxW) t = t.dropLast(1)
            t = "$t…"
        }
        canvas.drawText(t, pad, pad - textPaint.ascent(), textPaint)

        FileOutputStream(dst).use { bmp.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        if (bmp !== decoded) decoded.recycle()
        if (rotated !== decoded && rotated !== bmp) rotated.recycle()
        bmp.recycle()
    }

    /// 파일 선택 창을 스크린샷 폴더에서 시작 (삼성: DCIM/Screenshots, 그 외: Pictures/Screenshots)
    private fun screenshotIntent(): Intent {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            val root = Environment.getExternalStorageDirectory()
            val rel = if (File(root, "DCIM/Screenshots").exists() || !File(root, "Pictures/Screenshots").exists())
                "DCIM/Screenshots" else "Pictures/Screenshots"
            val uri = DocumentsContract.buildDocumentUri(
                "com.android.externalstorage.documents", "primary:$rel"
            )
            intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, uri)
        }
        return intent
    }

    /// 사진을 DCIM/<album>/ 으로 옮기고 이름 바꾸기 (같은 이름이 있으면 폴더만). 결과 {status: ok, moved}
    // 사진 수정 허락 받기 (미디어 관리 앱 허용 + 위치 정보 접근 있으면 창 없이 바로 RESULT_OK)
    private fun startWriteRequest() {
        val r = moveResult ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val req = MediaStore.createWriteRequest(contentResolver, moveUris)
                @Suppress("DEPRECATION")
                startIntentSenderForResult(req.intentSender, moveCode, null, 0, 0, 0)
            } else {
                moveResult = null
                r.success(mapOf("status" to "unsupported", "moved" to 0))
            }
        } catch (e: Exception) {
            moveResult = null
            r.success(mapOf("status" to "error: ${e.message}", "moved" to 0))
        }
    }

    private fun doMove(uris: List<Uri>, album: String, names: List<String>, r: MethodChannel.Result) {
        Thread {
            var moved = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                // album: 'F2개통/<국소명>' 처럼 DCIM 안 폴더, 또는 되돌릴 때는 원래 자리 전체 ('DCIM/Camera/', 'Pictures/…/')
                val full = album.startsWith(Environment.DIRECTORY_DCIM + "/") || album.startsWith(Environment.DIRECTORY_PICTURES + "/")
                val path = if (full) album.trimEnd('/') + "/" else Environment.DIRECTORY_DCIM + "/" + album + "/"
                uris.forEachIndexed { i, u ->
                    val name = names.getOrNull(i) ?: ""
                    try {
                        val v = ContentValues().apply {
                            put(MediaStore.Images.Media.RELATIVE_PATH, path)
                            if (name.isNotEmpty()) put(MediaStore.Images.Media.DISPLAY_NAME, name)
                        }
                        if (contentResolver.update(u, v, null, null) > 0) moved++
                    } catch (e: Exception) {
                        try {
                            val v = ContentValues().apply { put(MediaStore.Images.Media.RELATIVE_PATH, path) }
                            if (contentResolver.update(u, v, null, null) > 0) moved++
                        } catch (e2: Exception) {
                        }
                    }
                }
            }
            runOnUiThread { r.success(mapOf("status" to "ok", "moved" to moved)) }
        }.start()
    }

    private val permImages = "android.permission.READ_MEDIA_IMAGES"
    private val permSelected = "android.permission.READ_MEDIA_VISUAL_USER_SELECTED"
    private val permReadOld = "android.permission.READ_EXTERNAL_STORAGE"
    private val permLocation = "android.permission.ACCESS_MEDIA_LOCATION"
    private val locCode = 7304

    private fun mediaPerms(): Array<String> = when {
        Build.VERSION.SDK_INT >= 34 -> arrayOf(permImages, permSelected)
        Build.VERSION.SDK_INT >= 33 -> arrayOf(permImages)
        else -> arrayOf(permReadOld)
    }

    private fun granted(p: String) = ContextCompat.checkSelfPermission(this, p) == PackageManager.PERMISSION_GRANTED

    private fun mediaPermState(): String = when {
        Build.VERSION.SDK_INT >= 33 && granted(permImages) -> "all"
        Build.VERSION.SDK_INT >= 34 && granted(permSelected) -> "limited"
        Build.VERSION.SDK_INT < 33 && granted(permReadOld) -> "all"
        else -> "denied"
    }

    private fun mediaPermInfo(): Map<String, Any> = mapOf(
        "state" to mediaPermState(),
        "sdk" to Build.VERSION.SDK_INT,
        "images" to (Build.VERSION.SDK_INT >= 33 && granted(permImages)),
        "selected" to (Build.VERSION.SDK_INT >= 34 && granted(permSelected))
    )

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permCode) {
            permResult?.success(mediaPermInfo())
            permResult = null
        }
        // 위치 정보 접근을 받은 뒤(허용·거부 상관없이) 사진 수정 허락 받기 진행
        if (requestCode == locCode) startWriteRequest()
    }

    @Deprecated("FlutterFragmentActivity 결과 전달용")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == moveCode) {
            val r = moveResult ?: return
            moveResult = null
            if (resultCode != Activity.RESULT_OK || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                r.success(mapOf("status" to "denied", "moved" to 0))
                return
            }
            doMove(moveUris, moveAlbum, moveNames, r)
            return
        }
        if (requestCode != pickShotsCode) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pickShotsResult ?: return
        pickShotsResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<String>())
            return
        }
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
        } else {
            data.data?.let { uris.add(it) }
        }
        // 고른 사진을 앱 임시 폴더로 복사해서 경로를 돌려줌 (앱이 계속 쓸 수 있게)
        Thread {
            val out = ArrayList<String>()
            val dir = File(cacheDir, "pick_shots").apply { mkdirs() }
            uris.forEachIndexed { i, u ->
                try {
                    val dst = File(dir, "shot_" + System.currentTimeMillis() + "_" + i + ".jpg")
                    contentResolver.openInputStream(u)?.use { input ->
                        FileOutputStream(dst).use { input.copyTo(it) }
                    }
                    if (dst.exists() && dst.length() > 0) out.add(dst.absolutePath)
                } catch (e: Exception) {
                    // 못 읽은 사진은 건너뜀
                }
            }
            runOnUiThread { result.success(out) }
        }.start()
    }

    private fun isBandInstalled(): Boolean {
        return try {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(bandPackage, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    /// 반환: "ok" = 밴드 열림 / "no_band" = 밴드 미설치 / "no_activity" = 밴드가 공유를 받지 않음
    private fun shareToBand(items: List<Map<String, String>>, text: String): String {
        if (!isBandInstalled()) return "no_band"

        // 밴드에 넘길 사진을 공유용 임시 폴더(cache/band_share)에 만들기
        // (사진 위쪽에 항목 이름을 새긴 사본, 원본은 그대로)
        val dir = File(cacheDir, "band_share")
        dir.deleteRecursively()
        dir.mkdirs()
        val uris = ArrayList<Uri>()
        items.forEachIndexed { i, item ->
            val src = File(item["path"] ?: return@forEachIndexed)
            if (!src.exists()) return@forEachIndexed
            val label = item["label"] ?: ""
            val dst = File(dir, String.format("%03d_%s", i + 1, src.name))
            try {
                if (label.isNotEmpty()) makeLabeledCopy(src, label, dst) else src.copyTo(dst, overwrite = true)
            } catch (e: Exception) {
                src.copyTo(dst, overwrite = true) // 글자 새기기 실패 시 원본 그대로
            }
            uris.add(FileProvider.getUriForFile(this, "$packageName.f2fileprovider", dst))
        }

        val intent = when {
            uris.isEmpty() -> Intent(Intent.ACTION_SEND).apply { type = "text/plain" }
            uris.size == 1 -> Intent(Intent.ACTION_SEND).apply {
                type = "image/*"
                putExtra(Intent.EXTRA_STREAM, uris[0])
            }
            else -> Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                type = "image/*"
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            }
        }
        intent.putExtra(Intent.EXTRA_TEXT, text)
        intent.setPackage(bandPackage)
        if (uris.isNotEmpty()) {
            val clip = ClipData.newRawUri("", uris[0])
            for (i in 1 until uris.size) clip.addItem(ClipData.Item(uris[i]))
            intent.clipData = clip
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        if (intent.resolveActivity(packageManager) == null) return "no_activity"
        runOnUiThread { startActivity(intent) }
        return "ok"
    }

    private fun saveImage(path: String, album: String, name: String) {
        val src = File(path)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // 안드로이드 10 이상: 권한 없이 MediaStore 로 저장
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_DCIM + "/" + album)
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw Exception("갤러리 저장 위치를 만들 수 없습니다")
            resolver.openOutputStream(uri)?.use { out ->
                src.inputStream().use { input -> input.copyTo(out) }
            } ?: throw Exception("파일 쓰기 실패")
            val done = ContentValues().apply {
                put(MediaStore.Images.Media.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
        } else {
            // 안드로이드 9 이하: 저장소 쓰기 권한 필요
            @Suppress("DEPRECATION")
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM),
                album
            )
            if (!dir.exists()) dir.mkdirs()
            var dest = File(dir, name)
            if (dest.exists()) {
                dest = File(dir, name.removeSuffix(".jpg") + "_" + System.currentTimeMillis() + ".jpg")
            }
            src.copyTo(dest)
            MediaScannerConnection.scanFile(this, arrayOf(dest.absolutePath), arrayOf("image/jpeg"), null)
        }
    }
}
