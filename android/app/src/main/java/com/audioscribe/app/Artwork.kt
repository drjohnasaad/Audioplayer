package com.audioscribe.app

import android.content.Context
import android.graphics.*
import android.media.MediaMetadataRetriever
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap

/**
 * Cover art: embedded picture -> iTunes Search -> Deezer (strict artist+title match) -> generated cover.
 * Found covers are cached as files; generated covers are cached separately and re-tried online next launch.
 */
object Artwork {
    private val mem = ConcurrentHashMap<String, File>()
    private val gate = Semaphore(3)

    fun cachedFile(t: Track): File? = mem[t.key] ?: File(Dirs.art, "${t.key}.jpg").takeIf { it.exists() }

    suspend fun get(ctx: Context, t: Track): File = withContext(Dispatchers.IO) {
        mem[t.key]?.let { return@withContext it }
        val f = File(Dirs.art, "${t.key}.jpg")
        if (f.exists() && f.length() > 0) { mem[t.key] = f; return@withContext f }
        gate.withPermit {
            val bytes = embedded(ctx, t) ?: t.artUrl?.let { Http.bytes(it) } ?: itunes(t) ?: deezer(t)
            if (bytes != null && bytes.size > 500) {
                f.writeBytes(bytes); mem[t.key] = f; return@withPermit f
            }
            val g = File(Dirs.art, "gen_${t.key}.png")
            if (!g.exists()) generate(t, g)
            mem[t.key] = g
            g
        }
    }

    private fun embedded(ctx: Context, t: Track): ByteArray? {
        if (!t.isLocal) return null
        return try {
            val r = MediaMetadataRetriever()
            if (t.uri.startsWith("content:")) r.setDataSource(ctx, Uri.parse(t.uri)) else r.setDataSource(t.path)
            val p = r.embeddedPicture; r.release(); p
        } catch (_: Exception) { null }
    }

    private fun itunes(t: Track): ByteArray? {
        if (t.title.isBlank()) return null
        val term = if (t.hasArtist) "${t.artist} ${t.title}" else t.title
        val json = Http.get("https://itunes.apple.com/search?term=${Util.enc(term)}&entity=song&limit=10") ?: return null
        return try {
            val arr = JSONObject(json).getJSONArray("results")
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val ts = Util.similarity(t.title, o.optString("trackName"))
                val asc = if (t.hasArtist) Util.similarity(t.artist, o.optString("artistName")) else 1.0
                if (ts >= 0.8 && asc >= 0.7) {
                    val url = o.optString("artworkUrl100").replace("100x100bb", "600x600bb")
                    if (url.isNotBlank()) return Http.bytes(url)
                }
            }
            null
        } catch (_: Exception) { null }
    }

    private fun deezer(t: Track): ByteArray? {
        if (!t.hasArtist || t.title.isBlank()) return null
        val q = "artist:\"${t.artist}\" track:\"${t.title}\""
        val json = Http.get("https://api.deezer.com/search?q=${Util.enc(q)}&limit=10") ?: return null
        return try {
            val arr = JSONObject(json).getJSONArray("data")
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val ts = Util.similarity(t.title, o.optString("title"))
                val asc = Util.similarity(t.artist, o.optJSONObject("artist")?.optString("name") ?: "")
                if (ts >= 0.8 && asc >= 0.8) {
                    val url = o.optJSONObject("album")?.optString("cover_xl")
                    if (!url.isNullOrBlank()) return Http.bytes(url)
                }
            }
            null
        } catch (_: Exception) { null }
    }

    /** Gray gradient + music note + title. Dark, no green, in keeping with the app. */
    fun generate(t: Track, out: File) {
        val size = 600
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val h = (t.title + t.artist).hashCode()
        val hue = ((h ushr 1) % 360).toFloat()
        val top = Color.HSVToColor(floatArrayOf(hue, 0.35f, 0.42f))
        val bottom = Color.HSVToColor(floatArrayOf((hue + 40) % 360, 0.25f, 0.10f))
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.shader = LinearGradient(0f, 0f, size.toFloat(), size.toFloat(), top, bottom, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, size.toFloat(), size.toFloat(), p)
        p.shader = null
        p.color = Color.argb(215, 255, 255, 255)
        p.textAlign = Paint.Align.CENTER
        p.textSize = 230f
        c.drawText("♪", size / 2f, size * 0.55f, p)
        p.textSize = 40f; p.typeface = Typeface.DEFAULT_BOLD
        val title = if (t.title.length > 24) t.title.take(23) + "…" else t.title
        c.drawText(title, size / 2f, size * 0.80f, p)
        p.textSize = 30f; p.typeface = Typeface.DEFAULT; p.color = Color.argb(160, 255, 255, 255)
        val artist = if (t.artist.length > 30) t.artist.take(29) + "…" else t.artist
        c.drawText(artist, size / 2f, size * 0.87f, p)
        FileOutputStream(out).use { bmp.compress(Bitmap.CompressFormat.PNG, 90, it) }
        bmp.recycle()
    }

    // ---- singer photo for the lyrics background (Deezer, only if the names match) ----
    private val singer = ConcurrentHashMap<String, String>()
    suspend fun singerPhoto(artist: String): String? = withContext(Dispatchers.IO) {
        if (artist.isBlank()) return@withContext null
        singer[artist]?.let { return@withContext it.ifBlank { null } }
        val main = artist.split(Regex(",| feat\\.? | ft\\.? | & | x ", RegexOption.IGNORE_CASE)).first().trim()
        val json = Http.get("https://api.deezer.com/search/artist?q=${Util.enc(main)}&limit=5")
        var url = ""
        try {
            val arr = JSONObject(json ?: "{}").optJSONArray("data")
            if (arr != null) for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                if (Util.similarity(main, o.optString("name")) >= 0.9) { url = o.optString("picture_xl"); break }
            }
        } catch (_: Exception) { }
        if (json != null) singer[artist] = url
        url.ifBlank { null }
    }
}
