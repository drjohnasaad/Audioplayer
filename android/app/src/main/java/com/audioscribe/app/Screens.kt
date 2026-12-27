package com.audioscribe.app

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.launch
import java.util.Calendar

private fun greeting(): String = when (Calendar.getInstance().get(Calendar.HOUR_OF_DAY)) {
    in 5..11 -> "Good morning"; in 12..17 -> "Good afternoon"; else -> "Good evening"
}

private fun themeIcon(theme: String) = when (theme) {
    "Faith & Worship" -> Icons.Filled.Church
    "Arabic Music" -> Icons.Filled.Language
    "Kids & Family" -> Icons.Filled.ChildCare
    "Talks & Podcasts" -> Icons.Filled.Podcasts
    "Learning" -> Icons.Filled.School
    "Health & Medicine" -> Icons.Filled.LocalPharmacy
    "Rock & Alternative" -> Icons.Filled.ElectricBolt
    "Hip-Hop & R&B" -> Icons.Filled.Mic
    "Chill & Instrumental" -> Icons.Filled.Spa
    "Voice Notes" -> Icons.Filled.KeyboardVoice
    else -> Icons.Filled.Star
}

@Composable
fun HomeScreen(onAlbum: (String) -> Unit, onRecent: () -> Unit) {
    val ctx = LocalContext.current
    val tracks by Library.tracks.collectAsState()
    val favs by Library.favorites.collectAsState()
    val lyricKeys by Library.lyricsFound.collectAsState()
    val loading by Library.loading.collectAsState()
    var theme by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    val themes = remember(tracks) { tracks.map { Library.theme(it) }.distinct().sortedBy { Library.themeOrder.indexOf(it) } }
    val shown = remember(tracks, theme) { if (theme == null) tracks else tracks.filter { Library.theme(it) == theme } }
    val hist by History.state.collectAsState()
    val recent = remember(tracks, hist.size, hist.values.maxOfOrNull { it.lastPlayed }) { History.recent(30).map { it.first } }
    val recentShown = recent.filter { r -> theme == null || Library.theme(r) == theme }
    val quick = remember(shown, recentShown) {
        (recentShown.filter { r -> shown.any { it.id == r.id } } + shown.sortedByDescending { it.dateAdded }).distinct().take(6)
    }
    val favList = shown.filter { it.id in favs }
    val lyricList = shown.filter { it.key in lyricKeys }
    val albums = remember(shown) { shown.filter { it.album.isNotBlank() }.groupBy { it.album }.toList().sortedByDescending { it.second.size } }

    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(greeting(), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                IconButton(onClick = { scope.launch { Library.scan(ctx, MainActivity.hasAudioPermission(ctx)) } }) {
                    Icon(Icons.Filled.Refresh, "Rescan library", tint = Color.White)
                }
            }
        }
        if (themes.isNotEmpty()) item {
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                item { Chip("All", Icons.Filled.Apps, theme == null) { theme = null } }
                items(themes) { th -> Chip(th, themeIcon(th), theme == th) { theme = if (theme == th) null else th } }
            }
        }
        if (tracks.isEmpty()) item {
            Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Filled.LibraryMusic, null, tint = DimGray, modifier = Modifier.size(64.dp))
                Spacer(Modifier.height(12.dp))
                Text(if (loading) "Scanning your music…" else "No audio found yet", color = Color.White, fontSize = 18.sp)
                Text("Allow access to music, or download audio in the Online tab.", color = Gray, fontSize = 14.sp)
            }
        }
        if (quick.isNotEmpty()) item {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                quick.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEach { t ->
                            Row(
                                Modifier.weight(1f).height(56.dp).clip(RoundedCornerShape(6.dp)).background(Surface2)
                                    .clickable { Playback.play(ctx, quick, quick.indexOf(t)) },
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Cover(t, Modifier.size(56.dp), 0)
                                Text(t.title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2,
                                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 8.dp))
                            }
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
        if (recentShown.isNotEmpty()) item { CardRow("Recently played", recentShown, onSeeAll = onRecent) }
        if (favList.isNotEmpty()) item { CardRow("Favorites", favList) }
        if (shown.isNotEmpty()) item { CardRow("Songs", shown.sortedByDescending { it.dateAdded }.take(30)) }
        if (albums.isNotEmpty()) item {
            SectionTitle("Albums")
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                items(albums.take(30)) { (name, list) ->
                    Column(Modifier.width(140.dp).clickable { onAlbum(name) }) {
                        Cover(list.first(), Modifier.size(140.dp))
                        Text(name, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                        Text("${list.size} songs", color = Gray, fontSize = 12.sp)
                    }
                }
            }
        }
        if (lyricList.isNotEmpty()) item { CardRow("Lyrics found", lyricList) }
        if (shown.isNotEmpty()) {
            item { SectionTitle("All songs (${shown.size})") }
            itemsIndexed(shown, key = { _, t -> t.id }) { i, t -> TrackRow(t, shown, i) }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
private fun Chip(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector, selected: Boolean, onClick: () -> Unit) {
    FilterChip(
        selected = selected, onClick = onClick, label = { Text(label) },
        leadingIcon = { Icon(icon, null, modifier = Modifier.size(16.dp)) },
        colors = FilterChipDefaults.filterChipColors(
            containerColor = Surface2, labelColor = Color.White, iconColor = Gray,
            selectedContainerColor = Color.White, selectedLabelColor = Black, selectedLeadingIconColor = Black,
        ),
        border = null,
    )
}

@Composable
private fun CardRow(title: String, list: List<Track>, onSeeAll: (() -> Unit)? = null) {
    val ctx = LocalContext.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        SectionTitle(title, Modifier.weight(1f))
        if (onSeeAll != null) TextButton(onClick = onSeeAll) {
            Text("See all", color = Gray); Icon(Icons.Filled.ChevronRight, "See all", tint = Gray)
        }
    }
    LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        itemsIndexed(list, key = { _, t -> t.id }) { i, t ->
            Column(Modifier.width(140.dp).clickable { Playback.play(ctx, list, i) }) {
                Cover(t, Modifier.size(140.dp))
                Text(t.title, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
                Text(t.artist, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
fun AlbumScreen(name: String, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val tracks by Library.tracks.collectAsState()
    val list = remember(tracks, name) { tracks.filter { it.album == name } }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            }
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                if (list.isNotEmpty()) Cover(list.first(), Modifier.size(220.dp))
                Text(name, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Button(onClick = { Playback.play(ctx, list, 0) }, colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) {
                        Icon(Icons.Filled.PlayArrow, null); Text("Play")
                    }
                    OutlinedButton(onClick = { val s = list.shuffled(); Playback.play(ctx, s, 0) }) {
                        Icon(Icons.Filled.Shuffle, null, tint = Color.White); Text(" Shuffle", color = Color.White)
                    }
                }
            }
        }
        itemsIndexed(list) { i, t -> TrackRow(t, list, i) }
    }
}

@Composable
fun SearchScreen() {
    var q by rememberSaveable { mutableStateOf("") }
    val tracks by Library.tracks.collectAsState()
    val results = remember(q, tracks) { Library.search(q) }
    val focus = remember { FocusRequester() }
    val kb = LocalSoftwareKeyboardController.current
    LaunchedEffect(Unit) { focus.requestFocus(); kb?.show() }
    Column(Modifier.fillMaxSize().background(Black)) {
        Text("Search", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(16.dp))
        TextField(
            value = q, onValueChange = { q = it },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).focusRequester(focus),
            placeholder = { Text("Songs, artists or lyrics") },
            leadingIcon = { Icon(Icons.Filled.Search, null) },
            trailingIcon = { if (q.isNotEmpty()) IconButton(onClick = { q = "" }) { Icon(Icons.Filled.Clear, "Clear") } },
            singleLine = true, shape = RoundedCornerShape(8.dp),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { kb?.hide() }),
            colors = TextFieldDefaults.colors(
                focusedContainerColor = Color.White, unfocusedContainerColor = Color.White, focusedTextColor = Black, unfocusedTextColor = Black,
                focusedLeadingIconColor = Black, unfocusedLeadingIconColor = Black, focusedTrailingIconColor = Black, unfocusedTrailingIconColor = Black,
                focusedPlaceholderColor = DimGray, unfocusedPlaceholderColor = DimGray, cursorColor = Black,
                focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent,
            ),
        )
        Spacer(Modifier.height(8.dp))
        if (q.isNotBlank() && results.isEmpty()) Text("No matches for \"$q\"", color = Gray, modifier = Modifier.padding(16.dp))
        LazyColumn {
            itemsIndexed(results, key = { _, t -> t.id }) { i, t ->
                val lyricHit = !t.title.contains(q, true) && !t.artist.contains(q, true) && !t.album.contains(q, true)
                TrackRow(t, results, i, subtitle = if (lyricHit) "Lyrics match • ${t.artist}" else null)
            }
        }
    }
}

@Composable
fun OnlineScreen() {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var term by rememberSaveable { mutableStateOf("") }
    var link by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Podcast>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    var open by remember { mutableStateOf<Podcast?>(null) }
    var episodes by remember { mutableStateOf<List<Episode>>(emptyList()) }
    val jobs by Downloader.jobs.collectAsState()
    val kb = LocalSoftwareKeyboardController.current

    open?.let { p ->
        LaunchedEffect(p) { busy = true; episodes = Podcasts.episodes(p); busy = false }
        LazyColumn(Modifier.fillMaxSize().background(Black)) {
            item {
                IconButton(onClick = { open = null; episodes = emptyList() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
                Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    AsyncImage(p.artUrl, null, Modifier.size(96.dp).clip(RoundedCornerShape(8.dp)), contentScale = ContentScale.Crop)
                    Column(Modifier.padding(start = 12.dp)) {
                        Text(p.name, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                        Text(p.author, color = Gray)
                    }
                }
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp), color = Color.White)
                if (!busy && episodes.isEmpty()) Text("Couldn't load episodes from this feed.", color = Gray, modifier = Modifier.padding(16.dp))
            }
            itemsIndexed(episodes) { i, e ->
                val tracks = remember(episodes) { episodes.map { Podcasts.asTrack(p, it) } }
                Row(Modifier.fillMaxWidth().clickable { Playback.play(ctx, tracks, i) }.padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.PlayCircle, "Play", tint = Color.White, modifier = Modifier.size(36.dp))
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(e.title, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(listOf(e.date, if (e.durationMs > 0) Util.fmt(e.durationMs) else "").filter { it.isNotBlank() }.joinToString(" • "), color = Gray, fontSize = 12.sp)
                    }
                    IconButton(onClick = {
                        val msg = Downloader.start(ctx, e.audioUrl, e.title, p.name, p.name, e.artUrl)
                        Toast.makeText(ctx, msg ?: "Downloading for offline…", Toast.LENGTH_SHORT).show()
                    }) { Icon(Icons.Filled.Download, "Download episode", tint = Color.White) }
                }
            }
        }
        return
    }

    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Text("Online", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(16.dp))
            Text("Podcasts", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 16.dp))
            OutlinedTextField(
                value = term, onValueChange = { term = it }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(16.dp),
                placeholder = { Text("Search podcasts") }, leadingIcon = { Icon(Icons.Filled.Podcasts, null) },
                trailingIcon = {
                    IconButton(onClick = { kb?.hide(); scope.launch { busy = true; results = Podcasts.search(term); busy = false } }) { Icon(Icons.Filled.Search, "Search") }
                },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { kb?.hide(); scope.launch { busy = true; results = Podcasts.search(term); busy = false } }),
            )
            if (busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = 16.dp), color = Color.White)
        }
        items(results) { p ->
            Row(Modifier.fillMaxWidth().clickable { open = p }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                AsyncImage(p.artUrl, null, Modifier.size(56.dp).clip(RoundedCornerShape(6.dp)), contentScale = ContentScale.Crop)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(p.name, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(p.author, color = Gray, fontSize = 12.sp, maxLines = 1)
                }
                Icon(Icons.Filled.ChevronRight, null, tint = Gray)
            }
        }
        item {
            HorizontalDivider(Modifier.padding(vertical = 16.dp), color = Surface3)
            Text("Download from link", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 16.dp))
            Text("Direct audio links, Dropbox and Google Drive share links. YouTube and Spotify aren't supported.", color = Gray, fontSize = 13.sp,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            OutlinedTextField(
                value = link, onValueChange = { link = it }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(16.dp),
                placeholder = { Text("https://…") }, leadingIcon = { Icon(Icons.Filled.Link, null) },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
            )
            Button(
                onClick = {
                    kb?.hide()
                    val msg = Downloader.start(ctx, link.trim())
                    Toast.makeText(ctx, msg ?: "Download started", Toast.LENGTH_LONG).show()
                    if (msg == null) link = ""
                },
                modifier = Modifier.padding(horizontal = 16.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black),
            ) { Icon(Icons.Filled.Download, null); Text(" Download") }
        }
        if (jobs.isNotEmpty()) item { SectionTitle("Downloads") }
        items(jobs.values.toList().reversed()) { j ->
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(when { j.error != null -> Icons.Filled.ErrorOutline; j.done -> Icons.Filled.DownloadDone; else -> Icons.Filled.Downloading },
                    null, tint = Color.White)
                Column(Modifier.weight(1f).padding(start = 12.dp)) {
                    Text(j.name, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    when {
                        j.error != null -> Text(j.error, color = Gray, fontSize = 12.sp)
                        j.done -> Text("Saved to your library", color = Gray, fontSize = 12.sp)
                        else -> LinearProgressIndicator(progress = { j.progress }, modifier = Modifier.fillMaxWidth().padding(top = 4.dp), color = Color.White, trackColor = Surface3)
                    }
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun SettingsScreen(onSound: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var email by remember { mutableStateOf(Prefs.myMemoryEmail) }
    var wave by remember { mutableStateOf(Prefs.showWave) }
    val tracks by Library.tracks.collectAsState()
    val lyr by Library.lyricsFound.collectAsState()
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Text("Settings", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(16.dp))
            SettingRow(Icons.Filled.Equalizer, "Sound", "Equalizer, bass boost, 3D, volume boost") { onSound() }
            SettingRow(Icons.Filled.Refresh, "Rescan library", "${tracks.size} songs • ${lyr.size} with lyrics") {
                scope.launch { Library.scan(ctx, MainActivity.hasAudioPermission(ctx)); Toast.makeText(ctx, "Library updated", Toast.LENGTH_SHORT).show() }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.GraphicEq, null, tint = Color.White)
                Column(Modifier.weight(1f).padding(start = 16.dp)) {
                    Text("Sound wave in player", color = Color.White)
                    Text("Needs microphone permission (Android's audio visualizer rule). Nothing is recorded.", color = Gray, fontSize = 12.sp)
                }
                Switch(checked = wave, onCheckedChange = { wave = it; Prefs.showWave = it },
                    colors = SwitchDefaults.colors(checkedThumbColor = Black, checkedTrackColor = Color.White))
            }
            HorizontalDivider(color = Surface3)
            Text("Translation", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(16.dp))
            OutlinedTextField(
                value = email, onValueChange = { email = it; Prefs.myMemoryEmail = it.trim() }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                label = { Text("Email for MyMemory (optional)") }, leadingIcon = { Icon(Icons.Filled.Email, null) },
                keyboardOptions = KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Email),
            )
            Text("Lyrics are translated to Arabic on your phone with Google ML Kit (free, unlimited, works offline after a one-time ~30 MB download). MyMemory is only a backup; an email raises its daily limit.",
                color = Gray, fontSize = 12.sp, modifier = Modifier.padding(16.dp))
            HorizontalDivider(color = Surface3)
            SettingRow(Icons.Filled.DeleteSweep, "Clear artwork cache", "Covers are fetched again") {
                Dirs.art.listFiles()?.forEach { it.delete() }; Toast.makeText(ctx, "Artwork cache cleared", Toast.LENGTH_SHORT).show()
            }
            SettingRow(Icons.Filled.Lyrics, "Clear lyrics cache", "Lyrics and translations are fetched again") {
                Dirs.lyrics.listFiles()?.forEach { it.delete() }
                scope.launch { Library.scan(ctx, MainActivity.hasAudioPermission(ctx)) }
                Toast.makeText(ctx, "Lyrics cache cleared", Toast.LENGTH_SHORT).show()
            }
            SettingRow(Icons.Filled.Info, "About", "AudioScribe for Android 1.0 • lyrics: LRCLIB • covers: iTunes, Deezer") {}
        }
    }
}


@Composable
private fun SettingRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Color.White)
        Column(Modifier.padding(start = 16.dp)) {
            Text(title, color = Color.White)
            Text(sub, color = Gray, fontSize = 12.sp)
        }
    }
}

@Composable
fun RecentScreen(onBack: () -> Unit) {
    val tracks by Library.tracks.collectAsState()
    val hist by History.state.collectAsState()
    val list = remember(tracks, hist) { History.recent(200) }
    val queue = list.map { it.first }
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
                Icon(Icons.Filled.History, null, tint = Color.White)
                Text("  Recently played", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                IconButton(onClick = { History.clear() }) { Icon(Icons.Filled.DeleteSweep, "Clear history", tint = Gray) }
            }
            if (list.isEmpty()) Text("Nothing played yet.", color = Gray, modifier = Modifier.padding(16.dp))
        }
        itemsIndexed(list, key = { _, p -> p.first.id }) { i, (t, at) ->
            val resume = History.resumePosition(t)
            val sub = listOf(t.artist, ago(at), if (resume > 0) "resume at ${Util.fmt(resume)}" else "").filter { it.isNotBlank() }.joinToString(" • ")
            TrackRow(t, queue, i, subtitle = sub)
        }
    }
}

private fun ago(ms: Long): String {
    val m = (System.currentTimeMillis() - ms) / 60000
    return when { m < 1 -> "just now"; m < 60 -> "${m} min ago"; m < 1440 -> "${m / 60} h ago"; m < 2880 -> "yesterday"; else -> "${m / 1440} days ago" }
}
