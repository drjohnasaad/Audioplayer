package com.audioscribe.app

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import java.io.File

// ---------------------------------------------------------------------------------------------
// Library segments: Songs | Downloads | Audiobooks (top of the Library tab), Offline mode UI,
// playback speed and sleep timer.
// ---------------------------------------------------------------------------------------------

enum class LibSegment(val label: String) { Songs("Songs"), Downloads("Downloads"), Audiobooks("Books"), Podcasts("Podcasts") }

object LibraryUi { val segment = MutableStateFlow(LibSegment.entries.firstOrNull { it.name == Prefs.getString("lib_segment") } ?: LibSegment.Songs) }

@Composable
fun LibrarySegments(onAlbum: (String) -> Unit, onRecent: () -> Unit, onFavorites: () -> Unit) {
    val seg by LibraryUi.segment.collectAsState()
    Column(Modifier.fillMaxSize().background(Black)) {
        Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).clip(RoundedCornerShape(10.dp)).background(Surface2).padding(3.dp)) {
                LibSegment.entries.forEach { s ->
                    val on = s == seg
                    Box(Modifier.weight(1f).clip(RoundedCornerShape(8.dp)).background(if (on) Color.White else Color.Transparent)
                        .clickable { LibraryUi.segment.value = s; Prefs.putString("lib_segment", s.name) }.padding(vertical = 7.dp),
                        contentAlignment = Alignment.Center) {
                        Text(s.label, color = if (on) Black else Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                    }
                }
            }
            Spacer(Modifier.width(8.dp))
            OfflineToggle()
        }
        when (seg) {
            LibSegment.Songs -> HomeScreen(onAlbum, onRecent, onFavorites)
            LibSegment.Downloads -> DownloadsScreen()
            LibSegment.Audiobooks -> AudiobooksScreen()
            LibSegment.Podcasts -> LibraryPodcastsScreen()
        }
    }
}

// ---- Offline mode ----

@Composable
fun OfflineToggle() {
    val on by Offline.state.collectAsState()
    Row(Modifier.clip(RoundedCornerShape(50)).background(if (on) Color.White else Surface2).clickable { Offline.set(!on) }
        .padding(horizontal = 10.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (on) Icons.Filled.AirplanemodeActive else Icons.Filled.Wifi, "Offline mode", tint = if (on) Black else Color.White, modifier = Modifier.size(16.dp))
        Text(if (on) " Offline" else " Online", color = if (on) Black else Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
fun OfflineBanner() {
    Column(Modifier.fillMaxSize().background(Black).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Icon(Icons.Filled.AirplanemodeActive, null, tint = Color.White, modifier = Modifier.size(44.dp))
        Text("Offline mode is on", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
        Text("Melodia isn't using the internet to save battery. Your Library and Downloads still play.", color = Gray, fontSize = 14.sp,
            modifier = Modifier.padding(vertical = 10.dp))
        Button(onClick = { Offline.set(false) }, colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) { Text("Go online") }
    }
}

/** One-time suggestion when the battery is low (< 20 %, not charging). */
@Composable
fun LowBatteryOfflinePrompt() {
    val ctx = LocalContext.current
    var show by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (Offline.on || Prefs.getBool("offline_suggested", false)) return@LaunchedEffect
        val bm = ctx.getSystemService(Context.BATTERY_SERVICE) as? android.os.BatteryManager ?: return@LaunchedEffect
        val level = bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
        if (level in 1..19 && !bm.isCharging) { Prefs.putBool("offline_suggested", true); show = true }
    }
    if (show) AlertDialog(
        onDismissRequest = { show = false }, containerColor = Surface2,
        title = { Text("Battery is low", color = Color.White) },
        text = { Text("Offline mode stops all internet use and the visualizer so your battery lasts longer. You can turn it off in Library or Settings.", color = Gray) },
        confirmButton = { TextButton(onClick = { Offline.set(true); show = false }) { Text("Turn on", color = Color.White) } },
        dismissButton = { TextButton(onClick = { show = false }) { Text("Not now", color = Gray) } },
    )
}

// ---- Downloads ----

object DownloadKinds {
    fun label(t: Track): String = when {
        EpisodeMeta.find(t) != null -> "Podcast"
        t.album.contains("LibriVox", true) || t.album.contains("audiobook", true) -> "Audiobook"
        t.artUrl?.contains(".covers") == true -> "Free Music"
        else -> "Download"
    }
    fun size(t: Track): Long = if (t.path.isNotBlank()) File(t.path).length() else 0L
    fun fmtSize(b: Long): String = when {
        b >= 1L shl 30 -> "%.1f GB".format(b / 1073741824.0)
        b >= 1L shl 20 -> "%.1f MB".format(b / 1048576.0)
        else -> "%d KB".format(b / 1024)
    }
}

@Composable
fun DownloadsScreen() {
    val ctx = LocalContext.current
    val tracks by Library.tracks.collectAsState()
    var sortName by remember { mutableStateOf(Prefs.getString("dl_sort") == "name") }
    var q by remember { mutableStateOf("") }
    val all = tracks.filter { it.id.startsWith("dl:") }
    val list = all.filter { q.isBlank() || it.title.contains(q, true) || it.artist.contains(q, true) || it.album.contains(q, true) }
        .let { if (sortName) it.sortedBy { t -> t.title.lowercase() } else it.sortedByDescending { t -> t.dateAdded } }
    val total = list.sumOf { DownloadKinds.size(it) }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            OutlinedTextField(value = q, onValueChange = { q = it }, singleLine = true, placeholder = { Text("Search downloads") },
                leadingIcon = { Icon(Icons.Filled.Search, null) },
                trailingIcon = { if (q.isNotEmpty()) IconButton(onClick = { q = "" }) { Icon(Icons.Filled.Clear, "Clear") } },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Color.White, cursorColor = Color.White))
            Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(onClick = { if (list.isNotEmpty()) Playback.play(ctx, list, 0) }, enabled = list.isNotEmpty(), modifier = Modifier.weight(1f),
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) { Icon(Icons.Filled.PlayArrow, null); Text("Play all") }
                OutlinedButton(onClick = { if (list.isNotEmpty()) Playback.play(ctx, list.shuffled(), 0) }, enabled = list.isNotEmpty(), modifier = Modifier.weight(1f)) {
                    Icon(Icons.Filled.Shuffle, null, tint = Color.White); Text(" Shuffle", color = Color.White)
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Storage, null, tint = Gray, modifier = Modifier.size(16.dp))
                Text("  ${list.size} item${if (list.size == 1) "" else "s"} · ${DownloadKinds.fmtSize(total)} used", color = Gray, fontSize = 13.sp, modifier = Modifier.weight(1f))
                TextButton(onClick = { sortName = !sortName; Prefs.putString("dl_sort", if (sortName) "name" else "newest") }) {
                    Icon(Icons.Filled.Sort, null, tint = Color.White, modifier = Modifier.size(16.dp)); Text(if (sortName) " Name" else " Newest", color = Color.White, fontSize = 13.sp)
                }
            }
            if (list.isEmpty()) Text(if (q.isBlank()) "Nothing downloaded yet. Free Music, podcast episodes, audiobooks and link downloads show up here." else "No downloads match “$q”.",
                color = Gray, modifier = Modifier.padding(16.dp))
        }
        itemsIndexed(list, key = { _, t -> t.id }) { i, t ->
            SwipeTrackRow(t, list, i, subtitle = listOf(DownloadKinds.label(t), DownloadKinds.fmtSize(DownloadKinds.size(t)),
                if (t.durationMs > 0) Util.fmt(t.durationMs) else "").filter { it.isNotBlank() }.joinToString(" • "))
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

/** Library home shelf: newest downloads; the header opens the Downloads segment. */
@Composable
fun DownloadsShelf() {
    val ctx = LocalContext.current
    val tracks by Library.tracks.collectAsState()
    val list = tracks.filter { it.id.startsWith("dl:") }.sortedByDescending { it.dateAdded }.take(20)
    if (list.isEmpty()) return
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.clickable { LibraryUi.segment.value = LibSegment.Downloads }) {
        SectionTitle("Downloads", Modifier.weight(1f))
        Icon(Icons.Filled.ChevronRight, "Open Downloads", tint = Gray, modifier = Modifier.padding(end = 16.dp))
    }
    LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        itemsIndexed(list, key = { _, t -> t.id }) { i, t ->
            Column(Modifier.width(140.dp).clickable { Playback.play(ctx, list, i) }) {
                Cover(t, Modifier.size(140.dp))
                Text(t.title, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                Text(DownloadKinds.label(t), color = Gray, fontSize = 12.sp, maxLines = 1)
            }
        }
    }
}

// ---- Speed and sleep timer (Now Playing) ----

object SleepTimer {
    val endsAt = MutableStateFlow(0L)          // 0 = off; -1 = end of this item
    private var job: kotlinx.coroutines.Job? = null
    fun set(ctx: Context, minutes: Int) {
        job?.cancel()
        if (minutes == 0) { endsAt.value = 0; return }
        if (minutes < 0) { endsAt.value = -1; Playback.player(ctx).pauseAtEndOfMediaItems = true; return }
        Playback.player(ctx).pauseAtEndOfMediaItems = false
        endsAt.value = System.currentTimeMillis() + minutes * 60_000L
        job = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Main).launch {
            delay(minutes * 60_000L)
            val p = Playback.player(ctx)
            for (i in 10 downTo 1) { p.volume = i / 10f; delay(300) }   // gentle fade
            p.pause(); p.volume = 1f; endsAt.value = 0
        }
    }
}

@Composable
fun SpeedAndSleepRow(t: Track) {
    val ctx = LocalContext.current
    var speed by remember(t.id) { mutableFloatStateOf(Playback.player(ctx).playbackParameters.speed) }
    var speedMenu by remember { mutableStateOf(false) }
    var sleepMenu by remember { mutableStateOf(false) }
    val sleepEnds by SleepTimer.endsAt.collectAsState()
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(sleepEnds) { while (sleepEnds > 0) { now = System.currentTimeMillis(); delay(1000) } }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box {
            AssistChip(onClick = { speedMenu = true }, label = { Text(if (speed == 1f) "1×" else "%.2g×".format(speed), color = Color.White) },
                leadingIcon = { Icon(Icons.Filled.Speed, null, tint = Color.White, modifier = Modifier.size(16.dp)) })
            DropdownMenu(expanded = speedMenu, onDismissRequest = { speedMenu = false }, modifier = Modifier.background(Surface2)) {
                listOf(0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f).forEach { s ->
                    DropdownMenuItem(text = { Text((if (s == 1f) "1×" else "%.2g×".format(s)) + if (s == speed) "  ✓" else "", color = Color.White) },
                        onClick = { speed = s; Playback.setSpeed(ctx, t, s); speedMenu = false })
                }
            }
        }
        Box {
            val label = when {
                sleepEnds == -1L -> "End of item"
                sleepEnds > 0 -> Util.fmt((sleepEnds - now).coerceAtLeast(0))
                else -> "Sleep"
            }
            AssistChip(onClick = { sleepMenu = true }, label = { Text(label, color = Color.White) },
                leadingIcon = { Icon(Icons.Filled.Bedtime, null, tint = Color.White, modifier = Modifier.size(16.dp)) })
            DropdownMenu(expanded = sleepMenu, onDismissRequest = { sleepMenu = false }, modifier = Modifier.background(Surface2)) {
                listOf(15, 30, 45, 60).forEach { m -> DropdownMenuItem(text = { Text("$m minutes", color = Color.White) }, onClick = { SleepTimer.set(ctx, m); sleepMenu = false }) }
                DropdownMenuItem(text = { Text("End of this chapter/episode", color = Color.White) }, onClick = { SleepTimer.set(ctx, -1); sleepMenu = false })
                if (sleepEnds != 0L) DropdownMenuItem(text = { Text("Turn off", color = Gray) }, onClick = { SleepTimer.set(ctx, 0); sleepMenu = false })
            }
        }
    }
}

// ---- Audiobooks ----

@Composable
fun AudiobooksScreen() {
    val ctx = LocalContext.current
    var open by remember { mutableStateOf<FreeMusic.Book?>(null) }
    open?.let { b ->
        androidx.activity.compose.BackHandler { open = null }
        AudiobookScreen(b, onBack = { open = null }); return
    }
    val offline by Offline.state.collectAsState()
    var arabic by remember { mutableStateOf(Prefs.getString("ab_lang") == "ar") }
    var q by remember { mutableStateOf("") }
    var searched by remember { mutableStateOf("") }
    var books by remember { mutableStateOf<List<FreeMusic.Book>?>(null) }
    val tracks by Library.tracks.collectAsState()
    val hist by History.state.collectAsState()
    // Books you started: the newest chapter you played of each book (resume where you left off).
    val started = remember(hist.size) { History.recent(60).map { it.first }.filter { it.id.startsWith("fm:LibriVox") || it.album.isNotBlank() && Audiobooks.isBookTrack(it) }.distinctBy { it.album }.take(10) }
    LaunchedEffect(arabic, searched, offline) {
        if (offline) { books = emptyList(); return@LaunchedEffect }
        books = null
        books = Audiobooks.browse(if (arabic) "ar" else "en", searched)
    }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            OutlinedTextField(value = q, onValueChange = { q = it }, singleLine = true, placeholder = { Text("Search audiobooks") },
                leadingIcon = { Icon(Icons.Filled.Search, null) },
                trailingIcon = { if (q.isNotEmpty()) IconButton(onClick = { q = ""; searched = "" }) { Icon(Icons.Filled.Clear, "Clear") } },
                keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Search),
                keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { searched = q.trim() }),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Color.White, cursorColor = Color.White))
            Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(false to "English", true to "العربية").forEach { (ar, label) ->
                    FilterChip(selected = arabic == ar, onClick = { arabic = ar; Prefs.putString("ab_lang", if (ar) "ar" else "en") }, label = { Text(label) },
                        colors = FilterChipDefaults.filterChipColors(containerColor = Surface2, labelColor = Color.White,
                            selectedContainerColor = Color.White, selectedLabelColor = Black), border = null)
                }
            }
        }
        if (started.isNotEmpty()) item {
            SectionTitle("Continue listening")
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                itemsIndexed(started, key = { _, t -> t.id }) { _, t ->
                    Column(Modifier.width(140.dp).clickable { Playback.play(ctx, listOf(t), 0) }) {
                        Cover(t, Modifier.size(140.dp))
                        Text(t.album.ifBlank { t.title }, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                        Text(t.title, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        val saved = tracks.filter { it.id.startsWith("dl:") && DownloadKinds.label(it) == "Audiobook" }
        if (saved.isNotEmpty()) item {
            SectionTitle("Saved audiobooks")
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                itemsIndexed(saved, key = { _, t -> t.id }) { i, t ->
                    Column(Modifier.width(140.dp).clickable { Playback.play(ctx, saved, i) }) {
                        Cover(t, Modifier.size(140.dp))
                        Text(t.title, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                    }
                }
            }
        }
        item {
            SectionTitle(if (searched.isNotBlank()) "Results for “$searched”" else if (arabic) "كتب مسموعة" else "Popular audiobooks")
            when {
                offline -> Text("Offline mode is on: browsing needs the internet. Saved audiobooks still play.", color = Gray, modifier = Modifier.padding(16.dp))
                books == null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp), color = Color.White, trackColor = Surface3)
                books!!.isEmpty() -> Text("No audiobooks found.", color = Gray, modifier = Modifier.padding(16.dp))
            }
        }
        itemsIndexed(books ?: emptyList(), key = { _, b -> b.id }) { _, b ->
            Row(Modifier.fillMaxWidth().clickable { open = b }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                CoverImage(b.art, b.title, Modifier.size(64.dp), 6.dp)
                Column(Modifier.weight(1f).padding(start = 12.dp)) {
                    Text(b.title, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(listOf(b.author, b.total).filter { it.isNotBlank() }.joinToString(" • "), color = Gray, fontSize = 12.sp, maxLines = 1)
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun AudiobookScreen(b: FreeMusic.Book, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var items by remember(b.id) { mutableStateOf<List<FreeMusic.Item>?>(null) }
    LaunchedEffect(b.id) { items = Audiobooks.chapters(b) }
    val tracks = items?.map { it.track } ?: emptyList()
    val hist by History.state.collectAsState()
    // Resume: the last chapter played in this book, at its saved position.
    val resumeIndex = tracks.indices.maxByOrNull { hist[tracks[it].id]?.lastPlayed ?: 0L }?.takeIf { hist[tracks[it].id] != null }
    val free = items?.firstOrNull()?.let { FreeMusic.isFreeLicence(it.license, it.licenseUrl) } ?: false
    fun save(it: FreeMusic.Item) {
        Downloader.start(ctx, it.track.uri, it.track.title, b.author, b.title + " (audiobook)", it.track.artUrl, catalog = it.track)
    }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { CoverImage(b.art, b.title, Modifier.size(200.dp), 10.dp) }
            Text(b.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp))
            if (b.author.isNotBlank()) Text(b.author, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 16.dp))
            Text(listOf(b.total, b.license).filter { it.isNotBlank() }.joinToString(" · "), color = Gray, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            if (b.description.isNotBlank()) Text(b.description, color = Gray, fontSize = 13.sp, maxLines = 6, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            Row(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(onClick = { if (tracks.isNotEmpty()) Playback.play(ctx, tracks, resumeIndex ?: 0) }, enabled = tracks.isNotEmpty(),
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) {
                    Icon(Icons.Filled.PlayArrow, null); Text(if (resumeIndex != null) "Resume" else "Play")
                }
                if (free) OutlinedButton(onClick = {
                    items?.forEach { save(it) }; Toast.makeText(ctx, "Saving ${tracks.size} chapters to Downloads…", Toast.LENGTH_SHORT).show()
                }, enabled = tracks.isNotEmpty()) { Icon(Icons.Filled.Download, null, tint = Color.White); Text(" Download book", color = Color.White) }
            }
            if (items == null) LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp), color = Color.White, trackColor = Surface3)
            else if (items!!.isEmpty()) Text("No playable chapters.", color = Gray, modifier = Modifier.padding(16.dp))
        }
        itemsIndexed(items ?: emptyList(), key = { _, it -> it.track.id }) { i, it ->
            val part = History.partial(hist[it.track.id])
            TrackRow(it.track, tracks, i, subtitle = listOf("Chapter ${i + 1}", if (it.track.durationMs > 0) Util.fmt(it.track.durationMs) else "",
                if (part > 0f) "${(part * 100).toInt()}% heard" else "").filter { s -> s.isNotBlank() }.joinToString(" • ")) {
                if (FreeMusic.isFreeLicence(it.license, it.licenseUrl)) DownloadButton(it.track.uri) { save(it) }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun OfflineAndContentSettings() {
    val offline by Offline.state.collectAsState()
    var islamic by remember { mutableStateOf(ContentFilter.showIslamic) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.AirplanemodeActive, null, tint = Color.White)
        Column(Modifier.weight(1f).padding(start = 16.dp)) {
            Text("Offline mode (battery saver)", color = Color.White)
            Text("No internet at all: no lyrics, covers, radio, podcasts, Free Music or update checks. Only your Library and Downloads show; the visualizer stops. Saved lyrics still show.", color = Gray, fontSize = 12.sp)
        }
        Switch(checked = offline, onCheckedChange = { Offline.set(it) }, colors = SwitchDefaults.colors(checkedThumbColor = Black, checkedTrackColor = Color.White))
    }
    Text("Content", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 16.dp, top = 8.dp))
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.Visibility, null, tint = Color.White)
        Column(Modifier.weight(1f).padding(start = 16.dp)) {
            Text("Show Islamic content", color = Color.White)
            Text("Off: Quran and Islamic stations and items are hidden from Radio, Featured Egypt, Free Music, Audiobooks, search and Android Auto. Applies the next time a list loads.", color = Gray, fontSize = 12.sp)
        }
        Switch(checked = islamic, onCheckedChange = { islamic = it; ContentFilter.showIslamic = it }, colors = SwitchDefaults.colors(checkedThumbColor = Black, checkedTrackColor = Color.White))
    }
}
