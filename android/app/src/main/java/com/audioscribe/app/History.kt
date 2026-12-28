package com.audioscribe.app

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONObject
import java.io.File

/**
 * Listening history, persisted as JSON in app storage:
 * last-played time per song, saved playback position per song (resume), and the last song (restored on launch).
 */
object History {
    data class Entry(val posMs: Long, val durMs: Long, val lastPlayed: Long)

    private val _state = MutableStateFlow<Map<String, Entry>>(emptyMap())
    val state: StateFlow<Map<String, Entry>> = _state
    private var lastTrack: Track? = null
    private val file get() = File(Dirs.app.filesDir, "history.json")
    private var loaded = false

    fun load() {
        if (loaded) return; loaded = true
        try {
            val j = JSONObject(file.readText())
            val e = j.optJSONObject("entries") ?: JSONObject()
            _state.value = e.keys().asSequence().associateWith { k ->
                val o = e.getJSONObject(k); Entry(o.optLong("p"), o.optLong("d"), o.optLong("t"))
            }
            j.optJSONObject("last")?.let { o ->
                lastTrack = Track(o.getString("id"), o.getString("uri"), o.optString("title"), o.optString("artist"), o.optString("album"),
                    o.optLong("dur"), o.optBoolean("local", true), o.optString("art").ifBlank { null }, o.optString("path"),
                    mime = o.optString("mime").ifBlank { null })
            }
        } catch (_: Exception) { }
    }

    private fun persist() {
        try {
            val e = JSONObject()
            _state.value.forEach { (k, v) -> e.put(k, JSONObject().put("p", v.posMs).put("d", v.durMs).put("t", v.lastPlayed)) }
            val j = JSONObject().put("entries", e)
            lastTrack?.let { t ->
                j.put("last", JSONObject().put("id", t.id).put("uri", t.uri).put("title", t.title).put("artist", t.artist)
                    .put("album", t.album).put("dur", t.durationMs).put("local", t.isLocal).put("art", t.artUrl ?: "").put("path", t.path).put("mime", t.mime ?: ""))
            }
            val tmp = File(file.path + ".tmp"); tmp.writeText(j.toString()); tmp.renameTo(file)
        } catch (_: Exception) { }
    }

    /** A song started playing: stamp its last-played time and remember it as the last song. */
    fun touch(t: Track) {
        val old = _state.value[t.id]
        _state.value = _state.value + (t.id to Entry(old?.posMs ?: 0, old?.durMs ?: t.durationMs, System.currentTimeMillis()))
        lastTrack = t
        trim(); persist()
    }

    /** Saves the current position (called every few seconds while playing and on pause/stop). */
    fun savePosition(t: Track, posMs: Long, durMs: Long) {
        if (t.isLive) { lastTrack = t; return }   // live radio has no position to resume
        val old = _state.value[t.id]
        _state.value = _state.value + (t.id to Entry(posMs, if (durMs > 0) durMs else t.durationMs, old?.lastPlayed ?: System.currentTimeMillis()))
        lastTrack = t
        persist()
        PodcastStore.noteProgress(t, posMs, if (durMs > 0) durMs else t.durationMs)   // near the end = played
    }

    fun finished(id: String) {
        PodcastStore.finished(id)
        val old = _state.value[id] ?: return
        _state.value = _state.value + (id to old.copy(posMs = 0)); persist()
    }

    /** Where to continue from: only if more than 10 s in and more than 10 s before the end. */
    fun resumePosition(t: Track): Long {
        if (t.isLive) return 0
        val e = _state.value[t.id] ?: return 0
        val dur = if (e.durMs > 0) e.durMs else t.durationMs
        return if (e.posMs > 10_000 && (dur <= 0 || e.posMs < dur - 10_000)) e.posMs else 0
    }

    /** 0 when not partly played, else fraction played. */
    fun partial(e: Entry?): Float {
        if (e == null || e.durMs <= 0) return 0f
        return if (e.posMs > 10_000 && e.posMs < e.durMs - 10_000) (e.posMs.toFloat() / e.durMs).coerceIn(0f, 1f) else 0f
    }

    fun last(): Track? = lastTrack

    /** Recently played, newest first, resolved against the library (or the saved last song for streamed items). */
    fun recent(limit: Int = 50): List<Pair<Track, Long>> =
        _state.value.entries.filter { it.value.lastPlayed > 0 }.sortedByDescending { it.value.lastPlayed }
            .mapNotNull { (id, e) -> (Library.byId(id) ?: lastTrack?.takeIf { it.id == id })?.let { it to e.lastPlayed } }
            .take(limit)

    fun clear() { _state.value = emptyMap(); lastTrack = null; persist() }

    private fun trim() {
        if (_state.value.size <= 600) return
        _state.value = _state.value.entries.sortedByDescending { it.value.lastPlayed }.take(500).associate { it.key to it.value }
    }
}
