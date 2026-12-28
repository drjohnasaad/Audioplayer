package com.audioscribe.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.ClickableText
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.Locale
import kotlin.coroutines.resume

/** Which item the Ask screen is open for (shown over everything by AppRoot). */
object AskUi {
    val open = MutableStateFlow<Track?>(null)
    fun eligible(t: Track) = !t.isLive && (t.id.startsWith("ep:") || t.id.startsWith("fm:LibriVox") || EpisodeMeta.find(t) != null || t.durationMs > 15 * 60_000)
}

// ---- Speech to text (microphone) ----

class AskListener(private val ctx: Context) {
    private var rec: SpeechRecognizer? = null
    var onDevice = false; private set
    val partial = mutableStateOf("")
    val level = mutableFloatStateOf(0f)

    /** Listens until the speaker pauses; null when nobody spoke. Runs on the main thread. */
    suspend fun listen(locale: String, noSpeechMs: Long): String? = withContext(Dispatchers.Main) {
        stop()
        val canOnDevice = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx)
        if (Offline.on && !canOnDevice) return@withContext null
        if (!canOnDevice && !SpeechRecognizer.isRecognitionAvailable(ctx)) return@withContext null
        onDevice = canOnDevice
        val r = if (canOnDevice) SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx) else SpeechRecognizer.createSpeechRecognizer(ctx)
        rec = r
        partial.value = ""
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1400L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1400L)
        }
        val result = withTimeoutOrNull(noSpeechMs + 30_000) {
            suspendCancellableCoroutine<String?> { c ->
                var heard = false
                val watchdog = CoroutineScope(Dispatchers.Main).launch { delay(noSpeechMs); if (!heard && c.isActive) { r.cancel(); c.resume(null) } }
                r.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(p: Bundle?) {}
                    override fun onBeginningOfSpeech() { heard = true }
                    override fun onRmsChanged(v: Float) { level.floatValue = ((v + 2f) / 12f).coerceIn(0f, 1f) }
                    override fun onBufferReceived(b: ByteArray?) {}
                    override fun onEndOfSpeech() {}
                    override fun onError(e: Int) { watchdog.cancel(); if (c.isActive) c.resume(partial.value.ifBlank { null }) }
                    override fun onResults(b: Bundle?) {
                        watchdog.cancel()
                        val t = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                        if (c.isActive) c.resume(t?.ifBlank { null } ?: partial.value.ifBlank { null })
                    }
                    override fun onPartialResults(b: Bundle?) {
                        b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.let { if (it.isNotBlank()) { heard = true; partial.value = it } }
                    }
                    override fun onEvent(t: Int, p: Bundle?) {}
                })
                r.startListening(intent)
                c.invokeOnCancellation { watchdog.cancel(); try { r.cancel() } catch (_: Exception) { } }
            }
        }
        stop()
        result
    }

    fun stop() { try { rec?.cancel(); rec?.destroy() } catch (_: Exception) { }; rec = null; level.floatValue = 0f }
}

// ---- Text to speech (sentence by sentence while the answer is still coming) ----

class AskSpeaker(ctx: Context) {
    private var ready = false
    private var pending = 0
    private var spokenUpTo = 0
    private var waiters = ArrayList<CancellableContinuation<Unit>>()
    private val tts: TextToSpeech = TextToSpeech(ctx.applicationContext) { ready = it == TextToSpeech.SUCCESS }
    init {
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) { done() }
            @Deprecated("") override fun onError(id: String?) { done() }
        })
    }
    private fun done() { synchronized(this) { pending = maxOf(0, pending - 1); if (pending == 0) { val w = waiters; waiters = ArrayList(); w.forEach { if (it.isActive) it.resume(Unit) } } } }
    fun reset() { spokenUpTo = 0 }
    fun feed(full: String, final: Boolean) {
        if (spokenUpTo > full.length) spokenUpTo = 0
        val rest = full.substring(spokenUpTo)
        val cut = if (final) rest.length else rest.indexOfLast { it in ".!?؟\n" } + 1
        if (cut <= 0) return
        spokenUpTo += cut
        speak(rest.substring(0, cut))
    }
    fun speak(text: String) {
        val clean = AskText.strip(text).trim(); if (clean.isEmpty() || !ready) return
        val ar = AskText.isArabic(clean)
        tts.language = if (ar) Locale("ar") else Locale.US
        clean.split(Regex("(?<=[.!?؟\\n])\\s+")).filter { it.isNotBlank() }.forEach {
            synchronized(this) { pending++ }
            tts.speak(it, TextToSpeech.QUEUE_ADD, null, "ask" + System.nanoTime())
        }
    }
    fun stop() { tts.stop(); synchronized(this) { pending = 0; val w = waiters; waiters = ArrayList(); w.forEach { if (it.isActive) it.resume(Unit) } }; spokenUpTo = 0 }
    suspend fun waitUntilDone() { if (synchronized(this) { pending == 0 }) return; suspendCancellableCoroutine<Unit> { c -> synchronized(this) { if (pending == 0) c.resume(Unit) else waiters += c } } }
    fun shutdown() { tts.stop(); tts.shutdown() }
}

// ---- On-device transcription of the episode audio (Android 13+, phones with an on-device recognizer) ----

object AskFileTranscriber {
    fun supported(ctx: Context) = Build.VERSION.SDK_INT >= 33 && SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx)

    /** Decodes the audio to 16 kHz mono PCM and feeds it to the on-device recognizer. Times are approximate (± a few s). */
    suspend fun transcribe(ctx: Context, t: Track, locale: String, onProgress: (Float) -> Unit, onLine: (AskLine) -> Unit): Boolean {
        if (Build.VERSION.SDK_INT < 33) return false
        val pipe = ParcelFileDescriptor.createPipe()
        val out = ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])
        val bytesFedA = java.util.concurrent.atomic.AtomicLong(0)
        var lastEndMs = 0L
        val feeder = CoroutineScope(Dispatchers.IO).launch {
            try { decodeTo(ctx, t, out, onProgress) { bytesFedA.addAndGet(it.toLong()) } } catch (e: Exception) { Log.w("Melodia", "decode", e) } finally { try { out.close() } catch (_: Exception) { } }
        }
        val ok = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine<Boolean> { c ->
                val r = SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, pipe[0])
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, 16000)
                    putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
                }
                fun finish(v: Boolean) { try { r.destroy() } catch (_: Exception) { }; if (c.isActive) c.resume(v) }
                r.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(p: Bundle?) {}
                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(v: Float) {}
                    override fun onBufferReceived(b: ByteArray?) {}
                    override fun onEndOfSpeech() {}
                    override fun onError(e: Int) { finish(lastEndMs > 0) }
                    override fun onResults(b: Bundle?) { finish(true) }
                    override fun onPartialResults(b: Bundle?) {}
                    override fun onEvent(t: Int, p: Bundle?) {}
                    override fun onSegmentResults(b: Bundle) {
                        val text = b.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim().orEmpty()
                        val nowMs = (bytesFedA.get() / 32).coerceAtLeast(lastEndMs)   // 16 kHz × 2 bytes = 32 bytes per ms
                        if (text.isNotEmpty()) onLine(AskLine(lastEndMs, text))
                        lastEndMs = maxOf(lastEndMs, nowMs - 2000)
                    }
                    override fun onEndOfSegmentedSession() { finish(true) }
                })
                r.startListening(intent)
                c.invokeOnCancellation { try { r.cancel(); r.destroy() } catch (_: Exception) { }; feeder.cancel() }
            }
        }
        feeder.cancel()
        try { pipe[0].close() } catch (_: Exception) { }
        return ok
    }

    private suspend fun decodeTo(ctx: Context, t: Track, out: java.io.OutputStream, onProgress: (Float) -> Unit, fed: (Int) -> Unit) {
        val ex = MediaExtractor()
        if (t.uri.startsWith("http")) ex.setDataSource(t.uri, mapOf("User-Agent" to Http.UA)) else ex.setDataSource(ctx, Uri.parse(t.uri), null)
        val ti = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true } ?: return
        ex.selectTrack(ti)
        val fmt = ex.getTrackFormat(ti)
        val durUs = if (fmt.containsKey(MediaFormat.KEY_DURATION)) fmt.getLong(MediaFormat.KEY_DURATION) else t.durationMs * 1000
        val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(fmt, null, null, 0); codec.start()
        var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE); var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val info = MediaCodec.BufferInfo(); var inDone = false; var outDone = false
        var pos = 0.0   // resampler position in input frames
        try {
            while (!outDone) {
                currentCoroutineContext().ensureActive()
                if (!inDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inDone = true }
                        else { codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance() }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> { val f = codec.outputFormat; rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE); ch = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT) }
                    o >= 0 -> {
                        val buf = codec.getOutputBuffer(o)!!
                        val shorts = ShortArray(info.size / 2); buf.asShortBuffer().get(shorts)
                        codec.releaseOutputBuffer(o, false)
                        val frames = shorts.size / maxOf(ch, 1)
                        val step = rate / 16000.0
                        val outBuf = java.io.ByteArrayOutputStream()
                        while (pos < frames) {
                            val f = pos.toInt(); var s = 0
                            for (c in 0 until ch) s += shorts[f * ch + c]
                            val v = (s / ch).toShort().toInt()
                            outBuf.write(v and 0xFF); outBuf.write((v shr 8) and 0xFF)
                            pos += step
                        }
                        pos -= frames
                        val bytes = outBuf.toByteArray()
                        out.write(bytes); fed(bytes.size)
                        if (durUs > 0) onProgress((info.presentationTimeUs.toFloat() / durUs).coerceIn(0f, 1f))
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outDone = true
                    }
                }
            }
        } finally { try { codec.stop(); codec.release(); ex.release() } catch (_: Exception) { } }
    }
}

// ---- Screen ----

private enum class TalkPhase { Off, Listening, Thinking, Speaking }

@Composable
fun AskScreen(track: Track, onClose: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val key = remember(track.id) { "ask:" + Util.md5(track.uri) }
    val listener = remember { AskListener(ctx) }
    val speaker = remember { AskSpeaker(ctx) }
    DisposableEffect(Unit) { onDispose { listener.stop(); speaker.shutdown() } }

    var transcript by remember { mutableStateOf<AskTranscript?>(null) }
    var brain by remember { mutableStateOf<AskBrain?>(null) }
    var tStatus by remember { mutableStateOf("Getting the transcript…") }
    var progress by remember { mutableStateOf<Float?>(null) }
    var llm by remember { mutableStateOf(AskLlm.status) }
    val turns = remember { mutableStateListOf<AskTurn>() }
    var status by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var text by remember { mutableStateOf("") }
    var talk by remember { mutableStateOf(TalkPhase.Off) }
    var talkJob by remember { mutableStateOf<Job?>(null) }
    var readAloud by remember { mutableStateOf(Prefs.getBool("ask_read_aloud", false)) }
    var lang by remember { mutableStateOf(Prefs.getString("ask_lang") ?: if (Locale.getDefault().language == "ar") "ar" else "en") }
    val arUi = lang == "ar"
    val locale = if (arUi) "ar-EG" else "en-US"
    var micOk by remember { mutableStateOf(MainActivity.hasMic(ctx)) }
    val micAsk = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { micOk = it }

    fun use(t: AskTranscript) { transcript = t; brain = AskBrain(t, track.title) }

    LaunchedEffect(track.id) {
        llm = AskLlm.check()
        AskTranscripts.cached(key)?.takeIf { it.source != "notes" }?.let { use(it); tStatus = if (it.source == "published") "Published transcript" else "Transcribed on your phone"; return@LaunchedEffect }
        val meta = EpisodeMeta.find(track)
        if (meta != null && meta.transcriptUrl.isNotBlank() && !Offline.on) {
            AskTranscripts.fetchPublished(meta.transcriptUrl, meta.type)?.let { AskTranscripts.store(key, it); use(it); tStatus = "Published transcript"; return@LaunchedEffect }
        }
        val notes = meta?.notes?.let { AskTranscripts.fromNotes(it) }
        if (notes != null) use(notes)
        if (AskFileTranscriber.supported(ctx) && !(Offline.on && !track.isLocal)) {
            tStatus = "Transcribing on your phone…"; progress = 0f
            val lines = ArrayList<AskLine>()
            val srcLocale = if (AskText.isArabic(track.title + " " + track.artist)) "ar-EG" else "en-US"
            val ok = AskFileTranscriber.transcribe(ctx, track, srcLocale, onProgress = { p -> scope.launch(Dispatchers.Main) { progress = p } }) { line ->
                scope.launch(Dispatchers.Main) {
                    lines += line
                    if (lines.size % 5 == 0 || lines.size == 3) use(AskTranscript(AskTranscripts.merge(lines.toList()), "device"))
                }
            }
            progress = null
            if (lines.isNotEmpty()) {
                val t = AskTranscript(AskTranscripts.merge(lines.toList()), "device"); AskTranscripts.store(key, t); use(t)
                tStatus = if (ok) "Transcribed on your phone (times are approximate)" else "Partly transcribed on your phone"
            } else tStatus = if (notes != null) "No transcript; answers use the show notes" else "Couldn't transcribe this audio on the phone"
        } else {
            tStatus = when {
                notes != null -> "No published transcript; answers use the show notes. On-device transcription needs Android 13+ with an on-device speech model."
                else -> "No transcript available. On-device transcription needs Android 13+ with an on-device speech model."
            }
        }
    }

    fun position(): Long? = if (Playback.current.value?.id == track.id) Playback.position(ctx) else null

    suspend fun ask(q: String, speak: Boolean) {
        val b = brain ?: run { turns += AskTurn(q, if (AskText.isArabic(q)) "النص لسه بيتجهز…" else "The transcript isn't ready yet.", true); return }
        busy = true; speaker.reset()
        val history = turns.filter { it.done }
        turns += AskTurn(q, ""); val i = turns.lastIndex
        val final = b.answer(q, history, position(), status = { s -> scope.launch(Dispatchers.Main) { status = s } }) { partial ->
            scope.launch(Dispatchers.Main) {
                if (i < turns.size) turns[i] = turns[i].copy(answer = partial)
                if (speak) { if (talk != TalkPhase.Off) talk = TalkPhase.Speaking; speaker.feed(partial, false) }
            }
        }
        if (i < turns.size) turns[i] = turns[i].copy(answer = final, done = true)
        if (speak) speaker.feed(final, true)
        status = null; busy = false
    }

    fun send(q: String) { val s = q.trim(); if (s.isEmpty() || busy) return; scope.launch { ask(s, readAloud) } }

    fun seek(sec: Long) {
        if (Playback.current.value?.id != track.id) Playback.play(ctx, listOf(track), 0)
        scope.launch { delay(400); Playback.seekTo(ctx, sec * 1000) }
    }

    val resumeWords = listOf("continue", "resume", "keep playing", "go on", "play", "carry on", "back to the episode", "كمل", "كملي", "كمّل", "استمر", "كمل الحلقه", "شغل", "يلا كمل")
    val stopWords = listOf("stop", "stop talking", "that's all", "thats all", "thank you", "thanks", "خلاص", "بس كده", "شكرا", "اسكت", "بلاش")
    fun matches(t: String, words: List<String>): Boolean {
        val n = AskText.normalize(t); if (n.split(" ").size > 5) return false
        return words.any { w -> val x = AskText.normalize(w); n == x || n.startsWith("$x ") || n.endsWith(" $x") }
    }

    fun endTalk(resume: Boolean, wasPlaying: Boolean) {
        listener.stop(); speaker.stop(); talk = TalkPhase.Off
        if (resume && wasPlaying) Playback.player(ctx).play()
    }

    fun startTalk() {
        if (!micOk) { micAsk.launch(Manifest.permission.RECORD_AUDIO); return }
        if (talk != TalkPhase.Off) return
        talkJob = scope.launch {
            val p = Playback.player(ctx)
            val wasPlaying = p.isPlaying
            if (wasPlaying) p.pause()         // the episode pauses while you talk
            speaker.stop()
            var first = true; var resume = true
            try {
                while (isActive) {
                    talk = TalkPhase.Listening
                    val heard = listener.listen(locale, if (first) 9000 else 6000) ?: break   // silence: back to the episode
                    first = false
                    if (matches(heard, resumeWords)) break
                    if (matches(heard, stopWords)) { resume = false; break }
                    talk = TalkPhase.Thinking
                    ask(heard, true)
                    talk = TalkPhase.Speaking
                    speaker.waitUntilDone()
                }
            } finally { endTalk(resume, wasPlaying) }
        }
    }

    fun dictate() {
        if (!micOk) { micAsk.launch(Manifest.permission.RECORD_AUDIO); return }
        scope.launch {
            val p = Playback.player(ctx); val was = p.isPlaying; if (was) p.pause()
            talk = TalkPhase.Listening
            val heard = listener.listen(locale, 7000)
            talk = TalkPhase.Off
            if (heard != null) ask(heard, readAloud)
            if (was && !readAloud) p.play()
        }
    }

    BackHandler { talkJob?.cancel(); onClose() }
    val listState = rememberLazyListState()
    LaunchedEffect(turns.size, turns.lastOrNull()?.answer?.length) { if (turns.isNotEmpty()) listState.animateScrollToItem(maxOf(0, listState.layoutInfo.totalItemsCount - 1)) }

    Column(Modifier.fillMaxSize().background(Black).systemBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { talkJob?.cancel(); onClose() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Close", tint = Color.White) }
            Text(if (arUi) "اسأل الحلقة" else "Ask this episode", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            TextButton(onClick = { lang = if (arUi) "en" else "ar"; Prefs.putString("ask_lang", lang) }) { Text(if (arUi) "EN" else "ع", color = Color.White, fontWeight = FontWeight.Bold) }
            IconButton(onClick = { readAloud = !readAloud; Prefs.putBool("ask_read_aloud", readAloud) }) {
                Icon(if (readAloud) Icons.Filled.VolumeUp else Icons.Filled.VolumeOff, if (readAloud) "Read answers aloud: on" else "Read answers aloud: off", tint = Color.White)
            }
        }
        Column(Modifier.fillMaxWidth().background(Surface2).padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(track.title, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2)
            Text(tStatus + (progress?.let { " ${(it * 100).toInt()}%" } ?: ""), color = Gray, fontSize = 12.sp)
            progress?.let { LinearProgressIndicator(progress = { it }, color = Color.White, trackColor = Surface3, modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) }
        }
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = listState, contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (!llm.available) item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Surface2).padding(12.dp)) {
                    Text(llm.message, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Text(if (arUi) "تقدر برضه تدوّر في نص الحلقة: الإجابة هتكون أقرب المواضع مع الوقت، ودوس على الوقت عشان تسمع."
                         else "You can still search the transcript: answers show the closest moments with their times. Tap a time to hear it.", color = Gray, fontSize = 12.sp)
                }
            }
            if (turns.isEmpty()) item {
                Text(if (arUi) "اسأل أي سؤال عن الحلقة، أو دوس «اتكلم» واسأل بصوتك. الإجابات بتتعمل على الموبايل من نص الحلقة بس."
                     else "Ask anything about this episode, or tap Talk and just ask out loud. Answers are made on your phone from the episode's transcript only.", color = Gray, fontSize = 14.sp)
            }
            items(turns) { t ->
                Column(Modifier.fillMaxWidth()) {
                    Box(Modifier.align(Alignment.End).clip(RoundedCornerShape(18.dp)).background(Color.White).padding(horizontal = 14.dp, vertical = 10.dp)) {
                        Text(t.question, color = Black)
                    }
                    Spacer(Modifier.height(8.dp))
                    Column(Modifier.clip(RoundedCornerShape(18.dp)).background(Surface2).padding(horizontal = 14.dp, vertical = 10.dp)) {
                        if (t.answer.isEmpty()) Text("…", color = Gray)
                        else {
                            val canSeek = transcript?.timed == true
                            val ann = buildAnnotatedString {
                                var last = 0
                                AskText.stampRx.findAll(t.answer).forEach { m ->
                                    append(t.answer.substring(last, m.range.first))
                                    if (canSeek) {
                                        pushStringAnnotation("seek", AskText.seconds(m).toString())
                                        withStyle(SpanStyle(fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)) { append(m.value) }
                                        pop()
                                    } else append(m.value)
                                    last = m.range.last + 1
                                }
                                append(t.answer.substring(last))
                            }
                            ClickableText(ann, style = TextStyle(color = Color.White, fontSize = 15.sp, textAlign = if (AskText.isArabic(t.answer)) TextAlign.End else TextAlign.Start)) { off ->
                                ann.getStringAnnotations("seek", off, off).firstOrNull()?.let { seek(it.item.toLong()) }
                            }
                        }
                        if (t.done && t.answer.isNotEmpty()) Row {
                            IconButton(onClick = { speaker.stop(); speaker.speak(t.answer) }, modifier = Modifier.size(32.dp)) { Icon(Icons.Filled.VolumeUp, "Read aloud", tint = Gray, modifier = Modifier.size(18.dp)) }
                        }
                    }
                }
            }
            status?.let { s -> item { Row(verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(14.dp), color = Color.White, strokeWidth = 2.dp); Text("  $s", color = Gray, fontSize = 12.sp) } } }
        }
        if (talk != TalkPhase.Off) {
            Column(Modifier.fillMaxWidth().background(Surface2).padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                val lvl by listener.level
                Box(Modifier.size(110.dp).scale(if (talk == TalkPhase.Listening) 1f + lvl * 0.3f else 1f).clip(CircleShape).background(Color.White)
                    .clickable { talkJob?.cancel() }, contentAlignment = Alignment.Center) {
                    Icon(when (talk) { TalkPhase.Listening -> Icons.Filled.Mic; TalkPhase.Thinking -> Icons.Filled.MoreHoriz; else -> Icons.Filled.GraphicEq },
                        "End Talk and go back to the episode", tint = Black, modifier = Modifier.size(40.dp))
                }
                Text(when (talk) {
                    TalkPhase.Listening -> if (arUi) "سامعك… اسأل" else "Listening… ask away"
                    TalkPhase.Thinking -> if (arUi) "بفكر…" else "Thinking…"
                    else -> if (arUi) "بجاوب… (اسأل تاني بعدها، أو قول «كمّل»)" else "Answering… (ask a follow-up, or say “continue”)"
                }, color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 10.dp))
                val p by listener.partial
                if (talk == TalkPhase.Listening && p.isNotBlank()) Text(p, color = Gray, fontSize = 13.sp, maxLines = 3)
                OutlinedButton(onClick = { talkJob?.cancel() }, modifier = Modifier.padding(top = 8.dp)) {
                    Icon(Icons.Filled.PlayArrow, null, tint = Color.White); Text(if (arUi) " كمّل الحلقة" else " Back to the episode", color = Color.White)
                }
                if (!listener.onDevice) Text(if (arUi) "التعرّف على الكلام على الجهاز مش متاح هنا، فبيستخدم خدمة جوجل." else "On-device speech isn't available on this phone, so Google's speech service is used.",
                    color = Gray, fontSize = 11.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp))
            }
        } else {
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val chips = if (arUi) listOf("لخّص" to "لخّص الحلقة", "أهم النقاط" to "أهم النقاط الرئيسية", "قالوا إيه عن…" to "")
                            else listOf("Summarize" to "Summarize this episode", "Key points" to "Key points", "What did they say about…" to "")
                items(chips) { (label, q) ->
                    Box(Modifier.clip(RoundedCornerShape(50)).border(1.dp, Color.White.copy(alpha = 0.35f), RoundedCornerShape(50))
                        .clickable(enabled = brain != null && !busy) { if (q.isEmpty()) text = if (arUi) "قالوا إيه عن " else "What did they say about " else send(q) }
                        .padding(horizontal = 12.dp, vertical = 7.dp)) { Text(label, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(48.dp).clip(CircleShape).background(if (brain != null) Color.White else Surface3).clickable(enabled = brain != null) { startTalk() },
                    contentAlignment = Alignment.Center) { Icon(Icons.Filled.GraphicEq, if (arUi) "اتكلم" else "Talk", tint = Black) }
                Spacer(Modifier.width(8.dp))
                OutlinedTextField(value = text, onValueChange = { text = it }, modifier = Modifier.weight(1f), maxLines = 4,
                    placeholder = { Text(if (arUi) "اسأل عن الحلقة…" else "Ask about this episode…") },
                    trailingIcon = {
                        Row {
                            IconButton(onClick = { dictate() }) { Icon(Icons.Filled.Mic, if (arUi) "اسأل بصوتك" else "Speak a question", tint = Color.White) }
                            if (text.isNotBlank()) IconButton(onClick = { send(text); text = "" }, enabled = !busy) { Icon(Icons.AutoMirrored.Filled.Send, "Send", tint = Color.White) }
                        }
                    },
                    colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Color.White, cursorColor = Color.White))
            }
        }
    }
}
