package kr.godori.pad

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * 152차: 매장 태블릿 앱(껍데기) 스스로 업데이트 — lib/main_shell.dart가 MethodChannel kr.godori.pad/device로 부름
 *
 * 흐름: 껍데기가 https://godori-table.web.app/app/version.json 을 보고 새 버전이면 설치 창 →
 *  [지금 설치] → 여기서 APK를 받아(캐시 폴더) SHA-256 확인 → 안드로이드 설치 화면을 띄움 → 직원이 '설치' 한 번.
 * 안드로이드는 스토어 밖 앱의 설치 버튼을 사람이 꼭 누르게 함(MDM·플레이 스토어가 아니면 소리 없이 설치 불가).
 * 같은 서명 키로 만든 APK만 위에 설치됨(android/key.properties — '앱 서명 키 만들기.ps1').
 */
object AppUpdater {
    private const val DIR = "updates" // res/xml/update_paths.xml 과 같은 이름
    private const val FILE = "godori-update.apk"

    /** 이 앱의 버전 (versionCode = pubspec 의 +N) */
    fun appInfo(context: Context): Map<String, Any> {
        val pi = context.packageManager.getPackageInfo(context.packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else @Suppress("DEPRECATION") pi.versionCode.toLong()
        return mapOf("versionCode" to code, "versionName" to (pi.versionName ?: ""))
    }

    /** 안드로이드 8 이상: 고도리가 앱을 설치해도 되는지(태블릿마다 처음 한 번 허용) */
    fun canInstall(context: Context): Boolean =
        Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    /** 허용 화면 열기 — 직원이 '이 출처 허용'을 켜고 돌아와서 다시 [지금 설치] */
    fun openInstallPermission(activity: Activity) {
        if (Build.VERSION.SDK_INT < 26) return
        activity.startActivity(
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
        )
    }

    /** 파일의 SHA-256 (소문자 16진수) */
    private fun sha256Of(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /**
     * APK 받기 + SHA-256 확인 (백그라운드 스레드에서 부를 것)
     * 240차: 미리 받아 둔 파일(prefetchUpdate)이 같은 SHA-256이면 다시 안 받음. 미리 받기와 설치가 겹치지 않게 synchronized
     */
    @Synchronized
    fun download(context: Context, url: String, sha256: String): File {
        require(url.startsWith("https://")) { "https 주소만 받아요" }
        val dir = File(context.cacheDir, DIR).apply { mkdirs() }
        val out = File(dir, FILE)
        if (out.exists()) {
            val same = try { sha256Of(out).equals(sha256.trim(), ignoreCase = true) } catch (e: Exception) { false }
            if (same) return out
            out.delete()
        }
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 60_000
            setRequestProperty("Cache-Control", "no-cache")
        }
        try {
            if (conn.responseCode != 200) throw IllegalStateException("다운로드 실패 (${conn.responseCode})")
            val md = MessageDigest.getInstance("SHA-256")
            conn.inputStream.use { input ->
                out.outputStream().use { output ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        md.update(buf, 0, n)
                        output.write(buf, 0, n)
                    }
                }
            }
            val got = md.digest().joinToString("") { "%02x".format(it) }
            if (!got.equals(sha256.trim(), ignoreCase = true)) {
                out.delete()
                throw IllegalStateException("받은 파일이 올바르지 않아요 (SHA-256 다름)")
            }
            return out
        } finally {
            conn.disconnect()
        }
    }

    /** 안드로이드 설치 화면 띄우기 */
    fun install(activity: Activity, apk: File) {
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        activity.startActivity(intent)
    }
}
