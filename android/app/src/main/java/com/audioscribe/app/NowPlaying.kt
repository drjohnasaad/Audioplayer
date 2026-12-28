package com.audioscribe.app

import android.Manifest
import android.graphics.BitmapFactory
import android.media.audiofx.Visualizer
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.ClickableText
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.palette.graphics.Palette
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@Composable
fun NowPlayingScreen(onClose: () -> Unit, onSound: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val t = Playback.current.collectAsState().value ?: return
    val playing by Playback.isPlaying.collectAsState()
    val shuffle by Playback.shuffle.collectAsState()
    val repeatOne by Playback.repeatOne.collectAsState()
    val dur by Playback.duration.collectAsState()
    val favs by Library.favorites.collectAsState()
    var pos by remember { mutableLongStateOf(Playback.position(ctx)) }
    var dragging by remember { mutableStateOf(false) }
    var dragValue by remember { mutableFloatStateOf(0f) }
    var showLyrics by rememberSaveableBool(false)
    var translate by remember { mutableStateOf(Prefs.showTranslation) }

    LaunchedEffect(t.id) { while (true) { if (!dragging) pos = Playback.position(ctx); delay(80) } }

    // cover + dominant color
    val cover by produceState<File?>(Artwork.cachedFile(t), t.key) { value = Artwork.get(ctx, t) }
    val dominant by produceState(Color(0xFF333333), cover) {
        value = withContext(Dispatchers.Default) {
            try {
                val bmp = cover?.let { BitmapFactory.decodeFile(it.absolutePath, BitmapFactory.Options().apply { inSampleSize = 4 }) }
                val c = bmp?.let { Palette.from(it).generate().getDominantColor(0xFF333333.toInt()) } ?: 0xFF333333.toInt()
                val hsv = FloatArray(3); android.graphics.Color.colorToHSV(c, hsv)
                hsv[2] = hsv[2].coerceAtMost(0.55f)   // keep it dark enough for white text
                Color(android.graphics.Color.HSVToColor(hsv))
            } catch (_: Exception) { Color(0xFF333333) }
        }
    }
    val bg by animateColorAsState(dominant, tween(600), label = "bg")

    // lyrics
    var doc by remember(t.key) { mutableStateOf(Lyrics.cached(t)) }
    var lyricsState by remember(t.key) { mutableStateOf(if (doc != null) "ok" else "loading") }
    var tr by remember(t.key) { mutableStateOf(Translator.cached(t)) }
    var translating by remember(t.key) { mutableStateOf(false) }
    var trStatus by remember(t.key) { mutableStateOf<String?>(null) }
    val episode = remember(t.id) { PodcastStore.context(t) }
    val marks by PodcastStore.bookmarks.collectAsState()
    val transcribingMap by EpisodeLyrics.transcribing.collectAsState()
    LaunchedEffect(t.key) {
        if (t.isLive) { lyricsState = "none"; return@LaunchedEffect }   // live radio: no lyrics lookup
        if (episode != null) {
            // podcast episode: its published transcript (or one made on the phone) rolls as the lyrics
            if (doc == null || doc?.lines?.size ?: 0 < 3) {
                var d: LyricsDoc? = null
                for (i in 0 until 4) {   // the duration may still be unknown for untimed text
                    d = EpisodeLyrics.find(t, Playback.duration.value.takeIf { it > 0 } ?: t.durationMs)
                    if (d != null) break
                    delay(1500)
                }
                doc = d; lyricsState = if (d != null) "ok" else "episode"
            }
            return@LaunchedEffect
        }
        if (doc == null) {
            val d = Lyrics.find(t); doc = d; lyricsState = if (d != null) "ok" else "none"
        }
    }
    fun startTranslation() {
        val d = doc ?: return
        if (translating) return
        translating = true
        scope.launch {
            val err = Translator.translate(t, d, status = {
                trStatus = if (it?.startsWith("Downloading") == true) "Downloading…" else it
                if (it?.startsWith("Downloading") == true) Toast.makeText(ctx, it, Toast.LENGTH_LONG).show()
            }) { tr = it }
            translating = false
            if (err != null) Toast.makeText(ctx, err, Toast.LENGTH_LONG).show()
        }
    }
    LaunchedEffect(translate, doc) { if (translate && doc != null && tr.isEmpty()) startTranslation() }

    // sound wave permission
    var micOk by remember { mutableStateOf(MainActivity.hasMic(ctx)) }
    val micLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { micOk = it }
    LaunchedEffect(Unit) {
        if (!micOk && Prefs.showWave && !Prefs.getBool("mic_asked", false)) { Prefs.putBool("mic_asked", true); micLauncher.launch(Manifest.permission.RECORD_AUDIO) }
    }

    val long = (if (dur > 0) dur else t.durationMs) > 10 * 60_000

    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(bg, bg.copy(alpha = 0.6f).compositeOverBlack(), Black)))
        .clickable(enabled = false) {}) {
        Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal = 20.dp)) {
            // top bar
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
                IconButton(onClick = onClose) { Icon(Icons.Filled.KeyboardArrowDown, "Close player", tint = Color.White, modifier = Modifier.size(32.dp)) }
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("PLAYING FROM", color = Gray, fontSize = 10.sp, letterSpacing = 1.sp)
                    Text(t.album.ifBlank { "Your library" }, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                IconButton(onClick = onSound) { Icon(Icons.Filled.Equalizer, "Sound settings", tint = Color.White) }
            }
            // artwork or lyrics
            Box(Modifier.weight(1f).fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                if (showLyrics) {
                    LyricsPanel(t, doc, lyricsState, if (translate) tr else emptyMap(), pos, cover,
                        transcribing = transcribingMap[t.id],
                        onTranscribe = { EpisodeLyrics.transcribe(ctx, t) { d -> doc = d; lyricsState = "ok" } },
                        onSeek = { Playback.seekTo(ctx, it); pos = it },
                        onRetry = { scope.launch { lyricsState = "loading"; val d = Lyrics.find(t, force = true); doc = d; lyricsState = if (d != null) "ok" else "none" } })
                } else {
                    Box(Modifier.fillMaxWidth().aspectRatio(1f).clickable { showLyrics = true }) {
                        Cover(t, Modifier.fillMaxSize(), 10, showProgress = false)
                    }
                }
            }
            // title row + heart
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(t.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = TextStyle(textDirection = TextDirection.Content))
                    Text(t.artist.ifBlank { "Unknown artist" }, color = Gray, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                if (episode != null) IconButton(onClick = { PodcastStore.toggleBookmark(episode) }) {
                    val on = marks.any { it.id == episode.id }
                    Icon(if (on) Icons.Filled.Star else Icons.Outlined.StarBorder, if (on) "Remove episode bookmark" else "Bookmark episode", tint = Color.White, modifier = Modifier.size(28.dp))
                }
                IconButton(onClick = { Library.toggleFavorite(t) }) {
                    Icon(if (t.id in favs) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder, "Favorite", tint = Color.White, modifier = Modifier.size(28.dp))
                }
            }
            // faint live sound wave
            if (micOk && Prefs.showWave) SoundWave(playing, Modifier.fillMaxWidth().height(36.dp)) else Spacer(Modifier.height(12.dp))
            // seek bar
            val total = (if (dur > 0) dur else t.durationMs).coerceAtLeast(1)
            if (t.isLive) {
                Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                    Box(Modifier.clip(RoundedCornerShape(4.dp)).background(Color.White).padding(horizontal = 8.dp, vertical = 2.dp)) {
                        Text("LIVE", color = Black, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    }
                    Text("  Internet radio", color = Gray, fontSize = 12.sp)
                }
            } else {
            Slider(
                value = if (dragging) dragValue else (pos.toFloat() / total).coerceIn(0f, 1f),
                onValueChange = { dragging = true; dragValue = it },
                onValueChangeFinished = { val target = (dragValue * total).toLong(); Playback.seekTo(ctx, target); pos = target; dragging = false },
                colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.25f)),
                modifier = Modifier.fillMaxWidth().height(28.dp),
            )
            Row(Modifier.fillMaxWidth()) {
                Text(Util.fmt(if (dragging) (dragValue * total).toLong() else pos), color = Gray, fontSize = 12.sp)
                Spacer(Modifier.weight(1f))
                Text(Util.fmt(total), color = Gray, fontSize = 12.sp)
            }
            }
            // controls: evenly spaced
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { Playback.toggleShuffle(ctx) }) {
                    Icon(Icons.Filled.Shuffle, "Shuffle", tint = if (shuffle) Color.White else Gray.copy(alpha = 0.6f))
                }
                if (long) {
                    IconButton(onClick = { Playback.skip(ctx, -15_000) }, Modifier.size(52.dp)) { SkipIcon(Icons.Filled.Replay, "15", "Back 15 seconds") }
                } else {
                    IconButton(onClick = { Playback.previous(ctx) }, Modifier.size(52.dp)) { Icon(Icons.Filled.SkipPrevious, "Previous", tint = Color.White, modifier = Modifier.size(38.dp)) }
                }
                Box(Modifier.size(68.dp).clip(CircleShape).background(Color.White).clickable { Playback.toggle(ctx) }, contentAlignment = Alignment.Center) {
                    Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playing) "Pause" else "Play", tint = Black, modifier = Modifier.size(38.dp))
                }
                if (long) {
                    IconButton(onClick = { Playback.skip(ctx, 30_000) }, Modifier.size(52.dp)) { Icon(Icons.Filled.Forward30, "Forward 30 seconds", tint = Color.White, modifier = Modifier.size(34.dp)) }
                } else {
                    IconButton(onClick = { Playback.next(ctx) }, Modifier.size(52.dp)) { Icon(Icons.Filled.SkipNext, "Next", tint = Color.White, modifier = Modifier.size(38.dp)) }
                }
                IconButton(onClick = { Playback.toggleRepeatOne(ctx) }) {
                    Icon(Icons.Filled.RepeatOne, "Repeat one", tint = if (repeatOne) Color.White else Gray.copy(alpha = 0.6f))
                }
            }
            if (!t.isLive) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) { SpeedAndSleepRow(t) }
            // bottom actions
            Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                if (AskUi.eligible(t)) ActionChip(Icons.Filled.QuestionAnswer, "Ask", false) { AskUi.open.value = t }
                if (episode != null) ActionChip(Icons.Filled.FormatListNumbered, "Episodes", false) { PodcastUi.openShow.value = episode.show }
                ActionChip(if (showLyrics) Icons.Filled.Album else Icons.Filled.Lyrics, if (showLyrics) "Cover" else "Lyrics", showLyrics) { showLyrics = !showLyrics }
                ActionChip(Icons.Filled.Translate, if (translating) (trStatus ?: "Translating…") else "Translate", translate) {
                    translate = !translate; Prefs.showTranslation = translate
                    if (translate) { showLyrics = true; if (doc == null) Toast.makeText(ctx, "No lyrics to translate yet", Toast.LENGTH_SHORT).show() }
                }
                ActionChip(Icons.Filled.GraphicEq, "Sound", false) { onSound() }
            }
        }
    }
}

private fun Color.compositeOverBlack(): Color = Color(red * alpha, green * alpha, blue * alpha, 1f)

@Composable
private fun rememberSaveableBool(init: Boolean) = androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(init) }

@Composable
private fun SkipIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, desc: String) {
    Box(contentAlignment = Alignment.Center) {
        Icon(icon, desc, tint = Color.White, modifier = Modifier.size(38.dp))
        Text(label, color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 3.dp))
    }
}

@Composable
private fun ActionChip(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, on: Boolean, onClick: () -> Unit) {
    Column(Modifier.clip(CircleShape).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, label, tint = if (on) Color.White else Gray)
        Text(label, color = if (on) Color.White else Gray, fontSize = 11.sp)
    }
}

/** Karaoke-style synced lyrics with tap-to-seek and a faint singer photo (or cover) behind. */
@Composable
fun LyricsPanel(t: Track, doc: LyricsDoc?, state: String, tr: Map<Int, String>, pos: Long, cover: File?, onSeek: (Long) -> Unit, onRetry: () -> Unit,
                transcribing: Float? = null, onTranscribe: () -> Unit = {}) {
    val photo by produceState<String?>(null, t.artist) { value = Artwork.singerPhoto(t.artist) }
    Box(Modifier.fillMaxSize().clip(androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).background(Color.Black.copy(alpha = 0.25f))) {
        val bgModel: Any? = photo ?: cover
        if (bgModel != null) AsyncImage(bgModel, null, Modifier.fillMaxSize().alpha(0.2f), contentScale = ContentScale.Crop)
        when {
            doc == null && state == "loading" -> Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                CircularProgressIndicator(color = Color.White); Text("Finding lyrics…", color = Gray, modifier = Modifier.padding(top = 8.dp))
            }
            doc == null && transcribing != null -> Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                LinearProgressIndicator(progress = { transcribing.coerceIn(0f, 1f) }, modifier = Modifier.width(200.dp), color = Color.White, trackColor = Surface3)
                Text("Transcribing on your phone… words appear as they're ready.\nجاري التفريغ على الموبايل", color = Gray, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 10.dp))
            }
            doc == null && state == "episode" -> Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Filled.Lyrics, null, tint = Gray, modifier = Modifier.size(40.dp))
                Text("No published transcript", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 8.dp))
                Text("Melodia can transcribe this episode on your phone and show its words here as it plays (English or Arabic).\nتقدر تفرّغ الحلقة ويتكتب كلامها هنا.",
                    color = Gray, fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 4.dp))
                TextButton(onClick = onTranscribe) { Icon(Icons.Filled.RecordVoiceOver, null, tint = Color.White); Text(" Transcribe · تفريغ", color = Color.White) }
            }
            doc == null -> Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Filled.Lyrics, null, tint = Gray, modifier = Modifier.size(40.dp))
                Text("No synced lyrics found", color = Color.White, modifier = Modifier.padding(top = 8.dp))
                TextButton(onClick = onRetry) { Icon(Icons.Filled.Refresh, null, tint = Color.White); Text(" Try again", color = Color.White) }
            }
            else -> KaraokeList(doc, tr, pos, onSeek)
        }
    }
}

@Composable
private fun KaraokeList(doc: LyricsDoc, tr: Map<Int, String>, pos: Long, onSeek: (Long) -> Unit) {
    val listState = rememberLazyListState()
    val active = remember(pos, doc) { doc.lines.indexOfLast { it.startMs <= pos + 150 } }
    val density = LocalDensity.current
    LaunchedEffect(active) {
        if (active >= 0) {
            val h = listState.layoutInfo.viewportSize.height
            listState.animateScrollToItem(active, -(h / 3))
        }
    }
    LazyColumn(state = listState, modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 140.dp, horizontal = 16.dp)) {
        itemsIndexed(doc.lines) { i, line ->
            val isActive = i == active
            val dir = if (line.arabic) TextDirection.Rtl else TextDirection.Ltr
            val text = buildAnnotatedString {
                line.words.forEachIndexed { k, w ->
                    val color = when {
                        !isActive -> if (i < active) Color.White.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.35f)
                        pos >= w.endMs -> Color.White
                        pos >= w.startMs -> Color.White
                        else -> Color.White.copy(alpha = 0.4f)
                    }
                    withStyle(SpanStyle(color = color)) { append(w.text) }
                    if (k < line.words.lastIndex) append(" ")
                }
            }
            val starts = remember(line) {
                var c = 0; line.words.map { w -> val s = c; c += w.text.length + 1; s }
            }
            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                ClickableText(
                    text = text,
                    style = TextStyle(fontSize = if (isActive) 26.sp else 22.sp, fontWeight = FontWeight.Bold, textDirection = dir,
                        textAlign = TextAlign.Start, lineHeight = 32.sp),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { off ->
                        val idx = starts.indexOfLast { it <= off }.coerceAtLeast(0)
                        onSeek(line.words.getOrNull(idx)?.startMs ?: line.startMs)
                    },
                )
                if (line.arabic && Prefs.showFranco) {
                    val franco = remember(line.text) { Franco.transliterate(line.text) }
                    Text(franco, color = Color.White.copy(alpha = if (isActive) 0.85f else 0.5f), fontSize = 15.sp, fontStyle = FontStyle.Italic,
                        style = TextStyle(textDirection = TextDirection.Ltr, textAlign = TextAlign.Start),
                        modifier = Modifier.fillMaxWidth().padding(top = 2.dp).clickable { onSeek(line.startMs) })
                }
                tr[i]?.let { ar ->
                    Text(ar, color = Gray.copy(alpha = if (isActive) 1f else 0.7f), fontSize = 16.sp,
                        style = TextStyle(textDirection = TextDirection.Content, textAlign = TextAlign.Start),
                        modifier = Modifier.fillMaxWidth().padding(top = 2.dp).clickable { onSeek(line.startMs) })
                }
            }
        }
    }
}

/** Faint live waveform from android.media.audiofx.Visualizer on the player's audio session. */
@Composable
fun SoundWave(playing: Boolean, modifier: Modifier) {
    val sid by Playback.sessionId.collectAsState()
    val offline by Offline.state.collectAsState()
    var wave by remember { mutableStateOf<ByteArray?>(null) }
    DisposableEffect(sid, offline) {
        val v = if (offline) null else try {   // battery saver: no visualizer
            Visualizer(sid).apply {
                captureSize = Visualizer.getCaptureSizeRange()[0].coerceAtLeast(256)
                setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                    override fun onWaveFormDataCapture(vis: Visualizer?, bytes: ByteArray?, rate: Int) { wave = bytes?.copyOf() }
                    override fun onFftDataCapture(vis: Visualizer?, fft: ByteArray?, rate: Int) {}
                }, Visualizer.getMaxCaptureRate() / 2, true, false)
                enabled = true
            }
        } catch (_: Throwable) { null }
        onDispose { try { v?.enabled = false; v?.release() } catch (_: Throwable) { } }
    }
    Canvas(modifier) {
        val w = wave
        val mid = size.height / 2
        val path = Path()
        if (w == null || !playing) { path.moveTo(0f, mid); path.lineTo(size.width, mid) }
        else {
            val n = w.size; val step = size.width / (n - 1).coerceAtLeast(1)
            for (i in 0 until n) {
                val v = ((w[i].toInt() and 0xFF) - 128) / 128f
                val x = i * step; val y = mid + v * mid * 0.95f
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
        }
        drawPath(path, Color.White.copy(alpha = 0.22f), style = Stroke(width = 2f))
    }
}

/** Equalizer presets + bands, bass boost, 3D virtualizer, volume boost (up to +12 dB). */
@Composable
fun SoundScreen(onClose: () -> Unit) {
    val ctx = LocalContext.current
    LaunchedEffect(Unit) { Playback.player(ctx) }
    var enabled by remember { mutableStateOf(SoundFx.enabled) }
    var preset by remember { mutableIntStateOf(SoundFx.preset) }
    val bands = SoundFx.bandCount
    val levels = remember { mutableStateListOf<Int>().apply { repeat(bands) { add(SoundFx.bandLevel(it)) } } }
    var bass by remember { mutableIntStateOf(SoundFx.bassStrength) }
    var virt by remember { mutableIntStateOf(SoundFx.virtStrength) }
    var boost by remember { mutableIntStateOf(SoundFx.boostMb) }
    val (lo, hi) = SoundFx.levelRange
    val sliderColors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Surface3)

    Column(Modifier.fillMaxSize().background(Black).systemBarsPadding().verticalScroll(rememberScrollState()).padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onClose) { Icon(Icons.Filled.KeyboardArrowDown, "Close", tint = Color.White, modifier = Modifier.size(32.dp)) }
            Icon(Icons.Filled.Equalizer, null, tint = Color.White)
            Text("  Sound", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Switch(checked = enabled, onCheckedChange = { enabled = it; SoundFx.enabled = it },
                colors = SwitchDefaults.colors(checkedThumbColor = Black, checkedTrackColor = Color.White))
        }
        if (!SoundFx.available) Text("Audio effects aren't available on this device or until a song plays.", color = Gray, modifier = Modifier.padding(8.dp))
        val dim = if (enabled) 1f else 0.4f
        Column(Modifier.alpha(dim)) {
            if (SoundFx.presets().isNotEmpty()) {
                Text("Presets", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 12.dp, bottom = 6.dp))
                androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    itemsIndexed(SoundFx.presets()) { i, name ->
                        FilterChip(selected = preset == i, enabled = enabled, onClick = {
                            preset = i; SoundFx.preset = i
                            for (b in 0 until bands) levels[b] = SoundFx.bandLevel(b)
                        }, label = { Text(name) },
                            leadingIcon = { Icon(Icons.Filled.Tune, null, Modifier.size(16.dp)) },
                            colors = FilterChipDefaults.filterChipColors(containerColor = Surface2, labelColor = Color.White,
                                selectedContainerColor = Color.White, selectedLabelColor = Black, selectedLeadingIconColor = Black, iconColor = Gray),
                            border = null)
                    }
                }
            }
            if (bands > 0) {
                Text("Equalizer", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 16.dp))
                for (b in 0 until bands) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("${SoundFx.bandFreqLabel(b)} Hz", color = Gray, fontSize = 12.sp, modifier = Modifier.width(64.dp))
                        Slider(value = levels[b].toFloat(), valueRange = lo.toFloat()..hi.toFloat(), enabled = enabled,
                            onValueChange = { levels[b] = it.toInt(); preset = -1; SoundFx.setBand(b, it.toInt()) },
                            colors = sliderColors, modifier = Modifier.weight(1f))
                        Text("%+.0f dB".format(levels[b] / 100f), color = Gray, fontSize = 12.sp, modifier = Modifier.width(52.dp), textAlign = TextAlign.End)
                    }
                }
            }
            FxSlider(Icons.Filled.Speaker, "Bass boost", "${bass / 10}%", bass / 1000f, enabled, sliderColors) { bass = (it * 1000).toInt(); SoundFx.bassStrength = bass }
            FxSlider(Icons.Filled.SurroundSound, "3D surround", "${virt / 10}%", virt / 1000f, enabled, sliderColors) { virt = (it * 1000).toInt(); SoundFx.virtStrength = virt }
            FxSlider(Icons.Filled.VolumeUp, "Volume boost", "+%.1f dB".format(boost / 100f), boost / 1200f, enabled, sliderColors) { boost = (it * 1200).toInt(); SoundFx.boostMb = boost }
            Text("Volume boost can distort at high levels. Effects apply to Melodia's player only.", color = DimGray, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp))
        }
    }
}

@Composable
private fun FxSlider(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, value: String, v: Float, enabled: Boolean, colors: SliderColors, onChange: (Float) -> Unit) {
    Row(Modifier.padding(top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Color.White); Text("  $label", color = Color.White, modifier = Modifier.weight(1f)); Text(value, color = Gray, fontSize = 12.sp)
    }
    Slider(value = v, onValueChange = onChange, enabled = enabled, colors = colors)
}
