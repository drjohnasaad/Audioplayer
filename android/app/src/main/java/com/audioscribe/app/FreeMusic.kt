package com.audioscribe.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Free Music: only free and legal catalogs, no API keys (same sources as the iPhone app).
 * Internet Archive (public-domain / Creative Commons audio collections), ccMixter (Creative Commons music)
 * and LibriVox (public-domain audiobooks). Everything streams through the normal player and can be saved
 * to the library with the in-app downloader. Radio lives in Radio.kt.
 */
object FreeMusic {
    enum class Source(val label: String, val full: String) {
        Archive("Archive", "Internet Archive"), CcMixter("ccMixter", "ccMixter"), LibriVox("LibriVox", "LibriVox")
    }

    data class ArchiveItem(val id: String, val title: String, val creator: String, val licenseUrl: String?) {
        val art get() = "https://archive.org/services/img/$id"
        val page get() = "https://archive.org/details/$id"
    }
    data class Book(val id: String, val title: String, val author: String, val rss: String, val page: String?, val total: String, val art: String?,
                    val description: String = "", val license: String = "Public Domain (LibriVox)", val iaId: String? = null, val licenseUrl: String? = null)

    /** A streamed item with its licence, shown under the title. */
    data class Item(val track: Track, val license: String?, val licenseUrl: String?, val page: String?)

    fun licenseName(url: String?): String? {
        val u = url?.lowercase()?.takeIf { it.isNotBlank() } ?: return null
        if (u.contains("publicdomain/zero")) return "CC0 (public domain)"
        if (u.contains("publicdomain")) return "Public Domain"
        listOf("by-nc-nd" to "CC BY-NC-ND", "by-nc-sa" to "CC BY-NC-SA", "by-nc" to "CC BY-NC", "by-nd" to "CC BY-ND", "by-sa" to "CC BY-SA", "/by/" to "CC BY")
            .firstOrNull { u.contains(it.first) }?.let { return it.second + " (Creative Commons)" }
        return "See licence link"
    }

    private fun str(v: Any?): String = when (v) {
        is String -> v
        is JSONArray -> (0 until v.length()).joinToString(", ") { v.optString(it) }
        null -> ""
        else -> v.toString()
    }

    private fun streamTrack(source: Source, id: String, title: String, artist: String, album: String, url: String, durMs: Long, art: String?) =
        Track(id = "fm:${source.name}:" + Util.md5(id), uri = url, title = title, artist = artist, album = album,
            durationMs = durMs, isLocal = false, artUrl = art)

    // ---- Internet Archive ----
    suspend fun archiveSearch(q: String, popular: Boolean = false): List<ArchiveItem> =
        archiveQuery("($q) AND mediatype:audio AND (collection:opensource_audio OR collection:netlabels OR collection:78rpm OR collection:etree OR collection:audio_music)", popular)

    /** Christian shelves (same queries as the iPhone): full Internet Archive queries, most downloaded first. */
    val christianShelves = listOf(
        "Coptic Hymns" to "(subject:(coptic) OR title:(coptic) OR subject:(tasbeha) OR title:(tasbeha) OR title:(\"coptic hymns\") OR title:(\"coptic orthodox\") OR title:(\"الألحان القبطية\") OR title:(تسبحة) OR subject:(تسبحة) OR title:(ألحان) OR subject:(\"coptic orthodox\")) AND mediatype:audio",
        "Arabic Christian Praise · ترانيم" to "(title:(ترانيم) OR subject:(ترانيم) OR title:(ترنيمة) OR title:(taraneem) OR subject:(taraneem) OR subject:(\"arabic christian\") OR title:(\"arabic christian\") OR title:(\"arabic worship\")) AND mediatype:audio",
        "Christian & Gospel" to "(subject:(gospel) OR subject:(hymns) OR subject:(\"christian music\") OR subject:(worship)) AND mediatype:audio AND (licenseurl:*creativecommons* OR licenseurl:*publicdomain* OR collection:78rpm OR collection:georgeblood)",
    )

    /** Saving offline only for public-domain / Creative Commons items; everything else streams only. */
    fun isFreeLicence(name: String?, url: String?): Boolean {
        val u = url.orEmpty().lowercase(); val n = name.orEmpty().lowercase()
        return "creativecommons.org" in u || "public domain" in n || n.startsWith("cc ") || n.startsWith("cc0") || "creative commons" in n || "attribution" in n
    }

    suspend fun archiveQuery(query: String, popular: Boolean = true): List<ArchiveItem> = withContext(Dispatchers.IO) {
        val url = "https://archive.org/advancedsearch.php?q=${Util.enc(query)}" +
            listOf("identifier", "title", "creator", "licenseurl", "subject").joinToString("") { "&fl%5B%5D=$it" } + "&rows=40&output=json" + (if (popular) "&sort%5B%5D=${Util.enc("downloads desc")}" else "")
        val body = Http.get(url, 20000) ?: return@withContext emptyList()
        try {
            val docs = JSONObject(body).getJSONObject("response").getJSONArray("docs")
            (0 until docs.length()).mapNotNull { i ->
                val d = docs.getJSONObject(i)
                val id = d.optString("identifier").takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val title = str(d.opt("title")).ifBlank { id }
                if (ContentFilter.hides(title, str(d.opt("creator")), str(d.opt("subject")))) return@mapNotNull null
                val low = title.lowercase()
                if (title.length < 3 || listOf("test", "untitled", "new recording", "asdf").any { low == it || low.startsWith("$it ") }) return@mapNotNull null
                ArchiveItem(id, title, str(d.opt("creator")), d.optString("licenseurl").ifBlank { null })
            }
        } catch (_: Exception) { emptyList() }
    }

    /** MP3 files of an item (high-quality MP3 preferred over the 64 kb copies). */
    suspend fun archiveFiles(item: ArchiveItem): List<Item> = withContext(Dispatchers.IO) {
        val body = Http.get("https://archive.org/metadata/${item.id}", 20000) ?: return@withContext emptyList()
        try {
            val o = JSONObject(body)
            val files = o.optJSONArray("files") ?: return@withContext emptyList()
            val lic = o.optJSONObject("metadata")?.optString("licenseurl")?.ifBlank { null } ?: item.licenseUrl
            val all = (0 until files.length()).map { files.getJSONObject(it) }.filter { it.optString("format").contains("MP3") }
            val good = all.filter { !it.optString("name").contains("_64kb") }.ifEmpty { all }
            good.map { f ->
                val name = f.optString("name")
                val path = name.split("/").joinToString("/") { Util.enc(it).replace("+", "%20") }
                val title = f.optString("title").ifBlank { name.substringAfterLast('/').substringBeforeLast('.') }
                val artist = f.optString("creator").ifBlank { f.optString("artist") }.ifBlank { item.creator }
                Item(streamTrack(Source.Archive, item.id + "/" + name, title, artist, item.title,
                    "https://archive.org/download/${item.id}/$path", parseLength(f.optString("length")), item.art),
                    licenseName(lic) ?: "No licence listed, see the item page", lic, item.page)
            }
        } catch (_: Exception) { emptyList() }
    }

    private fun parseLength(s: String): Long {
        if (s.isBlank()) return 0
        return if (s.contains(":")) s.split(":").fold(0.0) { a, p -> a * 60 + (p.toDoubleOrNull() ?: 0.0) }.times(1000).toLong()
        else ((s.toDoubleOrNull() ?: 0.0) * 1000).toLong()
    }

    // ---- ccMixter ----
    suspend fun ccmixter(search: String, tags: String): List<Item> = withContext(Dispatchers.IO) {
        var url = "https://ccmixter.org/api/query?f=json&limit=40"
        if (tags.isNotBlank()) url += "&tags=${Util.enc(tags)}"
        if (search.isNotBlank()) url += "&search=${Util.enc(search)}"
        if (tags.isBlank() && search.isBlank()) url += "&sort=rank"
        val body = Http.get(url, 20000) ?: return@withContext emptyList()
        try {
            val arr = JSONArray(body)
            (0 until arr.length()).mapNotNull { i ->
                val up = arr.getJSONObject(i)
                val files = up.optJSONArray("files") ?: JSONArray()
                val list = (0 until files.length()).map { files.getJSONObject(it) }
                val f = list.firstOrNull { it.optJSONObject("file_format_info")?.optString("default-ext") == "mp3" } ?: list.firstOrNull()
                val dl = f?.optString("download_url") ?: return@mapNotNull null
                if (!dl.lowercase().contains(".mp3")) return@mapNotNull null
                val artist = up.optString("user_real_name").ifBlank { up.optString("user_name") }
                val title = up.optString("upload_name").ifBlank { "Untitled" }
                if (ContentFilter.hides(title, artist, up.optString("upload_tags"))) return@mapNotNull null
                Item(streamTrack(Source.CcMixter, up.optString("upload_id").ifBlank { dl }, title, artist, "ccMixter", dl, 0, null),
                    up.optString("license_name").ifBlank { null }, up.optString("license_url").ifBlank { null },
                    up.optString("file_page_url").ifBlank { null })
            }
        } catch (_: Exception) { emptyList() }
    }

    // ---- LibriVox ----
    suspend fun librivox(title: String): List<Book> = withContext(Dispatchers.IO) {
        val body = Http.get("https://librivox.org/api/feed/audiobooks?format=json&limit=30&title=${Util.enc("^$title")}", 20000)
            ?: return@withContext emptyList()
        try {
            val books = JSONObject(body).optJSONArray("books") ?: return@withContext emptyList()
            (0 until books.length()).mapNotNull { i ->
                val b = books.getJSONObject(i)
                val rss = b.optString("url_rss").ifBlank { return@mapNotNull null }
                if (ContentFilter.hides(b.optString("title"))) return@mapNotNull null
                val authors = b.optJSONArray("authors")?.let { a ->
                    (0 until a.length()).joinToString(", ") { val x = a.getJSONObject(it); "${x.optString("first_name")} ${x.optString("last_name")}".trim() }
                } ?: ""
                val zip = b.optString("url_zip_file")
                val art = Regex("archive\\.org/compress/([^/]+)").find(zip)?.groupValues?.get(1)?.let { "https://archive.org/services/img/$it" }
                Book(b.optString("id"), b.optString("title").ifBlank { "Untitled" }, authors, rss,
                    b.optString("url_librivox").ifBlank { null }, b.optString("totaltime"), art,
                    description = AskText.plain(b.optString("description")).take(1200))
            }
        } catch (_: Exception) { emptyList() }
    }

    suspend fun chapters(b: Book): List<Item> = withContext(Dispatchers.IO) {
        val xml = Http.get(b.rss, 20000) ?: return@withContext emptyList()
        val eps = try { Podcasts.parseRss(xml, b.art ?: "") } catch (_: Exception) { emptyList() }
        eps.mapIndexed { i, e ->
            Item(streamTrack(Source.LibriVox, "${b.id}-$i", e.title, b.author, b.title, e.audioUrl, e.durationMs, b.art ?: e.artUrl.ifBlank { null }),
                "Public Domain (LibriVox recording)", "https://librivox.org/pages/public-domain/", b.page)
        }
    }
}
