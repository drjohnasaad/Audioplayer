package com.audioscribe.app

import android.content.Context
import android.util.Log
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.StreamingCallback
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.coroutines.resume
import kotlin.math.ln

// "Ask this episode" (same design as the iPhone): transcript sources, keyword index, and the answer engine.
// Answers are made on the phone only: Gemini Nano through ML Kit GenAI Prompt API when the phone has it (AICore),
// otherwise the transcript-search fallback (closest moments with timestamps).

object AskText {
    fun plain(html: String): String {
        var s = html.replace(Regex("(?i)<br ?/?>|</p>|</li>"), "\n").replace(Regex("<[^>]+>"), "")
        listOf("&amp;" to "&", "&lt;" to "<", "&gt;" to ">", "&quot;" to "\"", "&#39;" to "'", "&nbsp;" to " ", "&#8217;" to "’").forEach { (a, b) -> s = s.replace(a, b) }
        return s.replace(Regex("[ \\t]+"), " ").replace(Regex("\\n\\s*\\n+"), "\n").trim()
    }
    fun isArabic(s: String) = Util.looksArabic(s)
    fun normalize(s: String): String = s.lowercase()
        .replace(Regex("[\\u064B-\\u0652\\u0640]"), "").replace(Regex("[أإآ]"), "ا").replace("ى", "ي").replace("ة", "ه")
        .replace(Regex("[^\\p{L}\\p{N}]+"), " ").trim()
    private val stop = setOf("the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "is", "are", "was", "were", "it", "that", "this", "what",
        "did", "do", "does", "they", "he", "she", "about", "say", "said", "with", "how", "why", "who", "when", "where", "you", "we", "i", "be",
        "at", "as", "by", "from", "his", "her", "their", "them", "there", "so", "but", "not", "have", "has",
        "في", "من", "على", "عن", "الى", "إلى", "ان", "أن", "ما", "ماذا", "هل", "هو", "هي", "قال", "قالوا", "اللي", "ده", "دي", "كان", "و", "يا", "لا", "مع")
    fun terms(s: String): List<String> = normalize(s).split(" ").filter { it.length > 1 && it !in stop }.map { w ->
        listOf("وال", "بال", "فال", "ال").firstOrNull { w.startsWith(it) && w.length > it.length + 2 }?.let { w.drop(it.length) } ?: w
    }
    val stampRx = Regex("\\[(?:(\\d{1,2}):)?(\\d{1,2}):(\\d{2})]")
    fun seconds(m: MatchResult): Long = (m.groupValues[1].toLongOrNull() ?: 0) * 3600 + m.groupValues[2].toLong() * 60 + m.groupValues[3].toLong()
    fun strip(s: String) = s.replace(stampRx, "").replace(Regex("[*#_`•]"), "")
    fun stamp(ms: Long) = "[" + Util.fmt(ms) + "]"
}

/** Feed details for episodes (title -> transcript link + notes), so Ask works on streamed and downloaded episodes. */
object EpisodeMeta {
    data class Info(val transcriptUrl: String, val type: String, val notes: String)
    private fun key(title: String) = "epm_" + Util.md5(Util.norm(title))
    fun save(e: Episode) {
        if (e.transcriptUrl.isBlank() && e.notes.isBlank()) return
        Prefs.putString(key(e.title), JSONObject().put("t", e.transcriptUrl).put("y", e.transcriptType).put("n", e.notes.take(4000)).toString())
    }
    fun find(t: Track): Info? = Prefs.getString(key(t.title))?.let {
        try { val o = JSONObject(it); Info(o.optString("t"), o.optString("y"), o.optString("n")) } catch (_: Exception) { null }
    }
}

data class AskLine(val startMs: Long, val text: String)   // startMs < 0 = untimed
data class AskTranscript(val lines: List<AskLine>, val source: String) {   // source: published, device, notes
    val timed get() = lines.any { it.startMs > 0 }
    val language get() = if (AskText.isArabic(lines.take(40).joinToString(" ") { it.text })) "ar" else "en"
}

object AskTranscripts {
    private fun file(key: String) = File(File(Dirs.app.filesDir, "ask").apply { mkdirs() }, Util.md5(key) + ".json")
    fun cached(key: String): AskTranscript? = try {
        val o = JSONObject(file(key).readText()); val a = o.getJSONArray("l")
        AskTranscript((0 until a.length()).map { val x = a.getJSONArray(it); AskLine(x.getLong(0), x.getString(1)) }, o.getString("s"))
    } catch (_: Exception) { null }
    fun store(key: String, t: AskTranscript) {
        val a = JSONArray(); t.lines.forEach { a.put(JSONArray().put(it.startMs).put(it.text)) }
        file(key).writeText(JSONObject().put("s", t.source).put("l", a).toString())
    }

    suspend fun fetchPublished(url: String, type: String): AskTranscript? = withContext(Dispatchers.IO) {
        val body = Http.get(url, 25000) ?: return@withContext null
        parse(body, type.ifBlank { url.substringAfterLast('.').lowercase() }).takeIf { it.size >= 3 }?.let { AskTranscript(it, "published") }
    }

    fun parse(body: String, type: String): List<AskLine> {
        val b = body.trim()
        if (type.contains("json") || b.startsWith("{")) try {
            val segs = JSONObject(b).getJSONArray("segments")
            return merge((0 until segs.length()).map { val s = segs.getJSONObject(it); AskLine(((s.optDouble("startTime", -1.0)) * 1000).toLong(), s.optString("body")) })
        } catch (_: Exception) { }
        if (type.contains("vtt") || type.contains("srt") || type.contains("subrip") || b.startsWith("WEBVTT") || Regex("\\d{2}:\\d{2}[:.,]\\d{2}.*-->").containsMatchIn(b)) {
            val out = ArrayList<AskLine>(); var start: Long? = null; val buf = ArrayList<String>()
            fun flush() { start?.let { if (buf.isNotEmpty()) out += AskLine(it, buf.joinToString(" ")) }; buf.clear(); start = null }
            for (raw in b.lines()) {
                val l = raw.trim()
                when {
                    "-->" in l -> { flush(); start = stamp(l.substringBefore("-->")) }
                    l.isEmpty() -> flush()
                    start != null && (l.toIntOrNull() == null || buf.isNotEmpty()) -> l.replace(Regex("<[^>]+>"), "").takeIf { it.isNotBlank() }?.let { buf += it }
                }
            }
            flush(); return merge(out)
        }
        val text = if (type.contains("html") || b.startsWith("<")) AskText.plain(b) else b
        return text.lines().map { it.trim() }.filter { it.isNotEmpty() }.map { AskLine(-1, it) }
    }

    private fun stamp(s: String): Long? {
        val p = s.trim().replace(",", ".").split(":").mapNotNull { it.toDoubleOrNull() }
        val sec = when (p.size) { 3 -> p[0] * 3600 + p[1] * 60 + p[2]; 2 -> p[0] * 60 + p[1]; 1 -> p[0]; else -> return null }
        return (sec * 1000).toLong()
    }

    fun merge(cues: List<AskLine>): List<AskLine> {
        val out = ArrayList<AskLine>(); var cur: AskLine? = null
        for (c in cues) {
            val t = c.text.trim(); if (t.isEmpty()) continue
            cur = cur?.let { AskLine(it.startMs, it.text + " " + t) } ?: AskLine(c.startMs, t)
            val x = cur!!
            if (x.text.length > 160 || (x.text.last() in ".?!؟" && x.text.length > 40)) { out += x; cur = null }
        }
        cur?.let { out += it }
        return out
    }

    fun fromNotes(notes: String): AskTranscript? =
        notes.lines().map { it.trim() }.filter { it.length > 2 }.takeIf { it.isNotEmpty() }?.let { l -> AskTranscript(l.map { AskLine(-1, it) }, "notes") }
}

data class AskPassage(val startMs: Long, val text: String, val index: Int)

class AskIndex(t: AskTranscript, chars: Int = 600) {
    val passages: List<AskPassage>
    val timed = t.timed
    private val termSets: List<Map<String, Int>>
    private val idf: Map<String, Double>
    init {
        val ps = ArrayList<AskPassage>(); val sb = StringBuilder(); var start = -1L
        for (l in t.lines) {
            if (sb.isEmpty()) start = l.startMs
            if (sb.isNotEmpty()) sb.append(' '); sb.append(l.text)
            if (sb.length >= chars) { ps += AskPassage(start, sb.toString(), ps.size); sb.setLength(0) }
        }
        if (sb.isNotEmpty()) ps += AskPassage(start, sb.toString(), ps.size)
        passages = ps
        termSets = ps.map { p -> AskText.terms(p.text).groupingBy { it }.eachCount() }
        val df = HashMap<String, Int>(); termSets.forEach { s -> s.keys.forEach { df[it] = (df[it] ?: 0) + 1 } }
        val n = maxOf(ps.size, 1).toDouble()
        idf = df.mapValues { ln(n / it.value) + 1 }
    }

    fun search(q: String, limit: Int = 6): List<AskPassage> {
        val qs = AskText.terms(q).toSet(); if (qs.isEmpty()) return emptyList()
        return passages.mapIndexedNotNull { i, p ->
            var s = 0.0
            for (w in qs) {
                val c = termSets[i][w]
                if (c != null) s += (idf[w] ?: 1.0) * (1 + ln(c.toDouble()))
                else if (w.length >= 4 && termSets[i].keys.any { it.startsWith(w) || (w.startsWith(it) && it.length >= 4) }) s += (idf[w] ?: 1.0) * 0.5
            }
            if (s > 0) p to s else null
        }.sortedByDescending { it.second }.take(limit).map { it.first }
    }

    fun recent(beforeMs: Long, maxChars: Int): List<AskPassage> {
        if (!timed) return emptyList()
        val out = ArrayList<AskPassage>(); var n = 0
        for (p in passages.reversed()) if (p.startMs in 0..beforeMs) { if (n + p.text.length > maxChars) break; out.add(0, p); n += p.text.length }
        return out
    }

    fun keyPoints(count: Int = 6): List<AskPassage> {
        if (passages.isEmpty()) return emptyList()
        val global = HashMap<String, Double>()
        termSets.forEach { s -> s.forEach { (k, c) -> global[k] = (global[k] ?: 0.0) + c * (idf[k] ?: 1.0) } }
        fun score(i: Int): Double { val s = termSets[i]; return s.entries.sumOf { global[it.key] ?: 0.0 } / maxOf(s.values.sum(), 1) }
        val sections = minOf(count, passages.size)
        return (0 until sections).mapNotNull { k ->
            val lo = k * passages.size / sections; val hi = maxOf(lo + 1, (k + 1) * passages.size / sections)
            (lo until hi).maxByOrNull { score(it) }?.let { passages[it] }
        }
    }
}

/** Gemini Nano (ML Kit GenAI Prompt API, AICore). Checked at runtime; most phones don't have it. */
object AskLlm {
    data class Status(val available: Boolean, val message: String)
    private var model: GenerativeModel? = null
    @Volatile var status = Status(false, "Checking for Gemini Nano…"); private set

    suspend fun check(): Status {
        val s = try {
            val m = model ?: Generation.getClient().also { model = it }
            when (m.checkStatus()) {
                FeatureStatus.AVAILABLE -> Status(true, "")
                FeatureStatus.DOWNLOADABLE, FeatureStatus.DOWNLOADING -> {
                    try { m.download().collect { } } catch (e: Exception) { Log.w("Melodia", "Nano download", e) }
                    if (m.checkStatus() == FeatureStatus.AVAILABLE) Status(true, "")
                    else Status(false, "Gemini Nano is still downloading on this phone. Until then Ask searches the transcript.")
                }
                else -> Status(false, "Ask needs a phone with Gemini Nano (for example Pixel 9 or Galaxy S25 or newer).")
            }
        } catch (e: Throwable) {
            Log.w("Melodia", "Gemini Nano unavailable", e)
            Status(false, "Ask needs a phone with Gemini Nano (for example Pixel 9 or Galaxy S25 or newer).")
        }
        status = s
        return s
    }

    /** Streams one answer; onText gets the whole text so far. Throws when the prompt is too long. */
    suspend fun generate(prompt: String, onText: (String) -> Unit): String {
        val m = model ?: throw IllegalStateException("no model")
        val sb = StringBuilder()
        val r = m.generateContent(prompt, object : StreamingCallback {
            override fun onNewText(text: String) { sb.append(text); onText(sb.toString()) }
        })
        return r.candidates.firstOrNull()?.text ?: sb.toString()
    }
    suspend fun tokenLimit(): Int = try { model?.getTokenLimit() ?: 4000 } catch (_: Exception) { 4000 }
}

/** ML Kit translation for one piece of text (Arabic <-> English). */
object AskTranslate {
    suspend fun text(s: String, from: String, to: String): String? = withContext(Dispatchers.IO) {
        if (s.isBlank()) return@withContext s
        val src = if (from == "ar") TranslateLanguage.ARABIC else TranslateLanguage.ENGLISH
        val dst = if (to == "ar") TranslateLanguage.ARABIC else TranslateLanguage.ENGLISH
        val tr = Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(src).setTargetLanguage(dst).build())
        try {
            val ok = suspendCancellableCoroutine<Boolean> { c -> tr.downloadModelIfNeeded().addOnSuccessListener { c.resume(true) }.addOnFailureListener { c.resume(false) } }
            if (!ok) return@withContext null
            suspendCancellableCoroutine<String?> { c -> tr.translate(s).addOnSuccessListener { c.resume(it) }.addOnFailureListener { c.resume(null) } }
        } finally { tr.close() }
    }
}

data class AskTurn(val question: String, val answer: String, val done: Boolean = false)

class AskBrain(val transcript: AskTranscript, private val title: String) {
    val index = AskIndex(transcript)
    enum class Kind { Question, Summary, KeyPoints }

    companion object {
        fun kind(q: String): Kind {
            val l = q.lowercase()
            return when {
                l.startsWith("summar") || "لخص" in l || "لخّص" in l || "ملخص" in l -> Kind.Summary
                l.startsWith("key points") || "main points" in l || "أهم النقاط" in l || "النقاط الرئيسية" in l -> Kind.KeyPoints
                else -> Kind.Question
            }
        }
    }

    /** Gemini Nano officially takes English, so Arabic questions and transcripts are translated with ML Kit. */
    suspend fun answer(question: String, history: List<AskTurn>, positionMs: Long?, status: (String?) -> Unit, onText: (String) -> Unit): String {
        val arabic = AskText.isArabic(question)
        val k = kind(question)
        val srcAr = transcript.language == "ar"
        if (!AskLlm.status.available) {
            var q = question
            if (k == Kind.Question && arabic != srcAr) { status("Translating…"); q = AskTranslate.text(question, if (arabic) "ar" else "en", if (arabic) "en" else "ar") ?: question; status(null) }
            return fallback(q, k, arabic)
        }
        return try {
            val q = if (arabic) { status("Translating…"); AskTranslate.text(question, "ar", "en") ?: question } else question
            val english = when (k) {
                Kind.Question -> ask(q, if (srcAr) (AskTranslate.text(q, "en", "ar") ?: question) else q, history, positionMs, srcAr, status) { if (!arabic) onText(it) }
                else -> summarize(k == Kind.KeyPoints, srcAr, status) { if (!arabic) onText(it) }
            }
            status(null)
            if (arabic) {
                status("Translating the answer…")
                val ar = translateKeepingStamps(english); status(null); onText(ar); ar
            } else english
        } catch (e: Exception) {
            Log.w("Melodia", "Ask failed, using search", e); status(null); fallback(question, k, arabic)
        }
    }

    private suspend fun translateKeepingStamps(en: String): String = en.lines().map { line ->
        val stamps = AskText.stampRx.findAll(line).joinToString(" ") { it.value }
        val body = AskText.strip(line).trim()
        if (body.isEmpty()) stamps else (if (stamps.isEmpty()) "" else "$stamps ") + (AskTranslate.text(body, "en", "ar") ?: body)
    }.joinToString("\n")

    private suspend fun excerpt(p: AskPassage, translate: Boolean): String =
        (if (index.timed && p.startMs >= 0) AskText.stamp(p.startMs) + " " else "") + (if (translate) AskTranslate.text(p.text, "ar", "en") ?: p.text else p.text)

    private suspend fun budget(): Int = (AskLlm.tokenLimit() * 2.2).toInt().coerceIn(2400, 6000)   // ~chars of English that fit with room to answer

    private suspend fun ask(q: String, searchQ: String, history: List<AskTurn>, positionMs: Long?, translate: Boolean, status: (String?) -> Unit, onText: (String) -> Unit): String {
        var budget = budget()
        repeat(2) {
            status("Reading the transcript…")
            val chosen = LinkedHashSet<AskPassage>(); var used = 0
            positionMs?.let { pos -> index.recent(pos, budget / 3).forEach { chosen += it; used += it.text.length } }
            for (p in index.search(searchQ, 8)) { if (p in chosen) continue; if (used + p.text.length > budget) break; chosen += p; used += p.text.length }
            if (chosen.isEmpty()) for (p in index.passages) { if (used + p.text.length > budget) break; chosen += p; used += p.text.length }
            val parts = chosen.sortedBy { it.index }.map { excerpt(it, translate) }
            val hist = history.takeLast(2).joinToString("\n") { "Q: ${it.question.take(200)}\nA: ${AskText.strip(it.answer).take(300)}" }
            val where = positionMs?.let { "The listener is at ${Util.fmt(it)} in the episode; excerpts after that haven't been heard yet. " } ?: ""
            val prompt = "You answer questions about the podcast episode \"$title\" using only the transcript excerpts below. " +
                "If they don't contain the answer, say you couldn't find it in the episode. Be brief: 2 to 5 sentences in English. " +
                "After each fact, cite the excerpt's time in square brackets exactly as written, like [12:30]. $where\n\n" +
                (if (hist.isBlank()) "" else "Earlier in this conversation:\n$hist\n\n") +
                "Transcript excerpts:\n${parts.joinToString("\n")}\n\nQuestion: $q\nAnswer:"
            status("Thinking…")
            try { return AskLlm.generate(prompt, onText) } catch (e: Exception) {
                if (budget <= 1500) throw e
                budget /= 2
            }
        }
        throw IllegalStateException("prompt too long")
    }

    private suspend fun summarize(points: Boolean, translate: Boolean, status: (String?) -> Unit, onText: (String) -> Unit): String {
        val per = budget()
        val sections = ArrayList<List<AskPassage>>(); var cur = ArrayList<AskPassage>(); var n = 0
        for (p in index.passages) { if (n + p.text.length > per && cur.isNotEmpty()) { sections += cur; cur = ArrayList(); n = 0 }; cur += p; n += p.text.length }
        if (cur.isNotEmpty()) sections += cur
        val use = if (sections.size > 8) { val keys = index.keyPoints(24); (0 until 8).map { k ->
            val lo = k * index.passages.size / 8; val hi = (k + 1) * index.passages.size / 8
            keys.filter { it.index in lo until hi }.ifEmpty { index.passages.subList(lo, minOf(hi, lo + 3)) } } } else sections
        val notes = ArrayList<String>()
        if (use.size == 1) use[0].forEach { notes += excerpt(it, translate) }
        else use.forEachIndexed { i, sec ->
            status("Reading part ${i + 1} of ${use.size}…")
            val first = sec.firstOrNull()?.takeIf { index.timed && it.startMs >= 0 }?.let { AskText.stamp(it.startMs) } ?: ""
            notes += AskLlm.generate("Summarize this part of a podcast transcript in 2 short sentences of plain English. Start with $first if given.\n\n" +
                sec.map { excerpt(it, translate) }.joinToString("\n")) { }
        }
        status("Writing…")
        val ask = if (points) "List the 5 to 7 key points of the episode as short lines starting with \"• \". Put the time in square brackets like [12:30] at the start of a line when the notes give one."
                  else "Write a summary of the whole episode in one short paragraph (4 to 6 sentences), then a line \"Topics:\" with 3 to 6 topics. Keep time stamps like [12:30] where useful."
        return AskLlm.generate("You summarize the podcast episode \"$title\" from notes taken while listening. Use only the notes. Answer in English.\n\nNotes:\n${notes.joinToString("\n")}\n\n$ask", onText)
    }

    fun fallback(q: String, k: Kind, arabic: Boolean): String {
        fun line(p: AskPassage) = (if (index.timed && p.startMs >= 0) AskText.stamp(p.startMs) + " " else "• ") + (if (p.text.length > 260) p.text.take(260) + "…" else p.text)
        return when (k) {
            Kind.Question -> {
                val hits = index.search(q, 4)
                if (hits.isEmpty()) (if (arabic) "ملقيتش الكلام ده في نص الحلقة. جرّب كلمة تانية." else "I couldn't find that in the transcript. Try another word.")
                else (if (arabic) "أقرب المواضع في النص:\n" else "Closest moments in the transcript:\n") + hits.joinToString("\n") { line(it) }
            }
            else -> {
                val pts = index.keyPoints(if (k == Kind.Summary) 5 else 7)
                if (pts.isEmpty()) (if (arabic) "مفيش نص للحلقة لسه." else "There's no transcript text yet.")
                else (if (arabic) "أهم اللحظات في الحلقة (مختارة من النص نفسه):\n" else "Key moments, picked from the transcript itself:\n") + pts.joinToString("\n") { line(it) }
            }
        }
    }
}
