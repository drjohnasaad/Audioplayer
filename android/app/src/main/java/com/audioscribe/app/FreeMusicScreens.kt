package com.audioscribe.app

import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/** An album / book / playlist screen: big header art and a track list. */
data class FmCollection(
    val key: String, val title: String, val subtitle: String, val art: String?, val about: String,
    val page: String?, val load: suspend () -> List<FreeMusic.Item>,
)

private fun archiveCollection(a: FreeMusic.ArchiveItem) = FmCollection("ia:" + a.id, a.title, a.creator,
    a.art, "Internet Archive · " + (FreeMusic.licenseName(a.licenseUrl) ?: "licence on item page"), a.page) { FreeMusic.archiveFiles(a) }

private fun bookCollection(b: FreeMusic.Book) = FmCollection("lv:" + b.id, b.title, b.author, b.art,
    listOf("LibriVox", b.total, "Public Domain").filter { it.isNotBlank() }.joinToString(" · "), b.page) { Audiobooks.chapters(b) }

private fun mixCollection(title: String, items: List<FreeMusic.Item>) = FmCollection("cc:$title", title, "ccMixter",
    null, "Creative Commons music from ccMixter. Credit the artist when you reuse it.", "https://ccmixter.org") { items }

/** Shelves on the Free Music home (same catalogs and picks as the iPhone app). */
private val archiveShelves = listOf("Popular on the Archive" to "music", "Jazz 78s" to "jazz", "Hymns & Worship" to "hymn",
    "Classical" to "classical", "Arabic" to "arabic", "Live Concerts" to "grateful dead")
private val mixShelves = listOf("Chill" to "chill", "Worship" to "worship", "Instrumental" to "instrumental", "Piano" to "piano", "Ambient" to "ambient", "Hip hop" to "hip_hop")
private val bookShelf = listOf("bible", "alice", "sherlock", "pilgrim")

@Composable
fun FreeMusicScreen() {
    var open by remember { mutableStateOf<FmCollection?>(null) }
    var autoplay by remember { mutableStateOf(-1) }
    open?.let { c ->
        BackHandler { open = null }
        CollectionScreen(c, autoplay, onBack = { open = null; autoplay = -1 })
        return
    }
    FreeMusicHome(onOpen = { c, i -> autoplay = i; open = c })
}

private object FmCache {   // shelves stay loaded while the app runs
    val archive = mutableStateMapOf<String, List<FreeMusic.ArchiveItem>>()
    val christian = mutableStateMapOf<String, List<FreeMusic.ArchiveItem>>()
    val mixes = mutableStateMapOf<String, List<FreeMusic.Item>>()
    var books by mutableStateOf<List<FreeMusic.Book>?>(null)
    var arabicBooks by mutableStateOf<List<FreeMusic.Book>?>(null)
}

@Composable
private fun FreeMusicHome(onOpen: (FmCollection, Int) -> Unit) {
    val kb = LocalSoftwareKeyboardController.current
    var q by rememberSaveable { mutableStateOf("") }
    var searched by rememberSaveable { mutableStateOf("") }
    var sArchive by remember { mutableStateOf<List<FreeMusic.ArchiveItem>?>(null) }
    var sMix by remember { mutableStateOf<List<FreeMusic.Item>?>(null) }
    var sBooks by remember { mutableStateOf<List<FreeMusic.Book>?>(null) }

    LaunchedEffect(Unit) {
        coroutineScope {
            archiveShelves.filter { it.first !in FmCache.archive }.forEach { (t, query) ->
                async { FmCache.archive[t] = FreeMusic.archiveSearch(query, popular = true) }
            }
            FreeMusic.christianShelves.filter { it.first !in FmCache.christian }.forEach { (t, query) ->
                async { FmCache.christian[t] = FreeMusic.archiveQuery(query, popular = true) }
            }
            mixShelves.filter { it.first !in FmCache.mixes }.forEach { (t, tag) -> async { FmCache.mixes[t] = FreeMusic.ccmixter("", tag) } }
            if (FmCache.arabicBooks == null) async { FmCache.arabicBooks = Audiobooks.archiveBooks("ar", "") }
            if (FmCache.books == null) async {
                FmCache.books = bookShelf.map { async { FreeMusic.librivox(it).take(6) } }.awaitAll().flatten().distinctBy { it.id }
            }
        }
    }
    LaunchedEffect(searched) {
        if (searched.isBlank()) return@LaunchedEffect
        sArchive = null; sMix = null; sBooks = null
        coroutineScope {
            async { sArchive = FreeMusic.archiveSearch(searched) }
            async { sMix = FreeMusic.ccmixter(searched, "") }
            async { sBooks = FreeMusic.librivox(searched) }
        }
    }

    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Text("Free Music", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 16.dp, top = 16.dp, end = 16.dp))
            Text("Free and legal: Internet Archive, ccMixter and LibriVox. Stream it, or save it to your library.", color = Gray, fontSize = 13.sp,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            OutlinedTextField(
                value = q, onValueChange = { q = it }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                placeholder = { Text("Search free music and audiobooks") }, leadingIcon = { Icon(Icons.Filled.Search, null) },
                trailingIcon = { if (q.isNotEmpty()) IconButton(onClick = { q = ""; searched = "" }) { Icon(Icons.Filled.Clear, "Clear") } },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { kb?.hide(); searched = q.trim() }),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Color.White, cursorColor = Color.White),
            )
        }
        if (searched.isNotBlank()) {
            item {
                Shelf("Albums", sArchive) { a -> AlbumTile(a.art, a.title, a.creator) { onOpen(archiveCollection(a), -1) } }
                Shelf("Creative Commons tracks", sMix, onSeeAll = { onOpen(mixCollection("“$searched” on ccMixter", sMix!!), -1) }) { it ->
                    val list = sMix ?: emptyList()
                    AlbumTile(it.track.artUrl, it.track.title, it.track.artist) { onOpen(mixCollection("“$searched” on ccMixter", list), list.indexOf(it)) }
                }
                Shelf("Audiobooks", sBooks) { b -> AlbumTile(b.art, b.title, b.author) { onOpen(bookCollection(b), -1) } }
                if (sArchive?.isEmpty() == true && sMix?.isEmpty() == true && sBooks?.isEmpty() == true)
                    Text("Nothing found for “$searched”.", color = Gray, modifier = Modifier.padding(16.dp))
            }
        } else {
            item { val (t, _) = archiveShelves[0]; Shelf(t, FmCache.archive[t]) { a -> AlbumTile(a.art, a.title, a.creator) { onOpen(archiveCollection(a), -1) } } }
            FreeMusic.christianShelves.forEach { (t, _) ->
                item(key = "xn$t") { Shelf(t, FmCache.christian[t]) { a -> AlbumTile(a.art, a.title, a.creator) { onOpen(archiveCollection(a), -1) } } }
            }
            item { val (t, _) = mixShelves[0]; MixShelf(t, FmCache.mixes[t], onOpen) }
            item { Shelf("Audiobooks", FmCache.books, onSeeAll = { LibraryUi.segment.value = LibSegment.Audiobooks; UiBus.goLibrary?.invoke() }) { b -> AlbumTile(b.art, b.title, b.author) { onOpen(bookCollection(b), -1) } } }
            item { Shelf("Arabic Audiobooks · كتب صوتية", FmCache.arabicBooks) { b -> AlbumTile(b.art, b.title, b.author) { onOpen(bookCollection(b), -1) } } }
            archiveShelves.drop(1).forEachIndexed { i, (t, _) ->
                item(key = "ia$t") { Shelf(t, FmCache.archive[t]) { a -> AlbumTile(a.art, a.title, a.creator) { onOpen(archiveCollection(a), -1) } } }
                mixShelves.getOrNull(i + 1)?.let { (m, _) -> item(key = "cc$m") { MixShelf(m, FmCache.mixes[m], onOpen) } }
            }
        }
        item { Spacer(Modifier.height(28.dp)) }
    }
}

@Composable
private fun MixShelf(title: String, list: List<FreeMusic.Item>?, onOpen: (FmCollection, Int) -> Unit) {
    val name = "$title · Creative Commons"
    Shelf(name, list, onSeeAll = { onOpen(mixCollection(name, list!!), -1) }) { it ->
        val l = list ?: emptyList()
        Column(Modifier.width(150.dp).clickable { onOpen(mixCollection(name, l), l.indexOf(it)) }) {
            Cover(it.track, Modifier.size(150.dp), 8, showProgress = false)
            Text(it.track.title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 6.dp))
            Text(it.track.artist, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun CollectionScreen(c: FmCollection, autoplay: Int, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var items by remember(c.key) { mutableStateOf<List<FreeMusic.Item>?>(null) }
    LaunchedEffect(c.key) {
        val l = c.load(); items = l
        if (autoplay in l.indices) Playback.play(ctx, l.map { it.track }, autoplay)
    }
    val tracks = items?.map { it.track } ?: emptyList()
    // header art: the collection's cover, else the first track's (ccMixter playlists use the first cover or the placeholder)
    val headerArt = c.art ?: items?.firstOrNull()?.track?.artUrl
    fun download(it: FreeMusic.Item) {
        val t = it.track
        val msg = Downloader.start(ctx, t.uri, t.title, t.artist, t.album, t.artUrl, catalog = t)
        Toast.makeText(ctx, msg ?: "Saving “${t.title}” to your library…", Toast.LENGTH_SHORT).show()
    }
    LazyColumn(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to tileBrushColor(c.title), 0.45f to Black))) {
        item {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                if (headerArt == null && tracks.isNotEmpty()) Cover(tracks.first(), Modifier.size(230.dp), 10, showProgress = false)
                else CoverImage(headerArt, c.title, Modifier.size(230.dp), 10.dp)
            }
            Text(c.title, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold, maxLines = 3, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp))
            if (c.subtitle.isNotBlank()) Text(c.subtitle, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 16.dp))
            Text(c.about, color = Gray, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            Row(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(onClick = { if (tracks.isNotEmpty()) Playback.play(ctx, tracks, 0) }, enabled = tracks.isNotEmpty(),
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Black)) { Icon(Icons.Filled.PlayArrow, null); Text("Play") }
                OutlinedButton(onClick = { if (tracks.isNotEmpty()) Playback.play(ctx, tracks.shuffled(), 0) }, enabled = tracks.isNotEmpty()) {
                    Icon(Icons.Filled.Shuffle, null, tint = Color.White); Text(" Shuffle", color = Color.White)
                }
                if (c.page != null) IconButton(onClick = { try { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(c.page))) } catch (_: Exception) { } }) {
                    Icon(Icons.Filled.OpenInNew, "Open source page", tint = Gray)
                }
            }
            when {
                items == null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp), color = Color.White, trackColor = Surface3)
                items!!.isEmpty() -> Text("No playable MP3 files here.", color = Gray, modifier = Modifier.padding(16.dp))
            }
        }
        itemsIndexed(items ?: emptyList(), key = { _, it -> it.track.id }) { i, it ->
            TrackRow(it.track, tracks, i, subtitle = listOf(it.track.artist, if (it.track.durationMs > 0) Util.fmt(it.track.durationMs) else "", it.license ?: "")
                .filter { s -> s.isNotBlank() }.joinToString(" • ")) {
                if (FreeMusic.isFreeLicence(it.license, it.licenseUrl)) DownloadButton(it.track.uri) { download(it) }
                else Text("Stream only", color = Gray, fontSize = 11.sp, modifier = Modifier.padding(end = 8.dp))
            }
        }
        item { Spacer(Modifier.height(28.dp)) }
    }
}

private fun tileBrushColor(name: String): Color {
    var hue = ((name.hashCode() ushr 1) % 360).toFloat()
    if (hue in 80f..170f) hue += 120f
    return Color.hsv(hue % 360, 0.40f, 0.32f)
}

/**
 * Download control: arrow -> ring filling with "42%" (tap to cancel) -> checkmark; on failure a red-free error icon
 * with Retry. Without a Content-Length it spins and shows MB so far. State lives in Downloader, so it survives leaving the screen.
 */
@Composable
fun DownloadButton(url: String, onStart: () -> Unit) {
    val ctx = LocalContext.current
    val jobs by Downloader.jobs.collectAsState()
    val key = remember(url) { Downloader.keyFor(url) }
    val j = jobs[key]
    when {
        j != null && j.done -> Icon(Icons.Filled.CheckCircle, "Saved to library", tint = Color.White, modifier = Modifier.padding(12.dp).size(24.dp))
        j != null && j.error != null -> Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.ErrorOutline, null, tint = Gray, modifier = Modifier.size(18.dp))
            TextButton(onClick = { Toast.makeText(ctx, j.error, Toast.LENGTH_SHORT).show(); Downloader.retry(key) }) { Text("Retry", color = Color.White, fontSize = 12.sp) }
        }
        Downloader.isActive(j) -> Box(Modifier.size(48.dp).clickable { Downloader.cancel(key); Toast.makeText(ctx, "Download cancelled", Toast.LENGTH_SHORT).show() },
            contentAlignment = Alignment.Center) {
            if (j!!.progress >= 0f) {
                CircularProgressIndicator(progress = { j.progress }, color = Color.White, trackColor = Surface3, strokeWidth = 2.5.dp, modifier = Modifier.size(38.dp))
                Text("${(j.progress * 100).toInt()}%", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
            } else {
                CircularProgressIndicator(color = Color.White, trackColor = Surface3, strokeWidth = 2.5.dp, modifier = Modifier.size(38.dp))
                Text("%.1f MB".format(j.bytes / 1_048_576.0), color = Color.White, fontSize = 8.sp)
            }
        }
        else -> IconButton(onClick = onStart) { Icon(Icons.Filled.Download, "Save to library", tint = Color.White) }
    }
}
