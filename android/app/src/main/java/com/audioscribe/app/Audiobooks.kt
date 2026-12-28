package com.audioscribe.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Audiobooks from free, legal sources (no keys): LibriVox (public domain) and Internet Archive items that are
 * LibriVox recordings or carry a public-domain / Creative Commons licence. English or Arabic.
 */
object Audiobooks {
    private fun str(v: Any?): String = when (v) {
        is String -> v; is JSONArray -> (0 until v.length()).joinToString(", ") { v.optString(it) }; null -> ""; else -> v.toString()
    }

    private const val FREE = "(licenseurl:*creativecommons* OR licenseurl:*publicdomain* OR collection:librivoxaudio)"

    private fun iaQuery(lang: String, search: String): String {
        val s = search.trim()
        return if (lang == "ar") {
            val words = if (s.isBlank()) "title:(كتاب مسموع) OR title:(كتب صوتية) OR subject:(كتاب مسموع) OR subject:(كتب صوتية) OR subject:(\"audiobook arabic\") OR (subject:(audiobook) AND language:(arabic OR ara))"
                        else "title:($s) OR subject:($s)"
            "(($words) OR (collection:librivoxaudio AND language:(arabic OR ara)${if (s.isBlank()) "" else " AND title:($s)"})) AND mediatype:audio AND $FREE"
        } else {
            val base = "(collection:librivoxaudio OR collection:audio_bookspoetry) AND language:(english OR eng) AND mediatype:audio AND $FREE"
            if (s.isBlank()) base else "($base) AND (title:($s) OR creator:($s))"
        }
    }

    suspend fun archiveBooks(lang: String, search: String): List<FreeMusic.Book> = withContext(Dispatchers.IO) {
        val url = "https://archive.org/advancedsearch.php?q=${Util.enc(iaQuery(lang, search))}" +
            listOf("identifier", "title", "creator", "licenseurl", "description", "subject").joinToString("") { "&fl%5B%5D=$it" } +
            "&rows=40&output=json&sort%5B%5D=${Util.enc("downloads desc")}"
        val body = Http.get(url, 20000) ?: return@withContext emptyList()
        try {
            val docs = JSONObject(body).getJSONObject("response").getJSONArray("docs")
            (0 until docs.length()).mapNotNull { i ->
                val d = docs.getJSONObject(i)
                val id = d.optString("identifier").ifBlank { return@mapNotNull null }
                val title = str(d.opt("title")).ifBlank { id }
                if (ContentFilter.hides(title, str(d.opt("creator")), str(d.opt("subject")), str(d.opt("description")).take(400))) return@mapNotNull null
                val lic = d.optString("licenseurl").ifBlank { null }
                FreeMusic.Book("ia:$id", title, str(d.opt("creator")), "", "https://archive.org/details/$id", "",
                    "https://archive.org/services/img/$id", AskText.plain(str(d.opt("description"))).take(1200),
                    FreeMusic.licenseName(lic) ?: "Public Domain (LibriVox recording)", iaId = id,
                    licenseUrl = lic ?: "https://librivox.org/pages/public-domain/")
            }
        } catch (_: Exception) { emptyList() }
    }

    suspend fun browse(lang: String, search: String): List<FreeMusic.Book> = coroutineScope {
        val ia = async { archiveBooks(lang, search) }
        val lv = async {
            if (lang == "ar") emptyList()
            else if (search.isNotBlank()) FreeMusic.librivox(search)
            else listOf("pride", "sherlock", "alice", "pilgrim", "bible").map { async { FreeMusic.librivox(it).take(4) } }.awaitAll().flatten()
        }
        (lv.await() + ia.await()).distinctBy { it.title.lowercase() }
    }

    suspend fun chapters(b: FreeMusic.Book): List<FreeMusic.Item> {
        remember(b.title)
        val id = b.iaId ?: return FreeMusic.chapters(b)
        return FreeMusic.archiveFiles(FreeMusic.ArchiveItem(id, b.title, b.author, b.licenseUrl)).map {
            if (it.license?.startsWith("No licence") == true) it.copy(license = b.license, licenseUrl = b.licenseUrl) else it
        }
    }

    private fun known(): Set<String> = Prefs.getString("ab_titles")?.split("\n")?.toSet() ?: emptySet()
    private fun remember(title: String) { val k = known(); if (title !in k) Prefs.putString("ab_titles", (k + title).toList().takeLast(200).joinToString("\n")) }
    fun isBookTrack(t: Track) = t.id.startsWith("fm:LibriVox") || t.album in known()
}
