package com.audioscribe.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Internet radio from the community Radio Browser directory (no key), same behavior as the iPhone app:
 * "Egypt (Arabic)" and "USA" sections, most played first, broken stations hidden (lastcheckok = 1),
 * only MP3 / AAC / HLS streams, genre chips, search, favorites and station logos.
 * A server is discovered through all.api.radio-browser.info; no stream URL is hard-coded.
 */
object Radio {
    data class Chip(val label: String, val tags: List<String>, val names: List<String> = emptyList())

    enum class Region(val label: String) { Egypt("Egypt (Arabic)"), USA("USA"), Favorites("Favorites"), World("World") }

    fun chips(r: Region): List<Chip> = when (r) {
        Region.Egypt -> (if (ContentFilter.showIslamic) listOf(Chip("Quran", listOf("quran"), listOf("قرآن", "القرآن"))) else emptyList()) + listOf(Chip("News", listOf("news")),
            Chip("Music", listOf("music", "pop", "arabic music")), Chip("Talk", listOf("talk")),
            Chip("Coptic/Christian", listOf("coptic", "christian"), listOf("coptic")))
        Region.USA -> listOf(Chip("Pop", listOf("pop")), Chip("Country", listOf("country")), Chip("Jazz", listOf("jazz")),
            Chip("News", listOf("news")), Chip("Christian", listOf("christian")))
        else -> emptyList()
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var hosts: List<String>? = null

    /** Server list from the official discovery endpoint (falls back to its DNS name, which round-robins). */
    private fun servers(): List<String> {
        hosts?.let { return it }
        val found = try {
            val arr = JSONArray(Http.get("https://all.api.radio-browser.info/json/servers", 10000) ?: "[]")
            (0 until arr.length()).map { arr.getJSONObject(it).optString("name") }.filter { it.endsWith("radio-browser.info") }.distinct().shuffled()
        } catch (_: Exception) { emptyList() }
        val list = found.map { "https://$it" }.ifEmpty { listOf("https://all.api.radio-browser.info") }
        if (found.isNotEmpty()) hosts = list
        return list
    }

    private fun query(path: String, params: List<Pair<String, String>>): List<JSONObject> {
        val qs = params.joinToString("&") { "${it.first}=${Util.enc(it.second)}" }
        for (h in servers()) {
            val body = Http.get("$h$path?$qs", 15000) ?: continue
            return try { val a = JSONArray(body); (0 until a.length()).map { a.getJSONObject(it) } } catch (_: Exception) { continue }
        }
        hosts = null   // every server failed: rediscover next time
        return emptyList()
    }

    /** Only streams that play reliably: MP3, AAC / AAC+, or HLS, and that passed the directory's last check. */
    fun playable(s: JSONObject): Boolean {
        val codec = s.optString("codec").uppercase()
        val hls = s.optInt("hls") == 1
        return s.optInt("lastcheckok", 1) == 1 && (hls || codec in setOf("MP3", "AAC", "AAC+", "HE-AAC"))
    }

    /** Resolved URLs with short-lived tokens (zeno.fm `zt=`) go stale; the station's own URL redirects to a fresh one. */
    private fun streamUrl(s: JSONObject): String? {
        val resolved = s.optString("url_resolved"); val raw = s.optString("url")
        if (resolved.isNotBlank() && !resolved.contains("zt=")) return resolved
        return raw.ifBlank { resolved.ifBlank { null } }
    }

    fun stationTrack(s: JSONObject): Track? {
        if (!playable(s)) return null
        val url = streamUrl(s) ?: return null
        val uuid = s.optString("stationuuid").ifBlank { return null }
        if (ContentFilter.hides(s.optString("name"), s.optString("tags"))) return null
        val name = s.optString("name").trim().ifBlank { "Radio" }
        val tags = s.optString("tags").split(",").map { it.trim() }.filter { it.isNotBlank() }.take(2).joinToString(", ")
        val place = listOf(s.optString("state"), s.optString("country")).firstOrNull { it.isNotBlank() }
        val sub = listOfNotNull(place, tags.ifBlank { null }).joinToString(" · ").ifBlank { "Internet radio" }
        val fav = s.optString("favicon").takeIf { it.startsWith("http") }
        val hls = s.optInt("hls") == 1
        return Track(id = "radio:$uuid", uri = url, title = name, artist = sub, album = "Radio", durationMs = 0, isLocal = false,
            artUrl = fav, mime = if (hls && !url.lowercase().contains(".m3u8")) "application/x-mpegURL" else null)
    }

    /** Most played first (clicks, then votes), duplicates removed. */
    private fun rank(list: List<JSONObject>): List<JSONObject> =
        list.distinctBy { it.optString("stationuuid") }
            .sortedWith(compareByDescending<JSONObject> { it.optInt("clickcount") }.thenByDescending { it.optInt("votes") })

    private val base = listOf("hidebroken" to "true", "order" to "clickcount", "reverse" to "true", "limit" to "80")

    suspend fun country(cc: String, chip: Chip? = null, search: String = ""): List<Track> = withContext(Dispatchers.IO) {
        val all: List<JSONObject> = when {
            search.isNotBlank() -> query("/json/stations/search", base + listOf("countrycode" to cc, "name" to search))
            chip == null -> query("/json/stations/bycountrycodeexact/$cc", base)
            else -> coroutineScope {
                (chip.tags.map { t -> async { query("/json/stations/search", base + listOf("countrycode" to cc, "tag" to t)) } } +
                    chip.names.map { n -> async { query("/json/stations/search", base + listOf("countrycode" to cc, "name" to n)) } })
                    .awaitAll().flatten()
            }
        }
        rank(all).mapNotNull { stationTrack(it) }
    }

    /** Coptic & Christian radio: Egypt first, then anywhere tagged coptic, then the USA; one copy of each. */
    suspend fun christian(): List<Track> = withContext(Dispatchers.IO) { coroutineScope {
        val tags = listOf("coptic", "christian", "gospel", "worship")
        val eg = async { country("EG", Chip("Coptic", tags, listOf("coptic", "قبطي", "ترانيم"))) }
        val world = async { rank(query("/json/stations/search", listOf("hidebroken" to "true", "order" to "clickcount", "reverse" to "true", "limit" to "40", "tag" to "coptic"))).mapNotNull { stationTrack(it) } }
        val us = async { country("US", Chip("Christian", tags, listOf("coptic"))) }
        (eg.await().take(30) + world.await().take(15) + us.await().take(30)).distinctBy { it.id }
    } }

    /** World: search by name, or Arabic-tagged stations when the box is empty (same as iPhone). */
    suspend fun world(search: String): List<Track> = withContext(Dispatchers.IO) {
        val p = listOf("hidebroken" to "true", "order" to "votes", "reverse" to "true", "limit" to "60") +
            (if (search.isBlank()) listOf("tag" to "arabic") else listOf("name" to search))
        rank(query("/json/stations/search", p)).mapNotNull { stationTrack(it) }
    }

    /** Featured Egypt: each name is looked up; the most-played station whose name really matches is kept, if any. */
    private val featuredNames = listOf(
        "Nogoum FM" to listOf("nogoum fm"), "Nile FM" to listOf("nile fm"), "Radio Masr" to listOf("radio masr", "راديو مصر"),
        "Mega FM" to listOf("mega fm"), "القرآن الكريم من القاهرة" to listOf("القرآن الكريم من القاهرة", "egyptian quran"),
        "Radio Hits 88.2" to listOf("radio hits 88.2", "hits 88.2"), "Nagham FM" to listOf("nagham fm"), "9090" to listOf("9090"),
    )

    private fun matches(name: String, keys: List<String>): Boolean {
        val n = name.lowercase()
        return keys.any { k ->
            val i = n.indexOf(k.lowercase()); if (i < 0) return@any false
            val end = i + k.length
            end >= n.length || !n[end].isLetterOrDigit()   // whole word: "Radio Masr" doesn't pick "Radio Masrawy"
        }
    }

    suspend fun featuredEgypt(): List<Track> = withContext(Dispatchers.IO) {
        coroutineScope {
            featuredNames.map { (q, keys) ->
                async {
                    val arr = query("/json/stations/search", listOf("name" to q, "countrycode" to "EG", "hidebroken" to "true",
                        "order" to "clickcount", "reverse" to "true", "limit" to "10"))
                    rank(arr).firstOrNull { matches(it.optString("name"), keys) && playable(it) }?.let { stationTrack(it) }
                }
            }.awaitAll().filterNotNull().distinctBy { it.id }
        }
    }

    /** Radio Browser asks apps to report a play so popular stations rank well. */
    fun countClick(t: Track) {
        if (!t.isLive) return
        val uuid = t.id.removePrefix("radio:")
        scope.launch { servers().firstOrNull()?.let { Http.get("$it/json/url/$uuid", 8000) } }
    }

    // ---- favorites, persisted as JSON ----
    private val _favorites = MutableStateFlow<List<Track>>(emptyList())
    val favorites: StateFlow<List<Track>> = _favorites
    private var favLoaded = false

    fun loadFavorites() {
        if (favLoaded) return; favLoaded = true
        _favorites.value = try {
            val a = JSONArray(Prefs.getString("radio_favorites") ?: "[]")
            (0 until a.length()).map { a.getJSONObject(it) }.map { o ->
                Track(o.getString("id"), o.getString("uri"), o.optString("title"), o.optString("artist"), "Radio", 0, false,
                    o.optString("art").ifBlank { null }, mime = o.optString("mime").ifBlank { null })
            }
        } catch (_: Exception) { emptyList() }
    }

    fun isFavorite(t: Track) = _favorites.value.any { it.id == t.id }

    fun toggleFavorite(t: Track) {
        loadFavorites()
        _favorites.value = if (isFavorite(t)) _favorites.value.filter { it.id != t.id } else _favorites.value + t
        val a = JSONArray()
        _favorites.value.forEach { s ->
            a.put(JSONObject().put("id", s.id).put("uri", s.uri).put("title", s.title).put("artist", s.artist)
                .put("art", s.artUrl ?: "").put("mime", s.mime ?: ""))
        }
        Prefs.putString("radio_favorites", a.toString())
    }
}
