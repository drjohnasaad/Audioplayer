package com.audioscribe.app

import android.content.Context
import android.content.SharedPreferences
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest

/** One playable item: a device song, a downloaded file, or a streamed podcast episode. */
data class Track(
    val id: String,
    val uri: String,
    val title: String,
    val artist: String,
    val album: String,
    val durationMs: Long,
    val isLocal: Boolean = true,
    val artUrl: String? = null,
    val path: String = "",
    val dateAdded: Long = 0,
    /** Set for streams whose URL doesn't reveal the format (HLS radio). */
    val mime: String? = null,
) {
    /** Live internet radio: no duration, no resume point, no lyrics. */
    val isLive: Boolean get() = id.startsWith("radio:")
    val key: String get() = Util.md5("${artist.lowercase()}|${title.lowercase()}|${durationMs / 1000}")
    val hasArtist: Boolean get() = artist.isNotBlank()
}

object Util {
    fun md5(s: String): String =
        MessageDigest.getInstance("MD5").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

    fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")

    fun fmt(ms: Long): String {
        val t = (ms.coerceAtLeast(0) / 1000).toInt()
        val h = t / 3600; val m = (t % 3600) / 60; val s = t % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
    }

    private val arabicRx = Regex("[\\u0600-\\u06FF\\u0750-\\u077F\\uFB50-\\uFDFF\\uFE70-\\uFEFF]")
    fun looksArabic(s: String): Boolean {
        val letters = s.count { it.isLetter() }
        if (letters == 0) return false
        return arabicRx.findAll(s).count() * 2 >= letters
    }

    /** Lower-case, letters/digits only (any script), single spaces. */
    fun norm(s: String): String =
        s.lowercase().replace(Regex("\\(.*?\\)|\\[.*?]"), " ")
            .replace(Regex("[^\\p{L}\\p{N} ]"), " ").replace(Regex("\\s+"), " ").trim()

    /** 0..1 similarity: containment counts as a match, otherwise token overlap. */
    fun similarity(a: String, b: String): Double {
        val x = norm(a); val y = norm(b)
        if (x.isEmpty() || y.isEmpty()) return 0.0
        if (x == y) return 1.0
        if (x.contains(y) || y.contains(x)) {
            val r = minOf(x.length, y.length).toDouble() / maxOf(x.length, y.length)
            return 0.75 + 0.25 * r
        }
        val tx = x.split(" ").toSet(); val ty = y.split(" ").toSet()
        val inter = tx.intersect(ty).size.toDouble()
        return inter / maxOf(tx.size, ty.size)
    }
}

/**
 * Offline mode (battery saver), same as the iPhone: no network calls at all. Every request in the app goes through
 * [Http], the downloader, the updater or Coil, and each of them refuses while this is on. Remembered in Prefs.
 */
object Offline {
    val state = kotlinx.coroutines.flow.MutableStateFlow(false)
    @Volatile var on = false; private set
    fun init() { on = Prefs.getBool("offline_mode", false); state.value = on }
    fun set(v: Boolean) { on = v; state.value = v; Prefs.putBool("offline_mode", v) }
    class Blocked : java.io.IOException("Offline mode is on")
}

object Http {
    val UA = "Melodia/${BuildConfig.VERSION_NAME} (personal Android app; https://github.com/drjohnasaad/Melodia)"
    fun get(url: String, timeout: Int = 12000): String? = if (Offline.on) null else try {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = timeout; c.readTimeout = timeout
        c.instanceFollowRedirects = true
        c.setRequestProperty("User-Agent", UA)
        if (c.responseCode in 200..299) c.inputStream.use { it.readBytes().toString(Charsets.UTF_8) } else null
    } catch (e: Exception) { null }

    fun bytes(url: String, timeout: Int = 15000): ByteArray? = if (Offline.on) null else try {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = timeout; c.readTimeout = timeout
        c.setRequestProperty("User-Agent", UA)
        if (c.responseCode in 200..299) c.inputStream.use { it.readBytes() } else null
    } catch (e: Exception) { null }
}

/** Small persistent settings + favorites. */
object Prefs {
    private lateinit var p: SharedPreferences
    fun init(ctx: Context) { p = ctx.getSharedPreferences("audioscribe", Context.MODE_PRIVATE) }

    var myMemoryEmail: String
        get() = p.getString("mm_email", "") ?: ""
        set(v) = p.edit().putString("mm_email", v).apply()
    var showTranslation: Boolean
        get() = p.getBoolean("show_tr", false)
        set(v) = p.edit().putBoolean("show_tr", v).apply()
    /** Franco-Arabic line under Arabic lyrics (on by default, like the iPhone). */
    var showFranco: Boolean
        get() = p.getBoolean("show_franco", true)
        set(v) = p.edit().putBoolean("show_franco", v).apply()
    var showWave: Boolean
        get() = p.getBoolean("show_wave", true)
        set(v) = p.edit().putBoolean("show_wave", v).apply()

    fun favorites(): Set<String> = p.getStringSet("favs", emptySet()) ?: emptySet()
    fun setFavorite(id: String, on: Boolean) {
        val s = favorites().toMutableSet(); if (on) s.add(id) else s.remove(id)
        p.edit().putStringSet("favs", s).apply()
    }
    fun recent(): List<String> = (p.getString("recent", "") ?: "").split("\n").filter { it.isNotBlank() }
    fun pushRecent(id: String) {
        val l = (listOf(id) + recent().filter { it != id }).take(30)
        p.edit().putString("recent", l.joinToString("\n")).apply()
    }

    fun getInt(k: String, d: Int) = p.getInt(k, d)
    fun putInt(k: String, v: Int) = p.edit().putInt(k, v).apply()
    fun getBool(k: String, d: Boolean) = p.getBoolean(k, d)
    fun putBool(k: String, v: Boolean) = p.edit().putBoolean(k, v).apply()
    fun getString(k: String) = p.getString(k, null)
    fun putString(k: String, v: String?) = p.edit().putString(k, v).apply()
}

object Dirs {
    lateinit var app: Context
    val art: File get() = File(app.filesDir, "art").apply { mkdirs() }
    val lyrics: File get() = File(app.filesDir, "lyrics").apply { mkdirs() }
    /** Downloads folder, "Melodia" (1.2.1+). The old "AudioScribe" folder is renamed once so nothing is lost. */
    fun downloadsBase(ctx: Context): File = File(ctx.getExternalFilesDir(android.os.Environment.DIRECTORY_MUSIC) ?: File(ctx.filesDir, "music"), "Melodia")
    val downloads: File get() {
        val base = app.getExternalFilesDir(android.os.Environment.DIRECTORY_MUSIC) ?: File(app.filesDir, "music")
        val dir = File(base, "Melodia")
        val old = File(base, "AudioScribe")
        if (!dir.exists() && old.isDirectory) old.renameTo(dir)
        return dir.apply { mkdirs() }
    }
}

/** Coil loads covers through OkHttp; this refuses network fetches in Offline mode (disk-cached covers still show). */
fun installImageLoader(ctx: Context) {
    coil.Coil.setImageLoader(
        coil.ImageLoader.Builder(ctx).okHttpClient {
            okhttp3.OkHttpClient.Builder().addInterceptor { chain ->
                if (Offline.on) throw Offline.Blocked() else chain.proceed(chain.request())
            }.build()
        }.build()
    )
}
