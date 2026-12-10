package kr.godori.pad

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // 150차: 매장 태블릿(패드 앱)은 화면을 계속 켜 둠 — 꺼지는 건 태블릿 예약 전원 끄기로.
    //   같은 코드로 만드는 재고 앱(kr.godori.stock, 직원 휴대폰)은 그대로 (화면이 저절로 꺼짐)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 156차: 성능 시험 앱(kr.godori.pad.test)도 매장 태블릿처럼 화면을 켜 둠
        if (packageName == "kr.godori.pad" || packageName == "kr.godori.pad.test") {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    // 158차: 매장 태블릿(패드 앱)은 손님이 뒤로 가기를 눌러도 앱이 닫히지 않게 — Flutter 화면 안에서 더 돌아갈 곳이 없으면 무시.
    //   (예전 웹 껍데기 main_shell.dart의 PopScope와 같은 역할. 재고 앱은 그대로 닫힘)
    override fun popSystemNavigator(): Boolean {
        if (packageName == "kr.godori.pad" || packageName == "kr.godori.pad.test") return true
        return super.popSystemNavigator()
    }

    // 142차: 관리자 웹 '매장 설정 > 태블릿 자동 실행' 값을 태블릿에 저장 (lib/services/pad_device_service.dart)
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DeviceSettings.CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setAutoLaunch" -> {
                    DeviceSettings.setAutoLaunch(this, call.argument<Boolean>("on") == true)
                    result.success(null)
                }
                // 152차: 앱 업데이트 (AppUpdater.kt)
                "appInfo" -> result.success(AppUpdater.appInfo(this))
                // 238차: '이 출처 허용'을 켜고 돌아왔는지 — 켜졌으면 패드가 설치를 저절로 이어 감
                "canInstall" -> result.success(AppUpdater.canInstall(this))
                // 160차: 태블릿이 켜진 뒤 지난 시간(밀리초) — 아침에 켜질 때만 새 버전 설치 화면을 저절로 띄우려고
                "uptimeMs" -> result.success(android.os.SystemClock.elapsedRealtime())
                // 320차: 배터리 — 잔량(0~100)과 충전 중 여부. 관리자 웹 '태블릿 배터리'·부족 알림용 (권한 필요 없음)
                "battery" -> {
                    val i = registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                    val level = i?.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1) ?: -1
                    val scale = i?.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, -1) ?: -1
                    val status = i?.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1) ?: -1
                    if (level < 0 || scale <= 0) {
                        result.success(null)
                    } else {
                        val charging = status == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
                            status == android.os.BatteryManager.BATTERY_STATUS_FULL
                        result.success(mapOf("level" to (level * 100 / scale), "charging" to charging))
                    }
                }
                // 172차: 유튜브 앱에서 바로 검색 — 검색 주소(youtube.com/results?search_query=…)로 열면
                //   유튜브 앱이 검색어를 버리고 첫 화면만 켜서, 유튜브 앱의 검색(ACTION_SEARCH + query)으로 엶.
                //   유튜브 앱이 없으면 false → 패드가 검색 주소를 브라우저로 엶
                "youtubeSearch" -> {
                    val q = call.argument<String>("query") ?: ""
                    try {
                        startActivity(Intent(Intent.ACTION_SEARCH).apply {
                            setPackage("com.google.android.youtube")
                            putExtra("query", q)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(true)
                    } catch (e: ActivityNotFoundException) {
                        result.success(false)
                    } catch (e: SecurityException) {
                        result.success(false)
                    }
                }
                // 240차: 새 버전 APK를 미리 받아 둠 (빈 시간 자동 설치 창이 바로 뜨게)
                "prefetchUpdate" -> {
                    val url = call.argument<String>("url")
                    val sha = call.argument<String>("sha256")
                    if (url == null || sha == null) {
                        result.success(false)
                    } else {
                        Thread {
                            val ok = try {
                                AppUpdater.download(this, url, sha)
                                true
                            } catch (e: Exception) {
                                false
                            }
                            runOnUiThread { result.success(ok) }
                        }.start()
                    }
                }
                // 240차: 자동 설치 창을 아무도 안 누르면 고도리를 다시 앞으로 (singleTask라 위에 뜬 설치 화면은 닫힘)
                "bringToFront" -> {
                    try {
                        startActivity(Intent(this, MainActivity::class.java).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                        })
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "installUpdate" -> {
                    val url = call.argument<String>("url")
                    val sha = call.argument<String>("sha256")
                    val auto = call.argument<Boolean>("auto") == true // 240차: 빈 시간 자동 창
                    if (url == null || sha == null) {
                        result.error("ARGS", "url·sha256이 없어요", null)
                    } else if (!AppUpdater.canInstall(this)) {
                        // 240차: 자동 창은 손님 화면에 설정 화면을 열지 않음
                        if (!auto) AppUpdater.openInstallPermission(this)
                        result.success("needPermission")
                    } else {
                        Thread {
                            try {
                                val apk = AppUpdater.download(this, url, sha)
                                runOnUiThread {
                                    try {
                                        AppUpdater.install(this, apk)
                                        result.success("started")
                                    } catch (e: Exception) {
                                        result.error("INSTALL", e.message, null)
                                    }
                                }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("DOWNLOAD", e.message, null) }
                            }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}

/** 142차: 태블릿에 저장하는 고도리 설정 — BootReceiver.kt가 켜질 때 읽음 */
object DeviceSettings {
    const val CHANNEL = "kr.godori.pad/device"
    private const val PREFS = "godori_device"
    private const val KEY_AUTO_LAUNCH = "autoLaunch"

    fun autoLaunch(context: android.content.Context): Boolean =
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).getBoolean(KEY_AUTO_LAUNCH, false)

    fun setAutoLaunch(context: android.content.Context, on: Boolean) {
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE)
            .edit().putBoolean(KEY_AUTO_LAUNCH, on).apply()
        // 켜면 고도리를 '기본 홈 앱'으로 고를 수 있게(HomeAlias), 끄면 홈 앱 후보에서 빠짐
        // (이미 기본 홈 앱이었으면 태블릿이 원래 홈 앱으로 돌아감)
        context.packageManager.setComponentEnabledSetting(
            ComponentName(context, "kr.godori.pad.HomeAlias"),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP,
        )
    }
}
