package com.audioscribe.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * In-app update check against the public GitHub release (no sign-in). The release notes carry a machine-readable line
 * per platform ("android: 1.3"); the APK is signed with the same key, so it installs over this one.
 */
object Updater {
    data class Release(val version: String, val tag: String, val notes: String, val apkUrl: String?, val page: String)
    sealed class State {
        object Idle : State()
        data class Available(val r: Release) : State()
        data class Downloading(val r: Release, val progress: Float) : State()
        data class Failed(val r: Release, val message: String) : State()
    }

    const val API = "https://api.github.com/repos/drjohnasaad/Melodia/releases/latest"
    val state = MutableStateFlow<State>(State.Idle)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** "1.3" < "1.3.1" < "1.10". */
    fun newer(a: String, b: String): Boolean {
        val x = a.split(".").map { it.filter(Char::isDigit).toIntOrNull() ?: 0 }
        val y = b.split(".").map { it.filter(Char::isDigit).toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(x.size, y.size)) { val d = x.getOrElse(i) { 0 } - y.getOrElse(i) { 0 }; if (d != 0) return d > 0 }
        return false
    }

    fun parse(json: String): Release? = try {
        val o = JSONObject(json)
        val body = o.optString("body")
        val v = Regex("(?im)^\\s*`?android:\\s*([0-9][0-9.]*)").find(body)?.groupValues?.get(1)
        val assets = o.optJSONArray("assets")
        val apk = assets?.let { a -> (0 until a.length()).map { a.getJSONObject(it) }.firstOrNull { it.optString("name").endsWith(".apk") }?.optString("browser_download_url") }
        val notes = body.lines().filterNot { Regex("(?i)^\\s*`?(android|ios):").containsMatchIn(it) }.joinToString("\n").trim()
        v?.let { Release(it, o.optString("tag_name"), notes, apk, o.optString("html_url")) }
    } catch (_: Exception) { null }

    /** [manual] = from Settings: ignores the once-a-day limit and the skipped version, and reports "up to date". */
    fun check(ctx: Context, manual: Boolean = false, onResult: (String) -> Unit = {}) {
        val now = System.currentTimeMillis()
        if (Offline.on) { if (manual) onResult("Offline mode is on. Turn it off to check for updates."); return }
        if (!manual && now - (Prefs.getString("upd_last")?.toLongOrNull() ?: 0) < 24 * 3600_000L) return
        scope.launch {
            val body = Http.get(API, 12000)
            if (body == null) { if (manual) withContext(Dispatchers.Main) { onResult("Couldn't reach GitHub. Check the connection.") }; return@launch }
            Prefs.putString("upd_last", now.toString())
            val r = parse(body)
            val mine = BuildConfig.VERSION_NAME
            when {
                r == null -> if (manual) withContext(Dispatchers.Main) { onResult("Melodia $mine is up to date.") }
                newer(r.version, mine) && (manual || Prefs.getString("upd_skip") != r.version) -> state.value = State.Available(r)
                else -> if (manual) withContext(Dispatchers.Main) { onResult("Melodia $mine is up to date.") }
            }
        }
    }

    fun later() { state.value = State.Idle }
    fun skip(r: Release) { Prefs.putString("upd_skip", r.version); state.value = State.Idle }

    fun canInstall(ctx: Context) = Build.VERSION.SDK_INT < 26 || ctx.packageManager.canRequestPackageInstalls()
    fun openInstallPermission(ctx: Context) {
        ctx.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Downloads the APK with progress, then hands it to Android's installer. */
    fun download(ctx: Context, r: Release) {
        val url = r.apkUrl ?: run { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(r.page)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); return }
        if (Offline.on) return
        state.value = State.Downloading(r, 0f)
        scope.launch {
            try {
                val dir = File(ctx.cacheDir, "updates").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
                val out = File(dir, "Melodia-${r.version}.apk")
                var c = URL(url).openConnection() as HttpURLConnection
                var hops = 0
                while (true) {
                    c.instanceFollowRedirects = false; c.setRequestProperty("User-Agent", Http.UA); c.connectTimeout = 20000; c.readTimeout = 30000
                    if (c.responseCode in 300..399 && hops++ < 8) { c = URL(URL(c.url, c.getHeaderField("Location")).toString()).openConnection() as HttpURLConnection; continue }
                    break
                }
                if (c.responseCode !in 200..299) throw Exception("GitHub answered ${c.responseCode}")
                val total = c.contentLengthLong
                c.inputStream.use { i -> out.outputStream().use { o ->
                    val buf = ByteArray(64 * 1024); var read = 0L; var last = 0L
                    while (true) { val n = i.read(buf); if (n < 0) break; o.write(buf, 0, n); read += n
                        if (read - last > 200_000) { last = read; state.value = State.Downloading(r, if (total > 0) read.toFloat() / total else -1f) } }
                } }
                if (out.length() < 1_000_000) throw Exception("The download was incomplete")
                state.value = State.Idle
                withContext(Dispatchers.Main) {
                    val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.updates", out)
                    ctx.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            } catch (e: Exception) { state.value = State.Failed(r, e.message ?: "Download failed") }
        }
    }
}
