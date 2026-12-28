package com.audioscribe.app

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

// Podcasts (1.5): gallery, show page, Follow + New episodes, Favorites, Bookmarks, Continue listening,
// full episode lists (Newest ↔ Oldest, Play from first episode), similar shows, and episode transcripts as lyrics.

data class SavedEp(val show: Podcast, val ep: Episode) {
    val id: String get() = ep.trackId
    fun toJson(): JSONObject = JSONObject().put("s", show.toJson()).put("e", ep.toJson())
    companion object { fun fromJson(o: JSONObject) = SavedEp(Podcast.fromJson(o.getJSONObject("s")), Episode.fromJson(o.getJSONObject("e"))) }
}

data class Followed(val show: Podcast, val since: Long, val known: Set<String>)

/** Everything kept on the phone: follows, favorite shows, bookmarked episodes, played state and the episode index. */
object PodcastStore {
    val follows = MutableStateFlow<List<Followed>>(emptyList())
    val favorites = MutableStateFlow<List<Podcast>>(emptyList())
    val bookmarks = MutableStateFlow<List<SavedEp>>(emptyList())
    val newEpisodes = MutableStateFlow<List<SavedEp>>(emptyList())
    val played = MutableStateFlow<Set<String>>(emptySet())
    val refreshing = MutableStateFlow(false)
    /** Every episode that was played or listed: track id -> show + episode (streams use ep:<md5 url>). */
    private val known = HashMap<String, SavedEp>()
    /** Downloaded copies are found by their title. */
    private val byTitle = HashMap<String, String>()
    private var loaded = false
    private var lastRefresh = 0L
    private val file get() = File(Dirs.app.filesDir, "podcasts.json")
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private fun titleKey(t: String) = Util.md5(Util.norm(t))

    fun load() {
        if (loaded) return; loaded = true
        try {
            val j = JSONObject(file.readText())
            fun arr(k: String) = j.optJSONArray(k) ?: JSONArray()
            follows.value = arr("follows").let { a -> (0 until a.length()).map { val o = a.getJSONObject(it)
                Followed(Podcast.fromJson(o.getJSONObject("s")), o.optLong("since"), o.optJSONArray("k")?.let { k -> (0 until k.length()).map { k.getString(it) }.toSet() } ?: emptySet()) } }
            favorites.value = arr("favs").let { a -> (0 until a.length()).map { Podcast.fromJson(a.getJSONObject(it)) } }
            bookmarks.value = arr("marks").let { a -> (0 until a.length()).map { SavedEp.fromJson(a.getJSONObject(it)) } }
            newEpisodes.value = arr("new").let { a -> (0 until a.length()).map { SavedEp.fromJson(a.getJSONObject(it)) } }
            played.value = arr("played").let { a -> (0 until a.length()).map { a.getString(it) }.toSet() }
            arr("known").let { a -> for (i in 0 until a.length()) { val e = SavedEp.fromJson(a.getJSONObject(i)); known[e.id] = e; byTitle[titleKey(e.ep.title)] = e.id } }
        } catch (_: Exception) { }
    }

    @Synchronized private fun persist() {
        val j = JSONObject()
            .put("follows", JSONArray().apply { follows.value.forEach { put(JSONObject().put("s", it.show.toJson()).put("since", it.since).put("k", JSONArray(it.known.toList()))) } })
            .put("favs", JSONArray().apply { favorites.value.forEach { put(it.toJson()) } })
            .put("marks", JSONArray().apply { bookmarks.value.forEach { put(it.toJson()) } })
            .put("new", JSONArray().apply { newEpisodes.value.forEach { put(it.toJson()) } })
            .put("played", JSONArray(played.value.toList().takeLast(1500)))
            .put("known", JSONArray().apply { known.values.toList().takeLast(1500).forEach { put(it.toJson()) } })
        try { val tmp = File(file.path + ".tmp"); tmp.writeText(j.toString()); tmp.renameTo(file) } catch (_: Exception) { }
    }
    private fun save() { io.launch { persist() } }

    /** Called whenever an episode becomes a track (list, play, download). */
    fun remember(p: Podcast, e: Episode) {
        load()
        val s = SavedEp(p, e.copy(notes = "", summary = ""))
        if (known[s.id] == null) { known[s.id] = s; byTitle[titleKey(e.title)] = s.id }
    }
    fun rememberAll(p: Podcast, eps: List<Episode>) { eps.forEach { remember(p, it) }; save() }

    /** The show + episode behind a track: a stream (ep:…) or a downloaded copy (matched by title). */
    fun context(t: Track): SavedEp? {
        load()
        if (t.isLive) return null
        known[t.id]?.let { return it }
        if (!t.isLocal) return null
        return byTitle[titleKey(t.title)]?.let { known[it] }
    }
    /** Episode id (ep:…) for a stream or its downloaded copy. */
    fun episodeId(t: Track): String? = context(t)?.id

    // Follow
    fun isFollowing(p: Podcast) = follows.value.any { it.show.id == p.id }
    fun toggleFollow(p: Podcast, eps: List<Episode>) {
        load()
        if (isFollowing(p)) {
            follows.value = follows.value.filter { it.show.id != p.id }
            newEpisodes.value = newEpisodes.value.filter { it.show.id != p.id }
        } else {
            follows.value = listOf(Followed(p, System.currentTimeMillis(), eps.map { it.trackId }.toSet())) + follows.value
            val recent = eps.take(3).map { SavedEp(p, it.copy(notes = "", summary = "")) }
            newEpisodes.value = (newEpisodes.value.filter { it.show.id != p.id } + recent).sortedByDescending { it.ep.pubMs }.take(80)
            rememberAll(p, eps.take(3))
        }
        save()
    }
    fun isNew(e: SavedEp): Boolean {
        val f = follows.value.firstOrNull { it.show.id == e.show.id } ?: return false
        return e.id !in f.known && e.id !in played.value
    }
    fun markAllSeen() {
        follows.value = follows.value.map { f -> f.copy(known = f.known + newEpisodes.value.filter { it.show.id == f.show.id }.map { it.id }) }
        save()
    }

    /** Re-reads every followed feed (when Podcasts opens, at most every 15 min, and on Refresh). */
    suspend fun refresh(force: Boolean = false) {
        load()
        if (follows.value.isEmpty() || refreshing.value || Offline.on) return
        if (!force && System.currentTimeMillis() - lastRefresh < 15 * 60_000) return
        refreshing.value = true; lastRefresh = System.currentTimeMillis()
        try {
            val monthAgo = System.currentTimeMillis() - 30L * 86_400_000
            val out = ArrayList<SavedEp>()
            for (f in follows.value) {
                val feed = Podcasts.feed(f.show, all = false, force = true)
                if (feed == null) { out += newEpisodes.value.filter { it.show.id == f.show.id }; continue }
                val recent = feed.episodes.withIndex().filter { (i, e) -> i < 3 || e.pubMs > monthAgo }.take(12).map { it.value }
                rememberAll(f.show, recent)
                out += recent.map { SavedEp(f.show, it.copy(notes = "", summary = "")) }
            }
            newEpisodes.value = out.sortedByDescending { it.ep.pubMs }.take(80)
            save()
        } finally { refreshing.value = false }
    }

    // Favorite shows / bookmarked episodes
    fun isFavorite(p: Podcast) = favorites.value.any { it.id == p.id }
    fun toggleFavorite(p: Podcast) {
        favorites.value = if (isFavorite(p)) favorites.value.filter { it.id != p.id } else listOf(p) + favorites.value
        save()
    }
    fun isBookmarked(id: String) = bookmarks.value.any { it.id == id }
    fun toggleBookmark(e: SavedEp) {
        bookmarks.value = if (isBookmarked(e.id)) bookmarks.value.filter { it.id != e.id } else listOf(e.copy(ep = e.ep.copy(notes = "", summary = ""))) + bookmarks.value
        remember(e.show, e.ep); save()
    }

    // Played / progress (positions themselves are kept by History, every 4 s and on pause)
    fun isPlayed(id: String) = id in played.value
    fun setPlayed(id: String, on: Boolean) { played.value = if (on) played.value + id else played.value - id; save() }
    /** From History: near the end counts as played. */
    fun noteProgress(t: Track, posMs: Long, durMs: Long) {
        val id = episodeId(t) ?: return
        if (durMs > 60_000 && (posMs >= durMs - 30_000 || posMs.toDouble() / durMs > 0.97)) {
            if (id !in played.value) setPlayed(id, true)
        } else if (posMs > 10_000 && id in played.value) setPlayed(id, false)
    }
    fun finished(trackId: String) { val t = Library.byId(trackId) ?: known[trackId]?.let { Podcasts.track(it.show, it.ep) } ?: return; episodeId(t)?.let { setPlayed(it, true) } }

    /** Saved position for an episode: its stream id or its downloaded copy, whichever is newer. */
    fun entry(id: String): History.Entry? {
        val h = History.state.value
        val e = known[id]
        val copies = listOfNotNull(h[id]) + (if (e != null) Library.tracks.value.filter { it.isLocal && titleKey(it.title) == titleKey(e.ep.title) }.mapNotNull { h[it.id] } else emptyList())
        return copies.maxByOrNull { it.lastPlayed }
    }
    fun fraction(id: String): Float? { if (isPlayed(id)) return null; val f = History.partial(entry(id)); return if (f > 0f) f else null }
    fun leftText(id: String): String? {
        val e = entry(id) ?: return null
        if (isPlayed(id) || History.partial(e) <= 0f) return null
        val m = ((e.durMs - e.posMs) / 60_000).coerceAtLeast(1)
        return if (m >= 60) "${m / 60} h ${m % 60} min left" else "$m min left"
    }
    fun continueListening(): List<SavedEp> {
        load()
        val h = History.state.value
        return h.entries.filter { History.partial(it.value) > 0f }.sortedByDescending { it.value.lastPlayed }
            .mapNotNull { (id, _) -> known[id] ?: Library.byId(id)?.let { context(it) } }
            .filter { it.id !in played.value }.distinctBy { it.id }.take(15)
    }
    fun listenedShows(): List<Podcast> {
        val h = History.state.value
        return h.entries.sortedByDescending { it.value.lastPlayed }.mapNotNull { known[it.key]?.show }.distinctBy { it.id }
    }

    fun oldestFirst(p: Podcast) = Prefs.getBool("pod_oldest_${p.id}", false)
    fun setOldestFirst(p: Podcast, v: Boolean) = Prefs.putBool("pod_oldest_${p.id}", v)
}

object PodcastPlay {
    /** Streams [eps][i]; the rest follow in order. Each continues where it was left (History). */
    fun play(ctx: Context, p: Podcast, eps: List<Episode>, i: Int) {
        if (eps.isEmpty()) return
        PodcastStore.rememberAll(p, eps)
        val tracks = eps.map { Podcasts.asTrack(p, it) }
        Playback.play(ctx, tracks, i)
    }
    fun play(ctx: Context, e: SavedEp) {
        // a downloaded copy plays from the file
        val local = Library.tracks.value.firstOrNull { it.isLocal && Util.norm(it.title) == Util.norm(e.ep.title) && Util.norm(it.album) == Util.norm(e.show.name) }
        if (local != null) Playback.play(ctx, listOf(local), 0) else play(ctx, e.show, listOf(e.ep), 0)
    }
}

/** Free iTunes Search and top charts (no keys). */
object PodcastCatalog {
    sealed class Src { data class Chart(val country: String, val genre: Int?) : Src(); data class Search(val term: String, val country: String) : Src(); data class Mixed(val list: List<Src>) : Src() }
    val shelves: List<Pair<String, Src>> = listOf(
        "Top podcasts" to Src.Chart("us", null),
        "Top in Egypt" to Src.Chart("eg", null),
        "Arabic · بودكاست عربي" to Src.Mixed(listOf(Src.Search("بودكاست", "eg"), Src.Search("بودكاست عربي", "sa"))),
        "Christian & Coptic" to Src.Mixed(listOf(Src.Search("coptic orthodox", "us"), Src.Search("عظات قبطية", "eg"), Src.Chart("us", 1439))),
        "News" to Src.Chart("us", 1489),
        "Health" to Src.Chart("us", 1512),
        "Kids & Family" to Src.Chart("us", 1305),
        "Education" to Src.Chart("us", 1304),
    )
    suspend fun load(s: Src): List<Podcast> = when (s) {
        is Src.Chart -> Podcasts.chart(s.country, s.genre)
        is Src.Search -> Podcasts.search(s.term, s.country)
        is Src.Mixed -> s.list.flatMap { load(it) }.distinctBy { it.id }
    }
    val loaded = MutableStateFlow<Map<String, List<Podcast>>>(emptyMap())
    private var started = false
    fun start(scope: CoroutineScope) {
        if (started || Offline.on) return; started = true
        shelves.forEach { (t, s) -> scope.launch { val r = load(s); loaded.value = loaded.value + (t to r) } }
    }
}

/** Similar shows: candidates from iTunes Search, ranked on the phone (TF-IDF cosine), groups named by Gemini Nano when available. */
object PodcastRecommender {
    data class Group(val seed: Podcast, val label: String, val shows: List<Podcast>)
    private val cache = java.util.concurrent.ConcurrentHashMap<Long, Group>()
    val forYou = MutableStateFlow<List<Group>>(emptyList())
    private var forYouKey = ""

    private val stop = setOf("the", "and", "with", "for", "you", "your", "podcast", "podcasts", "show", "from", "this", "that", "are", "our",
        "في", "من", "على", "مع", "عن", "إلى", "الى", "بودكاست")
    fun tokens(s: String): List<String> = Util.norm(s).split(" ").filter { it.length > 2 && it !in stop }
    private fun text(p: Podcast, extra: String = "") = listOf(p.name, p.author, p.genreText, extra).joinToString(" ")

    /** TF-IDF cosine over the candidate set. */
    fun rank(seedText: String, cands: List<Pair<Podcast, String>>): List<Pair<Podcast, Double>> {
        val docs = listOf(tokens(seedText)) + cands.map { tokens(it.second) }
        val df = HashMap<String, Int>()
        docs.forEach { d -> d.toSet().forEach { df[it] = (df[it] ?: 0) + 1 } }
        val n = docs.size.toDouble()
        fun vec(d: List<String>): Map<String, Double> {
            val tf = HashMap<String, Double>(); d.forEach { tf[it] = (tf[it] ?: 0.0) + 1 }
            return tf.mapValues { (k, v) -> v * (Math.log(n / (df[k] ?: 1)) + 1) }
        }
        fun cos(a: Map<String, Double>, b: Map<String, Double>): Double {
            val dot = a.entries.sumOf { (k, v) -> v * (b[k] ?: 0.0) }
            val na = Math.sqrt(a.values.sumOf { it * it }); val nb = Math.sqrt(b.values.sumOf { it * it })
            return if (na > 0 && nb > 0) dot / (na * nb) else 0.0
        }
        val sv = vec(docs[0])
        return cands.mapIndexed { i, c -> c.first to cos(sv, vec(docs[i + 1])) }
    }

    suspend fun similar(seed: Podcast, excluding: Set<Long>, limit: Int = 12): List<Podcast> = withContext(Dispatchers.IO) {
        val arabic = Util.looksArabic(seed.name + " " + seed.author)
        val country = if (arabic) "eg" else "us"
        val desc = Podcasts.cachedFeed(seed)?.description ?: ""
        val kw = tokens(seed.name + " " + desc.take(300)).groupingBy { it }.eachCount().entries.sortedByDescending { it.value }.take(3).joinToString(" ") { it.key }
        val seen = HashSet<Long>().apply { add(seed.id) }
        val cands = ArrayList<Podcast>()
        fun add(xs: List<Podcast>) = xs.forEach { if (it.id !in excluding && seen.add(it.id)) cands += it }
        if (seed.genre.isNotBlank()) add(Podcasts.search(seed.genre + if (arabic) " عربي" else "", country, 40))
        if (kw.isNotBlank()) add(Podcasts.search(kw, country, 30))
        seed.genreIds.firstOrNull { it != "26" }?.toIntOrNull()?.let { add(Podcasts.chart(country, it, 30)) }
        if (cands.isEmpty() && seed.author.isNotBlank()) add(Podcasts.search(seed.author, country, 20))
        val ranked = rank(text(seed, desc.take(400)), cands.map { it to text(it) }).map { (p, s) ->
            var score = 0.7 * s
            if (seed.genre.isNotBlank() && p.genre == seed.genre) score += 0.25
            if (Util.looksArabic(p.name) == arabic) score += 0.1
            p to score
        }
        ranked.sortedByDescending { it.second }.take(limit).map { it.first }
    }

    suspend fun label(seed: Podcast, shows: List<Podcast>): String {
        val fallback = seed.genre.ifBlank { "Similar shows" }
        val st = try { AskLlm.check() } catch (_: Throwable) { null }
        if (st?.available != true) return fallback
        val list = (listOf(seed) + shows.take(6)).joinToString("\n") { "- ${it.name} (${it.genre})" }
        val out = try { AskLlm.generate("Name what these podcasts have in common in 2 to 4 words only (for example: Coptic sermons, Arabic health talk). Reply with the words only.\n$list") { } } catch (_: Throwable) { "" }
        val line = out.lines().firstOrNull()?.trim(' ', '"', '\'', '.', '*', '-')?.trim() ?: ""
        return if (line.isEmpty() || line.length > 40) fallback else line
    }

    suspend fun group(seed: Podcast, excluding: Set<Long>): Group? {
        cache[seed.id]?.let { return it }
        val shows = similar(seed, excluding)
        if (shows.isEmpty()) return null
        return Group(seed, label(seed, shows), shows).also { cache[seed.id] = it }
    }

    fun loadForYou(scope: CoroutineScope) {
        val seeds = (PodcastStore.follows.value.map { it.show } + PodcastStore.favorites.value + PodcastStore.listenedShows()).distinctBy { it.id }.take(4)
        val key = seeds.joinToString(",") { it.id.toString() }
        if (key == forYouKey || Offline.on) return
        forYouKey = key
        if (seeds.isEmpty()) { forYou.value = emptyList(); return }
        val mine = PodcastStore.follows.value.map { it.show.id }.toSet()
        scope.launch {
            val out = ArrayList<Group>()
            for (s in seeds) { group(s, mine)?.let { out += it; forYou.value = out.toList() } }
        }
    }
}

/** An episode's transcript shown as rolling lyrics in Now Playing. */
object EpisodeLyrics {
    val transcribing = MutableStateFlow<Map<String, Float>>(emptyMap())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    fun cacheKey(t: Track) = "lyr:" + (PodcastStore.episodeId(t) ?: t.id)

    fun toDoc(tr: AskTranscript, durationMs: Long): LyricsDoc? {
        val arabic = tr.language == "ar"
        val lines = if (tr.timed) {
            val ls = tr.lines.filter { it.startMs >= 0 }.sortedBy { it.startMs }
            ls.mapIndexed { i, l ->
                val end = if (i + 1 < ls.size) ls[i + 1].startMs else l.startMs + 6000
                LLine(l.startMs, end, l.text, spread(l.startMs, end, l.text), arabic)
            }
        } else {
            if (durationMs <= 0) return null
            val total = tr.lines.sumOf { it.text.length.coerceAtLeast(1) }.toDouble()
            var at = 0L
            tr.lines.map { l -> val d = (durationMs * l.text.length.coerceAtLeast(1) / total).toLong(); val x = LLine(at, at + d, l.text, spread(at, at + d, l.text), arabic); at += d; x }
        }
        return if (lines.isEmpty()) null else LyricsDoc(lines, false)
    }
    private fun spread(a: Long, b: Long, text: String): List<LWord> {
        val ws = text.split(" ").filter { it.isNotBlank() }
        val step = (b - a) / ws.size.coerceAtLeast(1)
        return ws.mapIndexed { i, w -> LWord(a + i * step, a + (i + 1) * step, w) }
    }

    /** Published transcript first; then a transcript Melodia made earlier (Ask or Transcribe). */
    suspend fun find(t: Track, durationMs: Long): LyricsDoc? {
        val ctx = PodcastStore.context(t) ?: return null
        val key = cacheKey(t)
        AskTranscripts.cached(key)?.let { return toDoc(it, durationMs) }
        val url = ctx.ep.transcriptUrl.ifBlank { EpisodeMeta.find(t)?.transcriptUrl ?: "" }
        if (url.isNotBlank() && !Offline.on) {
            AskTranscripts.fetchPublished(url, ctx.ep.transcriptType.ifBlank { EpisodeMeta.find(t)?.type ?: "" })?.let { AskTranscripts.store(key, it); return toDoc(it, durationMs) }
        }
        AskTranscripts.cached("ask:" + Util.md5(t.uri))?.takeIf { it.source == "device" }?.let { return toDoc(it, durationMs) }
        return null
    }

    /** "Transcribe": the episode (downloaded copy if there is one, else the stream) through the phone's on-device recognizer. */
    fun transcribe(ctx: Context, t: Track, onLines: (LyricsDoc) -> Unit) {
        if (!AskFileTranscriber.supported(ctx)) {
            Toast.makeText(ctx, "On-device transcription needs Android 13+ with an on-device speech model.", Toast.LENGTH_LONG).show(); return
        }
        if (transcribing.value.containsKey(t.id)) return
        val e = PodcastStore.context(t)
        val source = e?.let { s -> Library.tracks.value.firstOrNull { it.isLocal && Util.norm(it.title) == Util.norm(s.ep.title) } } ?: t
        if (e != null && source === t && !t.isLocal) {
            // keep a copy too (the normal episode download)
            Downloader.start(ctx, e.ep.audioUrl, e.ep.title, e.show.name, e.show.name, e.ep.artUrl)
        }
        transcribing.value = transcribing.value + (t.id to 0f)
        val dur = Playback.duration.value.takeIf { it > 0 } ?: t.durationMs
        scope.launch {
            val lines = ArrayList<AskLine>()
            val locale = if (Util.looksArabic(t.title + " " + t.artist + " " + (e?.show?.name ?: ""))) "ar-EG" else "en-US"
            try {
                AskFileTranscriber.transcribe(ctx, source, locale, onProgress = { p -> scope.launch { transcribing.value = transcribing.value + (t.id to p) } }) { line ->
                    scope.launch {
                        lines += line
                        if (lines.size <= 3 || lines.size % 3 == 0) toDoc(AskTranscript(AskTranscripts.merge(lines.toList()), "device"), dur)?.let(onLines)
                    }
                }
                if (lines.isNotEmpty()) {
                    val tr = AskTranscript(AskTranscripts.merge(lines.toList()), "device")
                    AskTranscripts.store(cacheKey(t), tr)
                    toDoc(tr, dur)?.let(onLines)
                } else Toast.makeText(ctx, "Couldn't transcribe this episode on the phone", Toast.LENGTH_LONG).show()
            } finally { transcribing.value = transcribing.value - t.id }
        }
    }
}

/** Opens a show page over everything (from tiles, Library and Now Playing). */
object PodcastUi {
    val openShow = MutableStateFlow<Podcast?>(null)
}

// ---- UI ----

@Composable
fun PodcastTile(p: Podcast, size: Int = 150) {
    val favs by PodcastStore.favorites.collectAsState()
    Column(Modifier.width(size.dp).clickable { PodcastUi.openShow.value = p }) {
        Box(Modifier.size(size.dp)) {
            CoverImage(p.artUrl, p.name, Modifier.fillMaxSize(), corner = 10.dp, logo = false, initialsFallback = true)
            if (favs.any { it.id == p.id }) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(24.dp).clip(CircleShape).background(Color(0x99000000)), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Star, null, tint = Color.White, modifier = Modifier.size(14.dp))
            }
        }
        Text(p.name, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp),
            style = TextStyle(textDirection = TextDirection.Content))
        Text(p.author, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun EpisodeTile(e: SavedEp) {
    val ctx = LocalContext.current
    val hist by History.state.collectAsState()
    val played by PodcastStore.played.collectAsState()
    val follows by PodcastStore.follows.collectAsState()
    val frac = remember(hist, played) { PodcastStore.fraction(e.id) }
    val isNew = remember(follows, played) { PodcastStore.isNew(e) }
    Column(Modifier.width(150.dp).combinedClickable(onClick = { PodcastPlay.play(ctx, e) }, onLongClick = { PodcastStore.toggleBookmark(e)
        Toast.makeText(ctx, if (PodcastStore.isBookmarked(e.id)) "Bookmarked" else "Bookmark removed", Toast.LENGTH_SHORT).show() })) {
        Box(Modifier.size(150.dp)) {
            CoverImage(e.ep.artUrl.ifBlank { e.show.artUrl }, e.show.name, Modifier.fillMaxSize(), corner = 10.dp, initialsFallback = true)
            if (isNew) Box(Modifier.align(Alignment.TopStart).padding(8.dp).size(10.dp).clip(CircleShape).background(Color.White))
            if (frac != null) LinearProgressIndicator(progress = { frac }, modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(8.dp).height(4.dp).clip(CircleShape),
                color = Color.White, trackColor = Color.White.copy(alpha = 0.3f))
        }
        Text(e.ep.title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp),
            style = TextStyle(textDirection = TextDirection.Content))
        Text(remember(hist, played) { PodcastStore.leftText(e.id) } ?: e.show.name, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun EpisodeListRow(p: Podcast, e: Episode, onPlay: () -> Unit) {
    val ctx = LocalContext.current
    val hist by History.state.collectAsState()
    val played by PodcastStore.played.collectAsState()
    val marks by PodcastStore.bookmarks.collectAsState()
    val follows by PodcastStore.follows.collectAsState()
    val current by Playback.current.collectAsState()
    val id = e.trackId
    val saved = SavedEp(p, e)
    val isPlayed = id in played
    val frac = remember(hist, played) { PodcastStore.fraction(id) }
    val left = remember(hist, played) { PodcastStore.leftText(id) }
    val isNew = remember(follows, played) { PodcastStore.isNew(saved) }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable(onClick = onPlay).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Box {
            Icon(if (current?.id == id) Icons.Filled.GraphicEq else Icons.Filled.PlayCircle, "Play", tint = Color.White, modifier = Modifier.size(36.dp))
            if (isNew) Box(Modifier.align(Alignment.TopStart).size(9.dp).clip(CircleShape).background(Color.White))
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(e.title, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.alpha(if (isPlayed) 0.55f else 1f),
                style = TextStyle(textDirection = TextDirection.Content))
            val sub = listOf(e.date, when { isPlayed -> "Played ✓"; left != null -> left; e.durationMs > 0 -> "${(e.durationMs / 60_000).coerceAtLeast(1)} min"; else -> "" })
                .filter { it.isNotBlank() }.joinToString(" • ")
            Text(sub, color = Gray, fontSize = 12.sp)
            if (frac != null) LinearProgressIndicator(progress = { frac }, modifier = Modifier.padding(top = 4.dp).width(160.dp).height(3.dp), color = Color.White, trackColor = Surface3)
        }
        IconButton(onClick = { PodcastStore.toggleBookmark(saved) }) {
            Icon(if (marks.any { it.id == id }) Icons.Filled.Star else Icons.Outlined.StarBorder, if (marks.any { it.id == id }) "Remove bookmark" else "Bookmark episode", tint = Color.White)
        }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, "More", tint = Color.White) }
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Ask this episode") }, leadingIcon = { Icon(Icons.Filled.QuestionAnswer, null) }, onClick = { menu = false; AskUi.open.value = Podcasts.asTrack(p, e) })
                DropdownMenuItem(text = { Text("Download") }, leadingIcon = { Icon(Icons.Filled.Download, null) }, onClick = {
                    menu = false; PodcastStore.remember(p, e); EpisodeMeta.save(e)
                    val msg = Downloader.start(ctx, e.audioUrl, e.title, p.name, p.name, e.artUrl)
                    Toast.makeText(ctx, msg ?: "Downloading for offline…", Toast.LENGTH_SHORT).show()
                })
                DropdownMenuItem(text = { Text(if (isPlayed) "Mark as unplayed" else "Mark as played") }, leadingIcon = { Icon(Icons.Filled.CheckCircle, null) },
                    onClick = { menu = false; PodcastStore.remember(p, e); PodcastStore.setPlayed(id, !isPlayed) })
            }
        }
    }
}

/** Show page: big artwork, Follow, ☆, Newest ↔ Oldest (remembered), Play from first episode, Similar podcasts, all episodes. */
@Composable
fun PodcastShowScreen(p: Podcast, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val follows by PodcastStore.follows.collectAsState()
    val favs by PodcastStore.favorites.collectAsState()
    var eps by remember(p.id) { mutableStateOf(Podcasts.cachedFeed(p)?.episodes ?: emptyList()) }
    var loading by remember(p.id) { mutableStateOf(true) }
    var oldest by remember(p.id) { mutableStateOf(PodcastStore.oldestFirst(p)) }
    var shown by remember(p.id) { mutableIntStateOf(100) }
    var similar by remember(p.id) { mutableStateOf<List<Podcast>?>(null) }
    var simLabel by remember(p.id) { mutableStateOf("") }
    LaunchedEffect(p.id) {
        val f = Podcasts.feed(p, all = true)
        if (f != null) { eps = f.episodes; PodcastStore.rememberAll(p, f.episodes.take(300)) }
        loading = false
        if (!Offline.on) {
            val g = PodcastRecommender.group(p, PodcastStore.follows.value.map { it.show.id }.toSet())
            similar = g?.shows ?: emptyList(); simLabel = if (g != null && g.label != p.genre) g.label else ""
        }
    }
    val list = if (oldest) eps.reversed() else eps
    val following = follows.any { it.show.id == p.id }
    val fav = favs.any { it.id == p.id }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                CoverImage(p.artUrl, p.name, Modifier.size(220.dp), corner = 14.dp, initialsFallback = true)
                Text(p.name, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 12.dp),
                    style = TextStyle(textDirection = TextDirection.Content))
                Text(listOf(p.author, p.genre).filter { it.isNotBlank() }.joinToString(" · "), color = Gray, textAlign = TextAlign.Center)
                Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.clip(CircleShape).background(if (following) Color.White else Color.Transparent).border(1.dp, Color.White.copy(alpha = 0.6f), CircleShape)
                        .clickable { PodcastStore.toggleFollow(p, eps) }.padding(horizontal = 20.dp, vertical = 8.dp)) {
                        Text(if (following) "Following" else "Follow", color = if (following) Black else Color.White, fontWeight = FontWeight.SemiBold)
                    }
                    IconButton(onClick = { PodcastStore.toggleFavorite(p) }) {
                        Icon(if (fav) Icons.Filled.Star else Icons.Outlined.StarBorder, if (fav) "Remove from favorite podcasts" else "Add to favorite podcasts", tint = Color.White, modifier = Modifier.size(30.dp))
                    }
                }
                Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(onClick = { oldest = !oldest; PodcastStore.setOldestFirst(p, oldest); shown = 100 }) {
                        Icon(Icons.Filled.SwapVert, null, tint = Color.White); Text(if (oldest) " Oldest first" else " Newest first", color = Color.White)
                    }
                    Button(onClick = { PodcastPlay.play(ctx, p, eps.reversed(), 0) }, enabled = eps.isNotEmpty(),
                        colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) {
                        Icon(Icons.Filled.PlayArrow, null); Text(" Play from first")
                    }
                }
                if (eps.isNotEmpty()) Text("${eps.size} episodes", color = Gray, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
            }
        }
        item {
            similar?.let { s ->
                Shelf("Similar podcasts", s) { PodcastTile(it, 120) }
                if (simLabel.isNotBlank()) Text(simLabel, color = Gray, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp))
            }
            if (loading) Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(color = Color.White, modifier = Modifier.size(20.dp)); Text("  Loading all episodes…", color = Gray)
            }
            if (!loading && eps.isEmpty()) Text("Couldn't load episodes from this feed.", color = Gray, modifier = Modifier.padding(16.dp))
        }
        itemsIndexed(list.take(shown), key = { _, e -> e.audioUrl }) { i, e -> EpisodeListRow(p, e) { PodcastPlay.play(ctx, p, list, i) } }
        if (list.size > shown) item {
            TextButton(onClick = { shown += 100 }, Modifier.fillMaxWidth()) { Text("Show more (${list.size - shown} more)", color = Color.White) }
        }
        item { Spacer(Modifier.height(90.dp)) }
    }
}

/** Online › Podcasts gallery, as LazyColumn items. */
fun LazyListScope.podcastGallery(results: List<Podcast>?, onClearResults: () -> Unit) {
    item {
        val ctx = LocalContext.current
        val scope = rememberCoroutineScope()
        val shelves by PodcastCatalog.loaded.collectAsState()
        val follows by PodcastStore.follows.collectAsState()
        val favs by PodcastStore.favorites.collectAsState()
        val newEps by PodcastStore.newEpisodes.collectAsState()
        val played by PodcastStore.played.collectAsState()
        val hist by History.state.collectAsState()
        val forYou by PodcastRecommender.forYou.collectAsState()
        val refreshing by PodcastStore.refreshing.collectAsState()
        var seeNew by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) { PodcastStore.load(); PodcastCatalog.start(scope); PodcastStore.refresh(); PodcastRecommender.loadForYou(scope) }
        LaunchedEffect(follows, favs) { PodcastRecommender.loadForYou(scope) }
        Column {
            if (results != null) {
                ShelfHeader("Search results", null)
                if (results.isEmpty()) Text("No podcasts found.", color = Gray, modifier = Modifier.padding(16.dp))
                else androidx.compose.foundation.lazy.LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    items(results.size) { i -> PodcastTile(results[i]) }
                }
                TextButton(onClick = onClearResults, Modifier.padding(horizontal = 8.dp)) { Text("Clear search", color = Gray) }
            }
            val cont = remember(hist, played) { PodcastStore.continueListening() }
            Shelf("Continue listening", cont) { EpisodeTile(it) }
            if (newEps.isNotEmpty()) {
                val n = remember(newEps, played, follows) { newEps.count { PodcastStore.isNew(it) } }
                Shelf(if (n > 0) "New episodes · $n" else "New episodes", newEps, onSeeAll = { seeNew = !seeNew }) { EpisodeTile(it) }
                if (seeNew) Column {
                    Row(Modifier.padding(horizontal = 16.dp)) {
                        TextButton(onClick = { PodcastStore.markAllSeen() }) { Text("Mark all seen", color = Color.White) }
                        TextButton(onClick = { scope.launch { PodcastStore.refresh(force = true) } }, enabled = !refreshing) { Text(if (refreshing) "Refreshing…" else "Refresh", color = Color.White) }
                    }
                    newEps.forEach { e -> EpisodeListRow(e.show, e.ep) { PodcastPlay.play(ctx, e) } }
                }
            }
            Shelf("Following", follows.map { it.show }) { PodcastTile(it) }
            Shelf("Favorites", favs) { PodcastTile(it) }
            forYou.forEach { g ->
                Shelf("Because you follow ${g.seed.name}", g.shows) { PodcastTile(it) }
                Text("For you · ${g.label}", color = Gray, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp))
            }
            PodcastCatalog.shelves.forEach { (title, _) -> Shelf(title, shelves[title]) { PodcastTile(it) } }
            Text("Charts and search: Apple Podcasts directory. Downloaded episodes play offline.", color = DimGray, fontSize = 12.sp, modifier = Modifier.padding(16.dp))
        }
    }
}

/** Library › Podcasts: Continue listening, Favorite shows, Following, Bookmarked episodes (swipe to remove). */
@Composable
fun LibraryPodcastsScreen() {
    val ctx = LocalContext.current
    val follows by PodcastStore.follows.collectAsState()
    val favs by PodcastStore.favorites.collectAsState()
    val marks by PodcastStore.bookmarks.collectAsState()
    val played by PodcastStore.played.collectAsState()
    val hist by History.state.collectAsState()
    LaunchedEffect(Unit) { PodcastStore.load() }
    val cont = remember(hist, played) { PodcastStore.continueListening() }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item { Shelf("Continue listening", cont) { EpisodeTile(it) } }
        if (favs.isNotEmpty()) { item { SectionTitle("Favorite shows") }; items(favs, key = { "f" + it.id }) { ShowRow(it) } }
        if (follows.isNotEmpty()) { item { SectionTitle("Following") }; items(follows.map { it.show }, key = { "w" + it.id }) { ShowRow(it) } }
        item { SectionTitle("Bookmarked episodes") }
        if (marks.isEmpty()) item { Text("Tap the ☆ on an episode or in Now Playing to keep it here.", color = Gray, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp)) }
        items(marks, key = { "b" + it.id }) { e ->
            SwipeRow(favorite = true, onFavorite = { }, onSwipeLeft = { PodcastStore.toggleBookmark(e) }, leftLabel = "Remove") {
                Row(Modifier.fillMaxWidth().clickable { PodcastPlay.play(ctx, e) }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    CoverImage(e.ep.artUrl.ifBlank { e.show.artUrl }, e.show.name, Modifier.size(52.dp), corner = 6.dp, initialsFallback = true)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(e.ep.title, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis, style = TextStyle(textDirection = TextDirection.Content))
                        Text(remember(hist, played) { PodcastStore.leftText(e.id) } ?: e.show.name, color = Gray, fontSize = 12.sp, maxLines = 1)
                    }
                    Icon(Icons.Filled.PlayCircle, "Play", tint = Color.White)
                }
            }
        }
        if (favs.isEmpty() && follows.isEmpty() && marks.isEmpty() && cont.isEmpty())
            item { Text("Star a show or follow it in Online › Podcasts and it appears here.", color = Gray, fontSize = 13.sp, modifier = Modifier.padding(16.dp)) }
        item { Spacer(Modifier.height(90.dp)) }
    }
}

@Composable
private fun ShowRow(p: Podcast) {
    Row(Modifier.fillMaxWidth().clickable { PodcastUi.openShow.value = p }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        CoverImage(p.artUrl, p.name, Modifier.size(52.dp), corner = 8.dp, initialsFallback = true)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(p.name, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis, style = TextStyle(textDirection = TextDirection.Content))
            Text(p.author, color = Gray, fontSize = 12.sp, maxLines = 1)
        }
        Icon(Icons.Filled.ChevronRight, null, tint = Gray)
    }
}
