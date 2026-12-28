package com.audioscribe.app

import android.util.Log

import com.google.android.gms.tasks.Task
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.languageid.LanguageIdentificationOptions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.abs

data class LWord(val startMs: Long, val endMs: Long, val text: String)
data class LLine(val startMs: Long, val endMs: Long, val text: String, val words: List<LWord>, val arabic: Boolean)
data class LyricsDoc(val lines: List<LLine>, val wordTimed: Boolean)

/** Time-synced lyrics from LRCLIB (free, no key). Word timing from "lyricsfile" when present, else LRC lines. */
object Lyrics {
    private fun file(t: Track) = File(Dirs.lyrics, "${t.key}.json")
    private fun missFile(t: Track) = File(Dirs.lyrics, "${t.key}.none")

    fun cached(t: Track): LyricsDoc? = try {
        val f = file(t); if (f.exists()) fromJson(JSONObject(f.readText())) else null
    } catch (_: Exception) { null }

    suspend fun find(t: Track, force: Boolean = false): LyricsDoc? = withContext(Dispatchers.IO) {
        if (!force) cached(t)?.let { return@withContext it }
        if (Offline.on) return@withContext null   // offline: saved lyrics only
        val miss = missFile(t)
        if (!force && miss.exists() && System.currentTimeMillis() - miss.lastModified() < 3L * 86400_000) return@withContext null

        // Guesses: the track's own artist/title plus clip-style variants ("Artist - Title (Official Clip) / عربي - عنوان").
        val guesses = LinkedHashSet<Pair<String, String>>()
        guesses += t.artist to t.title
        val own = splitClipTitle(t.title, t.artist)
        for (ti in own.first) for (ar in own.second.ifEmpty { listOf("") }) guesses += ar to ti
        own.first.forEach { guesses += "" to it }
        val gs = guesses.filter { it.second.isNotBlank() }.take(6)

        // Gather candidates from several searches: structured, free text "artist title", title only.
        val items = ArrayList<JSONObject>(); val seen = HashSet<String>()
        var networkOk = false
        fun add(url: String) {
            val body = Http.get(url) ?: return
            networkOk = true
            val arr = try { JSONArray(body) } catch (_: Exception) { return }
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val k = "${o.optString("trackName")}|${o.optString("artistName")}|${o.optDouble("duration", 0.0)}|${o.optString("syncedLyrics").length}"
                if (seen.add(k)) items += o
            }
        }
        val base = "https://lrclib.net/api/search?"
        for ((ar, ti) in gs.take(3)) {
            if (ar.isNotBlank()) add(base + "track_name=${Util.enc(ti)}&artist_name=${Util.enc(ar)}")
            add(base + "q=" + Util.enc(listOf(ar, ti).filter { it.isNotBlank() }.joinToString(" ")))
            if (items.size < 5) add(base + "q=" + Util.enc(ti))
        }

        // Score every candidate against every guess; names may be in Arabic or Latin script.
        data class Scored(val o: JSONObject, val score: Double, val synced: Boolean)
        val durS = t.durationMs / 1000.0
        val scored = items.filter { !it.optBoolean("instrumental") }.map { o ->
            val names = splitClipTitle(o.optString("trackName"), o.optString("artistName"))
            var best = 0.0
            for ((ar, ti) in gs) {
                val ts = names.first.maxOfOrNull { nameMatch(ti, it) } ?: 0.0
                val ars = if (ar.isBlank()) 0.7 else (names.second.maxOfOrNull { nameMatch(ar, it) } ?: 0.0)
                var sc = ts * 0.7 + ars * 0.3
                if (ts < 0.55) sc = minOf(sc, 0.3)
                best = maxOf(best, sc)
            }
            val sl = o.optString("syncedLyrics"); val lf = o.optString("lyricsfile")
            val synced = (sl.isNotBlank() && sl != "null") || lf.contains("start_ms")
            var score = best
            val d = o.optDouble("duration", -1.0)
            if (d > 0 && durS > 0) {
                val diff = abs(d - durS)
                if (synced && diff > 8) score -= 0.5          // timings would be off
                else if (diff <= 3) score += 0.15
                else if (diff > 30) score -= 0.1
            }
            if (synced) score += 0.1
            Scored(o, score, synced)
        }.sortedByDescending { it.score }

        fun accept(doc: LyricsDoc?): LyricsDoc? {
            if (doc == null || doc.lines.isEmpty()) return null
            file(t).writeText(toJson(doc).toString()); miss.delete(); Library.noteLyrics(t, doc)
            return doc
        }
        for (c in scored) {
            if (c.score < 0.6) break
            if (!c.synced) continue
            val d = c.o.optDouble("duration", -1.0)
            if (d > 0 && durS > 0 && abs(d - durS) > 8) continue    // never use synced lyrics more than 8 s off
            val lf = c.o.optString("lyricsfile").takeIf { it.isNotBlank() && it != "null" }
            val sl = c.o.optString("syncedLyrics").takeIf { it.isNotBlank() && it != "null" }
            accept(lf?.let { parseLyricsFile(it, t.durationMs) } ?: sl?.let { parseLRC(it, t.durationMs) })?.let { return@withContext it }
        }
        // No timed lyrics: use plain lyrics paced across the song.
        for (c in scored) {
            if (c.score < 0.65) break
            val pl = c.o.optString("plainLyrics").takeIf { it.isNotBlank() && it != "null" } ?: continue
            accept(pacePlain(pl, t.durationMs))?.let { return@withContext it }
        }
        if (networkOk) miss.writeText("")
        null
    }

    /** "Elissa - Aa Bali Habibi (Official Clip) / إليسا - ع بالي حبيبي" -> titles [Aa Bali Habibi, ع بالي حبيبي, ...], artists [Elissa, إليسا] */
    fun splitClipTitle(name: String, artist: String): Pair<List<String>, List<String>> {
        val titles = ArrayList<String>(); val artists = arrayListOf(artist)
        for (part in name.split(" / ")) {
            val p = TitleCleaner.clean(part.replace(Regex("(?i)\\s*[\\[(]official[^\\])]*[\\])]|\\s*[\\[(](clip|video clip|lyrics?)[\\])]"), ""))
            val bits = p.split(" - ")
            if (bits.size >= 2) { artists += bits[0].trim(); titles += bits.drop(1).joinToString(" - ").trim() }
            titles += p
        }
        return titles.filter { it.isNotBlank() }.distinct() to artists.filter { it.isNotBlank() }.distinct()
    }

    /** Compares names across scripts: direct similarity, or Arabic/Latin consonant skeletons. */
    fun nameMatch(a: String, b: String): Double {
        val direct = maxOf(Util.similarity(a, b), Util.similarity(b, a))
        val sa = skeleton(a); val sb = skeleton(b)
        if (sa.length < 2 || sb.length < 2) return direct
        return maxOf(direct, levenshteinRatio(sa, sb) * 0.95)
    }

    private val skelMap = mapOf(
        'ا' to "", 'أ' to "", 'إ' to "", 'آ' to "", 'ء' to "", 'ئ' to "", 'ؤ' to "w", 'ى' to "", 'ة' to "",
        'ب' to "b", 'ت' to "t", 'ث' to "t", 'ج' to "g", 'ح' to "h", 'خ' to "k", 'د' to "d", 'ذ' to "d", 'ر' to "r", 'ز' to "z",
        'س' to "s", 'ش' to "s", 'ص' to "s", 'ض' to "d", 'ط' to "t", 'ظ' to "z", 'ع' to "", 'غ' to "g", 'ف' to "f", 'ق' to "k",
        'ك' to "k", 'ل' to "l", 'م' to "m", 'ن' to "n", 'ه' to "h", 'و' to "w", 'ي' to "y")

    fun skeleton(s: String): String {
        val sb = StringBuilder()
        for (ch in s.lowercase()) {
            val mapped = skelMap[ch]
            if (mapped != null) { sb.append(mapped); continue }
            when (ch) {
                'a', 'e', 'i', 'o', 'u', '\'', '`', '3', '2', '7' -> {}      // vowels and Arabizi ain/hamza/ha
                'j' -> sb.append('g'); 'q', 'c' -> sb.append('k'); 'v' -> sb.append('f'); 'p' -> sb.append('b'); 'x' -> sb.append("ks")
                else -> if (ch in 'a'..'z') sb.append(ch)
            }
        }
        // drop "h" after consonants (Sh, Kh, Th, Dh), drop w/y, collapse doubles (Tamally -> tml)
        val out = sb.toString().replace(Regex("([sktdg])h"), "$1").replace("w", "").replace("y", "")
        val res = StringBuilder()
        for (ch in out) if (res.isEmpty() || res.last() != ch) res.append(ch)
        return res.toString()
    }

    fun levenshteinRatio(a: String, b: String): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        var prev = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            val cur = IntArray(b.length + 1); cur[0] = i
            for (j in 1..b.length) cur[j] = minOf(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
            prev = cur
        }
        return 1 - prev[b.length].toDouble() / maxOf(a.length, b.length)
    }

    /** Plain (untimed) lyrics, spread across the song by line length. */
    fun pacePlain(text: String, durationMs: Long): LyricsDoc? {
        val ls = text.lines().map { it.trim() }.filter { it.isNotEmpty() }
        if (ls.size < 3 || durationMs < 30_000) return null
        val start = (durationMs * 0.07).toLong(); val end = (durationMs * 0.95).toLong()
        val total = ls.sumOf { it.length + 6 }.toDouble()
        var t = start
        val q = ls.map { l -> val d = ((end - start) * (l.length + 6) / total).toLong(); val x = Quad(t, t + d, l, null); t += d; x }
        return build(q, false)
    }

    // ---- LRC: "[01:23.45] text" ----
    fun parseLRC(s: String, durationMs: Long): LyricsDoc? {
        val rx = Regex("\\[(\\d+):(\\d+(?:\\.\\d+)?)]")
        val timed = ArrayList<Pair<Long, String>>()
        for (raw in s.lines()) {
            val ms = rx.findAll(raw).toList()
            if (ms.isEmpty()) continue
            val text = raw.substring(ms.last().range.last + 1).trim()
            for (m in ms) {
                val t = ((m.groupValues[1].toDouble() * 60 + m.groupValues[2].toDouble()) * 1000).toLong()
                timed += t to text
            }
        }
        timed.sortBy { it.first }
        val lines = ArrayList<Triple<Long, Long, String>>()
        timed.forEachIndexed { i, (st, text) ->
            if (text.isBlank()) return@forEachIndexed
            val end = if (i + 1 < timed.size) timed[i + 1].first else if (durationMs > st) minOf(durationMs, st + 8000) else st + 5000
            lines += Triple(st, end, text)
        }
        return build(lines.map { Quad(it.first, it.second, it.third, null) }, false)
    }

    // ---- lrclib "lyricsfile": YAML-like with optional word timing ----
    fun parseLyricsFile(s: String, durationMs: Long): LyricsDoc? {
        val out = ArrayList<Quad>()
        var lineText: String? = null; var lineStart: Long? = null; var lineEnd: Long? = null
        val words = ArrayList<Pair<String, Long>>()
        var pendingWord: String? = null
        var inLines = false
        var anyWords = false
        fun flush() {
            val t = lineText; val st = lineStart
            if (t != null && st != null && t.isNotBlank()) {
                val end = lineEnd ?: (st + 4000)
                val ws = if (words.isNotEmpty()) words.mapIndexed { i, w ->
                    val next = if (i + 1 < words.size) words[i + 1].second else end
                    LWord(w.second, maxOf(next, w.second + 120), w.first.trim())
                }.filter { it.text.isNotEmpty() } else null
                if (!ws.isNullOrEmpty()) anyWords = true
                out += Quad(st, end, t, ws)
            }
            lineText = null; lineStart = null; lineEnd = null; words.clear(); pendingWord = null
        }
        for (raw in s.lines()) {
            if (raw.startsWith("lines:")) { inLines = true; continue }
            if (!inLines) continue
            val tr = raw.trim()
            val indent = raw.takeWhile { it == ' ' }.length
            when {
                raw.startsWith("- text:") -> { flush(); lineText = value(raw.substringAfter("- text:")) }
                indent >= 2 && tr.startsWith("- text:") -> pendingWord = value(tr.substringAfter("- text:"))
                tr.startsWith("start_ms:") -> {
                    val v = tr.substringAfter("start_ms:").trim().toDoubleOrNull()?.toLong() ?: 0
                    val pw = pendingWord
                    if (pw != null) { words += pw to v; pendingWord = null } else if (indent <= 2) lineStart = v
                }
                tr.startsWith("end_ms:") && indent <= 2 -> lineEnd = tr.substringAfter("end_ms:").trim().toDoubleOrNull()?.toLong()
                !raw.startsWith(" ") && !raw.startsWith("-") && tr.isNotEmpty() -> break
            }
        }
        flush()
        return build(out, anyWords)
    }

    private fun value(v0: String): String {
        var v = v0.trim()
        if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) v = v.substring(1, v.length - 1).replace("''", "'")
        else if (v.length >= 2 && v.startsWith("\"") && v.endsWith("\"")) v = v.substring(1, v.length - 1).replace("\\\"", "\"").replace("\\n", " ")
        return v
    }

    data class Quad(val start: Long, val end: Long, val text: String, val words: List<LWord>?)

    private fun build(lines: List<Quad>, wordTimed: Boolean): LyricsDoc? {
        if (lines.isEmpty()) return null
        val out = lines.map { q ->
            val ws = q.words?.takeIf { it.isNotEmpty() } ?: run {
                // spread the line's words over its time, weighted by word length
                val parts = q.text.split(" ").filter { it.isNotBlank() }
                val span = maxOf(minOf(q.end - q.start, 12000) - 200, 500)
                val total = parts.sumOf { it.length + 2 }.coerceAtLeast(1)
                var t = q.start
                parts.map { p -> val d = span * (p.length + 2) / total; val w = LWord(t, t + d, p); t += d; w }
            }
            LLine(q.start, maxOf(q.end, ws.lastOrNull()?.endMs ?: q.end), q.text, ws, Util.looksArabic(q.text))
        }
        return LyricsDoc(out, wordTimed)
    }

    private fun toJson(d: LyricsDoc) = JSONObject().put("wordTimed", d.wordTimed).put("lines", JSONArray().apply {
        d.lines.forEach { l ->
            put(JSONObject().put("s", l.startMs).put("e", l.endMs).put("t", l.text).put("w", JSONArray().apply {
                l.words.forEach { w -> put(JSONArray().put(w.startMs).put(w.endMs).put(w.text)) }
            }))
        }
    })

    private fun fromJson(j: JSONObject): LyricsDoc {
        val arr = j.getJSONArray("lines")
        val lines = (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i); val wa = o.getJSONArray("w")
            val ws = (0 until wa.length()).map { k -> val w = wa.getJSONArray(k); LWord(w.getLong(0), w.getLong(1), w.getString(2)) }
            LLine(o.getLong("s"), o.getLong("e"), o.getString("t"), ws, Util.looksArabic(o.getString("t")))
        }
        return LyricsDoc(lines, j.optBoolean("wordTimed"))
    }
}

/** Lyrics -> Arabic, line by line. Primary: Google ML Kit on-device (free, unlimited, offline after a one-time
 *  model download). Fallback: MyMemory web service, only if ML Kit fails. Cached per song. */
object Translator {
    private fun file(t: Track) = File(Dirs.lyrics, "${t.key}_ar.json")

    fun cached(t: Track): Map<Int, String> = try {
        val o = JSONObject(file(t).readText()); o.keys().asSequence().associate { it.toInt() to o.getString(it) }
    } catch (_: Exception) { emptyMap() }

    private suspend fun <T> Task<T>.await(): T = suspendCancellableCoroutine { c ->
        addOnSuccessListener { c.resume(it) }
        addOnFailureListener { c.resumeWithException(it) }
        addOnCanceledListener { c.cancel() }
    }

    /** Picks the ML Kit source language of the non-Arabic lines (language-id), default English. */
    private suspend fun sourceLanguage(doc: LyricsDoc): String {
        val sample = doc.lines.filter { !it.arabic && it.text.isNotBlank() }.joinToString(" ") { it.text }.take(1000)
        if (sample.isBlank()) return TranslateLanguage.ENGLISH
        return try {
            val id = LanguageIdentification.getClient(LanguageIdentificationOptions.Builder().setConfidenceThreshold(0.4f).build())
            val tag = try { id.identifyLanguage(sample).await() } finally { id.close() }
            if (tag == "und") TranslateLanguage.ENGLISH
            else TranslateLanguage.fromLanguageTag(tag)?.takeIf { it != TranslateLanguage.ARABIC } ?: TranslateLanguage.ENGLISH
        } catch (_: Exception) { TranslateLanguage.ENGLISH }
    }

    private fun save(t: Track, done: Map<Int, String>) {
        val o = JSONObject(); done.forEach { (k, v) -> o.put(k.toString(), v) }
        file(t).writeText(o.toString())
    }

    private fun todo(doc: LyricsDoc, done: Map<Int, String>) = doc.lines.withIndex().filter { (i, l) -> !done.containsKey(i) && l.text.isNotBlank() }

    /** Translates missing lines, both ways like the iPhone: Arabic lines -> English, other lines -> Arabic.
     *  Calls [progress] after each line so the UI fills in as it goes; [status] gets short status text (model download,
     *  fallback) or null when cleared. Returns an error message or null. */
    suspend fun translate(t: Track, doc: LyricsDoc, status: (String?) -> Unit = {}, progress: (Map<Int, String>) -> Unit): String? = withContext(Dispatchers.IO) {
        val done = cached(t).toMutableMap()
        if (todo(doc, done).isEmpty()) { withContext(Dispatchers.Main) { progress(done.toMap()) }; return@withContext null }
        val src = sourceLanguage(doc)
        val ok = try { translateMlKit(doc, src, done, status, progress) } catch (e: Exception) {
            Log.w("Melodia", "ML Kit translation failed, using MyMemory", e); false
        }
        if (ok) {
            withContext(Dispatchers.Main) { status(null) }
            save(t, done)
            withContext(Dispatchers.Main) { progress(done.toMap()) }
            return@withContext null
        }
        withContext(Dispatchers.Main) { status("Translating online…") }
        val err = translateMyMemory(t, doc, src, done, progress)
        withContext(Dispatchers.Main) { status(null) }
        err
    }

    /** Returns true if ML Kit handled every line (lines it leaves untouched are fine, e.g. names). */
    private suspend fun translateMlKit(doc: LyricsDoc, src: String, done: MutableMap<Int, String>, status: (String?) -> Unit,
                                       progress: (Map<Int, String>) -> Unit): Boolean {
        val lines = todo(doc, done)
        val needToAr = lines.any { !it.value.arabic }
        val needToEn = lines.any { it.value.arabic }
        val toAr = if (needToAr) Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(src).setTargetLanguage(TranslateLanguage.ARABIC).build()) else null
        val toEn = if (needToEn) Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(TranslateLanguage.ARABIC).setTargetLanguage(TranslateLanguage.ENGLISH).build()) else null
        try {
            val manager = RemoteModelManager.getInstance()
            val need = (if (needToAr) listOf(src, TranslateLanguage.ARABIC) else emptyList()) + (if (needToEn) listOf(TranslateLanguage.ARABIC) else emptyList())
            val missing = need.distinct().filter { it != TranslateLanguage.ENGLISH }
            val have = try { manager.getDownloadedModels(TranslateRemoteModel::class.java).await().map { it.language }.toSet() } catch (_: Exception) { emptySet() }
            if (!have.containsAll(missing)) withContext(Dispatchers.Main) { status("Downloading translator (one time, ~30 MB)…") }
            val any = DownloadConditions.Builder().build()   // any network, not Wi-Fi only
            toAr?.downloadModelIfNeeded(any)?.await()
            toEn?.downloadModelIfNeeded(any)?.await()
            withContext(Dispatchers.Main) { status("Translating…") }
            val memo = HashMap<String, String>()
            for ((i, line) in lines) {
                val tl = (if (line.arabic) toEn else toAr) ?: continue
                val tr = memo[line.text] ?: tl.translate(line.text).await().trim()
                if (tr.isNotBlank() && !tr.equals(line.text, true)) {
                    done[i] = tr; memo[line.text] = tr
                    withContext(Dispatchers.Main) { progress(done.toMap()) }
                }
            }
            return true
        } finally { toAr?.close(); toEn?.close() }
    }

    /** MyMemory request URL for one line ("ar|en" for Arabic lines, "<src>|ar" for the rest). */
    fun myMemoryUrl(text: String, arabic: Boolean, src: String, email: String): String {
        val pair = if (arabic) "ar|en" else "${src.ifBlank { "en" }}|ar"
        return "https://api.mymemory.translated.net/get?q=${Util.enc(text)}&langpair=${Util.enc(pair)}" +
            if (email.isNotEmpty()) "&de=${Util.enc(email)}" else ""
    }

    /** Parses a MyMemory answer: translated text, or null with [limit] = true when the daily quota is used up. */
    fun parseMyMemory(body: String, original: String): Pair<String?, Boolean> {
        if (body.contains("MYMEMORY WARNING", true)) return null to true
        return try {
            val o = JSONObject(body)
            val status = o.optInt("responseStatus", 200)
            val tr = o.optJSONObject("responseData")?.optString("translatedText")?.trim() ?: ""
            if (status != 200 || tr.isBlank() || tr.equals(original, true)) null to (status == 429)
            else decodeEntities(tr) to false   // it returns &#39; etc.
        } catch (_: Exception) { null to false }
    }

    fun decodeEntities(s: String): String = Regex("&(#\\d+|#x[0-9a-fA-F]+|amp|quot|apos|lt|gt|nbsp);").replace(s) { m ->
        when (val e = m.groupValues[1]) {
            "amp" -> "&"; "quot" -> "\""; "apos" -> "'"; "lt" -> "<"; "gt" -> ">"; "nbsp" -> " "
            else -> if (e.startsWith("#x")) e.drop(2).toInt(16).toChar().toString() else e.drop(1).toInt().toChar().toString()
        }
    }

    private suspend fun translateMyMemory(t: Track, doc: LyricsDoc, src: String, done: MutableMap<Int, String>, progress: (Map<Int, String>) -> Unit): String? {
        val email = Prefs.myMemoryEmail.trim()
        var error: String? = null
        val memo = HashMap<String, String>()
        for ((i, line) in todo(doc, done)) {
            val known = memo[line.text]
            if (known != null) { done[i] = known; continue }
            val body = Http.get(myMemoryUrl(line.text, line.arabic, src, email))
            if (body == null) { error = "Translation service unreachable. Check the connection."; break }
            val (tr, limit) = parseMyMemory(body, line.text)
            if (limit) { error = "MyMemory daily limit reached. Add your email in Settings for a higher limit."; break }
            if (tr != null) {
                done[i] = tr; memo[line.text] = tr
                withContext(Dispatchers.Main) { progress(done.toMap()) }
            }
        }
        save(t, done)
        withContext(Dispatchers.Main) { progress(done.toMap()) }
        return error
    }
}
