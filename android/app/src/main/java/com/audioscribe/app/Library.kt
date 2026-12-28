package com.audioscribe.app

import android.content.ContentUris
import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

/** The user's library: device audio (MediaStore) + files saved by the in-app downloader. */
object Library {
    private val _tracks = MutableStateFlow<List<Track>>(emptyList())
    val tracks: StateFlow<List<Track>> = _tracks
    private val _favorites = MutableStateFlow<Set<String>>(emptySet())
    val favorites: StateFlow<Set<String>> = _favorites
    private val _lyricsFound = MutableStateFlow<Set<String>>(emptySet())   // track keys with cached lyrics
    val lyricsFound: StateFlow<Set<String>> = _lyricsFound
    val lyricsText = HashMap<String, String>()                           // key -> plain lyrics, for search
    private val _loading = MutableStateFlow(false)
    val loading: StateFlow<Boolean> = _loading

    /** Extra tracks (podcast episodes being streamed) so the player can resolve them by id. */
    val extra = HashMap<String, Track>()

    fun byId(id: String?): Track? = id?.let { i -> _tracks.value.firstOrNull { it.id == i } ?: extra[i] }

    fun init() { _favorites.value = Prefs.favorites() }

    fun toggleFavorite(t: Track) {
        val on = t.id !in _favorites.value
        Prefs.setFavorite(t.id, on)
        _favorites.value = Prefs.favorites()
    }

    suspend fun scan(ctx: Context, hasPermission: Boolean) = withContext(Dispatchers.IO) {
        _loading.value = true
        val out = ArrayList<Track>()
        if (hasPermission) out += scanMediaStore(ctx)
        out += scanDownloads()
        val seen = HashSet<String>()
        val list = out.filter { seen.add(it.id) }.sortedBy { it.title.lowercase() }
        _tracks.value = list
        loadLyricsIndex(list)
        _loading.value = false
    }

    private fun scanMediaStore(ctx: Context): List<Track> {
        val res = ArrayList<Track>()
        val uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val proj = arrayOf(
            MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM, MediaStore.Audio.Media.DURATION, MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.DATA, MediaStore.Audio.Media.DATE_ADDED,
        )
        val sel = "${MediaStore.Audio.Media.DURATION} >= 15000"
        try {
            ctx.contentResolver.query(uri, proj, sel, null, null)?.use { c ->
                val iId = c.getColumnIndexOrThrow(proj[0]); val iT = c.getColumnIndexOrThrow(proj[1])
                val iA = c.getColumnIndexOrThrow(proj[2]); val iAl = c.getColumnIndexOrThrow(proj[3])
                val iD = c.getColumnIndexOrThrow(proj[4]); val iN = c.getColumnIndexOrThrow(proj[5])
                val iP = c.getColumnIndexOrThrow(proj[6]); val iDa = c.getColumnIndexOrThrow(proj[7])
                while (c.moveToNext()) {
                    val id = c.getLong(iId)
                    val path = c.getString(iP) ?: ""
                    if (path.contains("/Melodia/") || path.contains("/AudioScribe/")) continue   // our own downloads are added below
                    val rawTitle = c.getString(iT)?.takeIf { it.isNotBlank() }
                        ?: c.getString(iN)?.substringBeforeLast('.') ?: "Unknown"
                    val (artist, title) = TitleCleaner.split(rawTitle, c.getString(iA))
                    val album = c.getString(iAl)?.takeUnless { it.equals("<unknown>", true) } ?: ""
                    res += Track(
                        id = "ms:$id",
                        uri = ContentUris.withAppendedId(uri, id).toString(),
                        title = title, artist = artist, album = album,
                        durationMs = c.getLong(iD), path = path, dateAdded = c.getLong(iDa),
                    )
                }
            }
        } catch (_: Exception) { }
        return res
    }

    // ---- downloads ----
    private val indexFile get() = File(Dirs.downloads, ".index.json")

    fun recordDownload(file: File, title: String, artist: String, album: String, artUrl: String?) {
        val j = try { JSONObject(indexFile.readText()) } catch (_: Exception) { JSONObject() }
        j.put(file.name, JSONObject().put("title", title).put("artist", artist).put("album", album).put("art", artUrl ?: ""))
        indexFile.writeText(j.toString())
    }

    private fun scanDownloads(): List<Track> {
        val idx = try { JSONObject(indexFile.readText()) } catch (_: Exception) { JSONObject() }
        val exts = setOf("mp3", "m4a", "aac", "ogg", "opus", "wav", "flac", "webm", "mp4", "3gp", "amr")
        return (Dirs.downloads.listFiles() ?: emptyArray()).filter { it.isFile && it.extension.lowercase() in exts && it.length() > 0 }
            .map { f ->
                val meta = idx.optJSONObject(f.name)
                var dur = 0L
                var tagT: String? = null; var tagA: String? = null; var tagAl: String? = null
                try {
                    MediaMetadataRetriever().apply {
                        setDataSource(f.absolutePath)
                        dur = extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                        tagT = extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                        tagA = extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                        tagAl = extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)
                        release()
                    }
                } catch (_: Exception) { }
                val rawTitle = meta?.optString("title")?.takeIf { it.isNotBlank() } ?: tagT?.takeIf { it.isNotBlank() } ?: f.nameWithoutExtension
                val rawArtist = meta?.optString("artist")?.takeIf { it.isNotBlank() } ?: tagA
                val (artist, title) = TitleCleaner.split(rawTitle, rawArtist)
                Track(
                    id = "dl:${f.name}", uri = Uri.fromFile(f).toString(), title = title, artist = artist,
                    album = meta?.optString("album")?.takeIf { it.isNotBlank() } ?: tagAl ?: "Downloads",
                    durationMs = dur, artUrl = meta?.optString("art")?.takeIf { it.isNotBlank() },
                    path = f.absolutePath, dateAdded = f.lastModified() / 1000,
                )
            }
    }

    /** Swipe-to-delete: the row disappears at once and comes back on Undo. */
    fun hide(t: Track) { _tracks.value = _tracks.value.filter { it.id != t.id } }
    fun unhide(t: Track) { if (_tracks.value.none { it.id == t.id }) _tracks.value = (_tracks.value + t).sortedBy { it.title.lowercase() } }

    fun deleteDownload(t: Track): Boolean {
        if (!t.id.startsWith("dl:")) return false
        val f = File(t.path)
        val ok = f.delete()
        File(f.parentFile, ".covers").listFiles()?.filter { it.nameWithoutExtension == f.nameWithoutExtension }?.forEach { it.delete() }
        _tracks.value = _tracks.value.filter { it.id != t.id }
        return ok
    }

    // ---- lyrics index (for "Lyrics found" + search) ----
    private fun loadLyricsIndex(list: List<Track>) {
        val found = HashSet<String>()
        for (t in list) {
            val doc = Lyrics.cached(t) ?: continue
            found += t.key
            lyricsText[t.key] = doc.lines.joinToString(" ") { it.text }
        }
        _lyricsFound.value = found
    }

    fun noteLyrics(t: Track, doc: LyricsDoc) {
        lyricsText[t.key] = doc.lines.joinToString(" ") { it.text }
        _lyricsFound.value = _lyricsFound.value + t.key
    }

    fun search(q: String): List<Track> {
        val s = q.trim().lowercase()
        if (s.isEmpty()) return emptyList()
        val all = _tracks.value
        val meta = all.filter { it.title.lowercase().contains(s) || it.artist.lowercase().contains(s) || it.album.lowercase().contains(s) }
        val lyr = all.filter { it !in meta && (lyricsText[it.key]?.lowercase()?.contains(s) == true) }
        return meta + lyr
    }

    fun albums(): List<Pair<String, List<Track>>> =
        _tracks.value.filter { it.album.isNotBlank() }.groupBy { it.album }
            .toList().sortedByDescending { it.second.size }

    // ---- themes ----
    val themeOrder = listOf("Faith & Worship", "Arabic Music", "Kids & Family", "Talks & Podcasts", "Learning",
        "Health & Medicine", "Pop & Hits", "Rock & Alternative", "Hip-Hop & R&B", "Chill & Instrumental", "Voice Notes")
    private val seeds = mapOf(
        "Faith & Worship" to listOf("god", "jesus", "christ", "lord", "church", "prayer", "bible", "gospel", "holy", "saint", "hymn", "worship", "psalm", "liturgy", "coptic", "sermon", "praise", "orthodox", "tasbeha",
            "الله", "يسوع", "المسيح", "الرب", "كنيسة", "صلاة", "ترنيمة", "ترانيم", "قداس", "تسبحة", "الانجيل", "القديس", "عظة", "مزمور", "كيهك"),
        "Arabic Music" to listOf("habibi", "tarab", "mahraganat", "khaleeji", "amr diab", "fairuz", "umm kulthum", "abdel halim", "tamer hosny", "حبيبي", "اغنية", "أغنية", "قلبي", "عمرو دياب", "فيروز", "ام كلثوم", "أم كلثوم"),
        "Kids & Family" to listOf("kids", "children", "bedtime", "lullaby", "nursery", "princess", "cartoon", "baby shark", "disney", "frozen", "اطفال", "أطفال", "حدوتة"),
        "Talks & Podcasts" to listOf("podcast", "episode", "interview", "ep.", "audiobook", "بودكاست", "حلقة"),
        "Learning" to listOf("lesson", "lecture", "course", "chapter", "exam", "study", "grammar", "درس", "محاضرة", "شرح"),
        "Health & Medicine" to listOf("health", "medicine", "pharmacy", "doctor", "clinical", "diabetes", "صحة", "دواء"),
        "Pop & Hits" to listOf("pop", "dance", "hits", "remix", "party", "edm", "feat", "ft."),
        "Rock & Alternative" to listOf("rock", "metal", "punk", "alternative", "indie", "guitar"),
        "Hip-Hop & R&B" to listOf("hip-hop", "hip hop", "rap", "r&b", "trap", "soul"),
        "Chill & Instrumental" to listOf("instrumental", "classical", "piano", "ambient", "lofi", "lo-fi", "jazz", "chill", "relax", "sleep", "meditation", "soundtrack", "oud"),
        "Voice Notes" to listOf("voice memo", "voice note", "recording", "whatsapp", "ptt", "aud-", "audio_"),
    )
    private val themeCache = HashMap<String, String>()
    fun theme(t: Track): String = themeCache.getOrPut(t.id) {
        val meta = "${t.title} ${t.artist} ${t.album} ${t.path}".lowercase()
        val best = seeds.maxByOrNull { (_, ws) -> ws.count { meta.contains(it) } }
        if (best != null && best.value.any { meta.contains(it) }) best.key
        else if (Util.looksArabic(t.title + t.artist)) "Arabic Music"
        else if (t.durationMs > 20 * 60_000) "Talks & Podcasts"
        else "Pop & Hits"
    }
}
