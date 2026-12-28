package com.audioscribe.app

import android.content.Context
import android.util.Xml
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

data class Podcast(val id: Long, val name: String, val author: String, val feedUrl: String, val artUrl: String,
                   /** 1.5: iTunes genre details, used for categories and "Similar podcasts". */
                   val genre: String = "", val genreIds: List<String> = emptyList(), val genres: List<String> = emptyList()) {
    val genreText: String get() = (listOf(genre) + genres).filter { it.isNotBlank() && it != "Podcasts" }.distinct().joinToString(" ")
    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name).put("author", author).put("feed", feedUrl).put("art", artUrl)
        .put("genre", genre).put("gids", org.json.JSONArray(genreIds)).put("genres", org.json.JSONArray(genres))
    companion object {
        fun fromJson(o: JSONObject) = Podcast(o.optLong("id"), o.optString("name"), o.optString("author"), o.optString("feed"), o.optString("art"),
            o.optString("genre"), o.optJSONArray("gids").strings(), o.optJSONArray("genres").strings())
        private fun org.json.JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { optString(it) }
        /** One iTunes Search / Lookup result. */
        fun fromItunes(o: JSONObject): Podcast? {
            val feed = o.optString("feedUrl"); if (feed.isBlank()) return null
            return Podcast(o.optLong("collectionId"), o.optString("collectionName"), o.optString("artistName"), feed,
                o.optString("artworkUrl600").ifBlank { o.optString("artworkUrl100") }, o.optString("primaryGenreName"),
                o.optJSONArray("genreIds").strings(), o.optJSONArray("genres").strings())
        }
    }
}
data class Episode(val title: String, val audioUrl: String, val date: String, val durationMs: Long, val artUrl: String, val summary: String,
                   /** Published transcript (<podcast:transcript>) and full show notes, used by Ask this episode. */
                   val transcriptUrl: String = "", val transcriptType: String = "", val notes: String = "",
                   /** 1.5: publish time (ms, 0 = unknown). */
                   val pubMs: Long = 0) {
    val trackId: String get() = "ep:" + Util.md5(audioUrl)
    fun toJson(): JSONObject = JSONObject().put("title", title).put("url", audioUrl).put("date", date).put("dur", durationMs).put("art", artUrl)
        .put("tu", transcriptUrl).put("ty", transcriptType).put("pub", pubMs)
    companion object {
        fun fromJson(o: JSONObject) = Episode(o.optString("title"), o.optString("url"), o.optString("date"), o.optLong("dur"), o.optString("art"), "",
            o.optString("tu"), o.optString("ty"), "", o.optLong("pub"))
    }
}

object Podcasts {
    suspend fun search(term: String, country: String = "us", limit: Int = 30): List<Podcast> = withContext(Dispatchers.IO) {
        val body = Http.get("https://itunes.apple.com/search?media=podcast&limit=$limit&country=$country&term=${Util.enc(term)}") ?: return@withContext emptyList()
        try {
            val arr = JSONObject(body).getJSONArray("results")
            (0 until arr.length()).mapNotNull { i -> Podcast.fromItunes(arr.getJSONObject(i)) }.filter { allowed(it) }
        } catch (_: Exception) { emptyList() }
    }

    fun allowed(p: Podcast) = !ContentFilter.hides(p.name, p.author, p.genreText)

    suspend fun lookup(ids: List<String>, country: String): List<Podcast> = withContext(Dispatchers.IO) {
        if (ids.isEmpty()) return@withContext emptyList()
        val body = Http.get("https://itunes.apple.com/lookup?id=${ids.joinToString(",")}&country=$country&entity=podcast") ?: return@withContext emptyList()
        try {
            val arr = JSONObject(body).getJSONArray("results")
            val by = (0 until arr.length()).mapNotNull { Podcast.fromItunes(arr.getJSONObject(it)) }.associateBy { it.id.toString() }
            ids.mapNotNull { by[it] }.filter { allowed(it) }
        } catch (_: Exception) { emptyList() }
    }

    /** Apple's free top-podcast chart for a country (optionally one genre id). */
    suspend fun chart(country: String, genre: Int? = null, limit: Int = 40): List<Podcast> = withContext(Dispatchers.IO) {
        val g = genre?.let { "/genre=$it" } ?: ""
        val body = Http.get("https://itunes.apple.com/$country/rss/toppodcasts/limit=$limit$g/json") ?: return@withContext emptyList()
        val ids = try {
            val feed = JSONObject(body).getJSONObject("feed")
            val arr = feed.optJSONArray("entry") ?: feed.optJSONObject("entry")?.let { org.json.JSONArray().put(it) } ?: org.json.JSONArray()
            (0 until arr.length()).mapNotNull { arr.getJSONObject(it).optJSONObject("id")?.optJSONObject("attributes")?.optString("im:id")?.takeIf { s -> s.isNotBlank() } }
        } catch (_: Exception) { emptyList() }
        lookup(ids, country)
    }

    data class Feed(val episodes: List<Episode>, val description: String, val complete: Boolean)
    private val feedCache = java.util.concurrent.ConcurrentHashMap<String, Feed>()
    fun cachedFeed(p: Podcast): Feed? = feedCache[p.feedUrl]

    /** The whole feed; [all] follows paged feeds (atom:link rel="next"), newest first. */
    suspend fun feed(p: Podcast, all: Boolean = true, force: Boolean = false): Feed? = withContext(Dispatchers.IO) {
        if (!force) feedCache[p.feedUrl]?.let { if (it.complete || !all) return@withContext it }
        var url = p.feedUrl
        val out = ArrayList<Episode>(); val seen = HashSet<String>()
        var desc = ""; var complete = true; var pages = 0
        while (true) {
            pages++
            val xml = Http.get(url, 30000) ?: run { if (pages == 1) return@withContext feedCache[p.feedUrl]; null } ?: break
            val r = try { parseFeed(xml, p.artUrl) } catch (_: Exception) { ParsedFeed(emptyList(), "", null) }
            if (desc.isEmpty()) desc = r.description
            r.episodes.forEach { if (seen.add(it.audioUrl)) out += it }
            val next = r.next
            if (next == null || next == url) break
            if (!all) { complete = false; break }
            if (pages >= 60) break
            url = next
        }
        val sorted = if (out.any { it.pubMs > 0 }) out.withIndex().sortedWith(compareByDescending<IndexedValue<Episode>> { it.value.pubMs }.thenBy { it.index }).map { it.value } else out
        Feed(sorted, desc, complete).also { feedCache[p.feedUrl] = it }
    }

    suspend fun episodes(p: Podcast): List<Episode> = feed(p, all = false)?.episodes ?: emptyList()

    fun parseRss(xml: String, fallbackArt: String): List<Episode> = parseFeed(xml, fallbackArt).episodes

    data class ParsedFeed(val episodes: List<Episode>, val description: String, val next: String?)

    private val dateFormats = listOf("EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm Z", "yyyy-MM-dd'T'HH:mm:ssZ", "EEE, dd MMM yyyy")
    fun parseDate(s: String): Long {
        val t = s.trim()
        for (f in dateFormats) {
            try { return java.text.SimpleDateFormat(f, java.util.Locale.US).parse(t)?.time ?: continue } catch (_: Exception) { }
        }
        return 0
    }

    fun parseFeed(xml: String, fallbackArt: String): ParsedFeed {
        val parser = Xml.newPullParser()
        parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false)
        parser.setInput(xml.reader())
        val out = ArrayList<Episode>()
        var inItem = false
        var title = ""; var url = ""; var date = ""; var dur = 0L; var art = ""; var sum = ""; var notes = ""; var pub = 0L
        var channelDesc = ""; var next: String? = null
        val trs = ArrayList<Pair<String, String>>()
        var ev = parser.eventType
        while (ev != XmlPullParser.END_DOCUMENT) {
            val name = parser.name
            if (ev == XmlPullParser.START_TAG) {
                when {
                    name == "item" -> { inItem = true; title = ""; url = ""; date = ""; dur = 0; art = ""; sum = ""; notes = ""; pub = 0; trs.clear() }
                    !inItem && (name == "atom:link" || name == "link") && parser.getAttributeValue(null, "rel") == "next" ->
                        next = parser.getAttributeValue(null, "href")
                    !inItem && (name == "description" || name == "itunes:summary") && channelDesc.isEmpty() ->
                        channelDesc = try { AskText.plain(parser.nextText()).take(1500) } catch (_: Exception) { "" }
                    inItem && (name == "podcast:transcript" || name.endsWith(":transcript")) ->
                        parser.getAttributeValue(null, "url")?.let { trs += it to (parser.getAttributeValue(null, "type") ?: "").lowercase() }
                    inItem && name == "title" -> title = parser.nextText().trim()
                    inItem && name == "enclosure" -> url = parser.getAttributeValue(null, "url") ?: url
                    inItem && name == "pubDate" -> { val v = parser.nextText().trim(); date = v.take(16); pub = parseDate(v) }
                    inItem && name == "itunes:duration" -> dur = parseDur(parser.nextText())
                    inItem && name == "itunes:image" -> art = parser.getAttributeValue(null, "href") ?: ""
                    inItem && (name == "itunes:summary" || name == "description" || name == "content:encoded") -> {
                        val plain = AskText.plain(parser.nextText())
                        if (sum.isEmpty()) sum = plain.take(200)
                        if (plain.length > notes.length) notes = plain.take(6000)
                    }
                }
            } else if (ev == XmlPullParser.END_TAG && name == "item") {
                inItem = false
                fun rank(t: String) = when { "vtt" in t -> 0; "srt" in t || "subrip" in t -> 1; "json" in t -> 2; else -> 3 }
                val best = trs.minByOrNull { rank(it.second) }
                if (url.isNotBlank()) out += Episode(title, url, date, dur, art.ifBlank { fallbackArt }, sum,
                    best?.first ?: "", best?.second ?: "", notes, pub)
            }
            ev = parser.next()
        }
        return ParsedFeed(out, channelDesc, next)
    }

    private fun parseDur(s: String): Long {
        val p = s.trim().split(":").mapNotNull { it.toLongOrNull() }
        return when (p.size) { 3 -> (p[0] * 3600 + p[1] * 60 + p[2]) * 1000; 2 -> (p[0] * 60 + p[1]) * 1000; 1 -> p[0] * 1000; else -> 0 }
    }

    fun asTrack(p: Podcast, e: Episode): Track { EpisodeMeta.save(e); PodcastStore.remember(p, e); return track(p, e) }
    fun track(p: Podcast, e: Episode) = Track(
        id = e.trackId, uri = e.audioUrl, title = e.title, artist = p.name, album = p.name,
        durationMs = e.durationMs, isLocal = false, artUrl = e.artUrl,
    )
}

/** Downloads direct audio links (plus Dropbox and Google Drive share links) into the app's music folder. */
object Downloader {
    /** [progress] is 0..1 when the size is known (Content-Length), else -1 with [bytes] counting up. */
    data class Job(val name: String, val progress: Float, val done: Boolean = false, val error: String? = null,
                   val bytes: Long = 0, val total: Long = 0, val cancelled: Boolean = false)
    val jobs = MutableStateFlow<Map<String, Job>>(emptyMap())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val running = java.util.concurrent.ConcurrentHashMap<String, kotlinx.coroutines.Job>()
    private val retryArgs = java.util.concurrent.ConcurrentHashMap<String, () -> Unit>()

    fun keyFor(url: String) = Util.md5(normalize(url))
    fun isActive(j: Job?) = j != null && !j.done && j.error == null && !j.cancelled

    /** Stops a running download; its partial file is removed. */
    fun cancel(key: String) {
        running.remove(key)?.cancel()
        jobs.value[key]?.let { jobs.value = jobs.value + (key to it.copy(cancelled = true)) }
    }

    fun retry(key: String) { retryArgs[key]?.invoke() }

    /** Returns a refusal message for links we don't support, or null when OK. */
    fun refusal(url: String): String? {
        val u = url.lowercase()
        return when {
            !u.startsWith("http://") && !u.startsWith("https://") -> "Paste a full link starting with https://"
            listOf("youtube.com", "youtu.be", "music.youtube").any { u.contains(it) } -> "YouTube links can't be downloaded. Only direct audio links, Dropbox and Google Drive are supported."
            listOf("spotify.com", "spotify.link").any { u.contains(it) } -> "Spotify links can't be downloaded. Only direct audio links, Dropbox and Google Drive are supported."
            else -> null
        }
    }

    fun normalize(url: String): String {
        val u = url.trim()
        if (u.contains("dropbox.com")) {
            return if (Regex("[?&]dl=0").containsMatchIn(u)) u.replace(Regex("([?&])dl=0"), "$1dl=1")
            else if (u.contains("dl=1")) u else u + (if (u.contains("?")) "&" else "?") + "dl=1"
        }
        if (u.contains("drive.google.com")) {
            val id = Regex("/d/([A-Za-z0-9_-]{10,})").find(u)?.groupValues?.get(1)
                ?: Regex("[?&]id=([A-Za-z0-9_-]{10,})").find(u)?.groupValues?.get(1)
            if (id != null) return "https://drive.google.com/uc?export=download&id=$id&confirm=t"
        }
        return u
    }

    /** [catalog] = a Free Music item: its cover is saved next to the file (placeholder when the catalog has none). */
    fun start(ctx: Context, rawUrl: String, title: String? = null, artist: String? = null, album: String? = null, artUrl: String? = null,
              catalog: Track? = null): String? {
        refusal(rawUrl)?.let { return it }
        val url = normalize(rawUrl)
        val key = Util.md5(url)
        if (isActive(jobs.value[key])) return "Already downloading"
        retryArgs[key] = { start(ctx, rawUrl, title, artist, album, artUrl, catalog) }
        val label = title ?: "Download"
        jobs.value = jobs.value + (key to Job(label, -1f))
        running[key] = scope.launch {
            try {
                val f = fetch(url, title, artist) { read, total ->
                    if (running.containsKey(key))
                        jobs.value = jobs.value + (key to Job(label, if (total > 0) read.toFloat() / total else -1f, bytes = read, total = total))
                }
                val name = title ?: f.nameWithoutExtension
                val art = if (catalog != null) Artwork.saveCover(ctx, catalog, f) ?: artUrl else artUrl
                Library.recordDownload(f, name, artist ?: "", album ?: "Downloads", art)
                jobs.value = jobs.value + (key to Job(name, 1f, done = true))
                Library.scan(ctx, MainActivity.hasAudioPermission(ctx))
            } catch (e: kotlinx.coroutines.CancellationException) {
                jobs.value = jobs.value + (key to Job(label, 0f, cancelled = true))
            } catch (e: Exception) {
                jobs.value = jobs.value + (key to Job(label, 0f, error = e.message ?: "Download failed"))
            } finally { running.remove(key) }
        }
        return null
    }

    private suspend fun fetch(url: String, title: String?, artist: String?, onProgress: (Long, Long) -> Unit): File {
        if (Offline.on) throw Exception("Offline mode is on. Turn it off to download.")
        var c = URL(url).openConnection() as HttpURLConnection
        c.instanceFollowRedirects = true
        c.setRequestProperty("User-Agent", Http.UA)
        c.connectTimeout = 20000; c.readTimeout = 30000
        var redirects = 0
        while (c.responseCode in 300..399 && redirects < 8) {   // follow cross-protocol redirects too
            val loc = c.getHeaderField("Location") ?: break
            c = URL(URL(c.url, loc).toString()).openConnection() as HttpURLConnection
            c.setRequestProperty("User-Agent", Http.UA); c.connectTimeout = 20000; c.readTimeout = 30000
            redirects++
        }
        if (c.responseCode !in 200..299) throw Exception("Server answered ${c.responseCode}")
        val type = c.contentType?.lowercase() ?: ""
        if (type.startsWith("text/html")) throw Exception("That link opens a web page, not an audio file")
        val disp = c.getHeaderField("Content-Disposition") ?: ""
        val fromHeader = Regex("filename\\*?=(?:UTF-8'')?\"?([^\";]+)").find(disp)?.groupValues?.get(1)
        val fromUrl = c.url.path.substringAfterLast('/').takeIf { it.contains('.') }
        val ext = (fromHeader ?: fromUrl)?.substringAfterLast('.', "")?.lowercase()?.takeIf { it.length in 2..4 }
            ?: when { type.contains("mp4") || type.contains("m4a") -> "m4a"; type.contains("ogg") -> "ogg"; type.contains("wav") -> "wav"; else -> "mp3" }
        val base = when {
            title != null && !artist.isNullOrBlank() -> "$artist - $title"
            title != null -> title
            fromHeader != null -> java.net.URLDecoder.decode(fromHeader, "UTF-8").substringBeforeLast('.')
            fromUrl != null -> java.net.URLDecoder.decode(fromUrl, "UTF-8").substringBeforeLast('.')
            else -> "Download ${System.currentTimeMillis()}"
        }.replace(Regex("[\\\\/:*?\"<>|]"), " ").trim().take(120)
        var out = File(Dirs.downloads, "$base.$ext"); var n = 2
        while (out.exists()) { out = File(Dirs.downloads, "$base ($n).$ext"); n++ }
        val tmp = File(out.path + ".part")
        val total = c.contentLengthLong
        c.inputStream.use { inp ->
            tmp.outputStream().use { o ->
                val buf = ByteArray(64 * 1024); var read = 0L; var last = 0L
                onProgress(0, total)
                try {
                    while (true) {
                        kotlinx.coroutines.currentCoroutineContext().ensureActive()   // tap again = cancel
                        val r = inp.read(buf); if (r < 0) break
                        o.write(buf, 0, r); read += r
                        if (read - last > 128 * 1024) { last = read; onProgress(read, total) }
                    }
                } catch (e: Exception) { tmp.delete(); throw e }
            }
        }
        if (tmp.length() < 1024) { tmp.delete(); throw Exception("The file was empty") }
        tmp.renameTo(out)
        return out
    }
}
