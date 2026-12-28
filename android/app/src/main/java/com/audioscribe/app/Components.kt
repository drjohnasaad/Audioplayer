package com.audioscribe.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun Cover(t: Track, modifier: Modifier = Modifier, corner: Int = 6, showProgress: Boolean = true) {
    val ctx = LocalContext.current
    val file by produceState<File?>(Artwork.cachedFile(t), t.key) { value = Artwork.get(ctx, t) }
    Box(modifier.clip(RoundedCornerShape(corner.dp)).background(Surface3), contentAlignment = Alignment.Center) {
        val generated = file?.name?.startsWith("gen_") == true
        if (file != null && t.isLive && !generated)   // station logo: whole and centered on a dark tile
            AsyncImage(model = file, contentDescription = t.title, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize(0.8f))
        else if (file != null) AsyncImage(model = file, contentDescription = t.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else Icon(Icons.Filled.MusicNote, null, tint = DimGray)
        if (showProgress) {
            val hist by History.state.collectAsState()
            val frac = History.partial(hist[t.id])
            if (frac > 0f) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Color(0x66000000))) {
                Box(Modifier.fillMaxWidth(frac).fillMaxHeight().background(Color.White))
            }
        }
    }
}

@Composable
fun TrackRow(t: Track, queue: List<Track>, index: Int, subtitle: String? = null, trailing: (@Composable () -> Unit)? = null) {
    val ctx = LocalContext.current
    val current by Playback.current.collectAsState()
    val favs by Library.favorites.collectAsState()
    val playing = current?.id == t.id
    Row(
        Modifier.fillMaxWidth().clickable { Playback.play(ctx, queue, index) }.padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Cover(t, Modifier.size(52.dp), 4)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(t.title, color = Color.White, fontWeight = if (playing) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (playing) { Icon(Icons.Filled.GraphicEq, null, tint = Color.White, modifier = Modifier.size(14.dp)); Spacer(Modifier.width(4.dp)) }
                if (t.id in favs) { Icon(Icons.Filled.Favorite, null, tint = Gray, modifier = Modifier.size(12.dp)); Spacer(Modifier.width(4.dp)) }
                Text(subtitle ?: listOf(t.artist, Util.fmt(t.durationMs)).filter { it.isNotBlank() && it != "0:00" }.joinToString(" • "),
                    color = Gray, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        trailing?.invoke()
    }
}

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) =
    Text(text, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = modifier.padding(horizontal = 16.dp, vertical = 10.dp))

@Composable
fun MiniPlayer(onOpen: () -> Unit) {
    val ctx = LocalContext.current
    val t by Playback.current.collectAsState()
    val playing by Playback.isPlaying.collectAsState()
    val dur by Playback.duration.collectAsState()
    val favs by Library.favorites.collectAsState()
    var pos by remember { mutableLongStateOf(0L) }
    LaunchedEffect(t?.id) { while (true) { pos = Playback.position(ctx); delay(500) } }
    val track = t ?: return
    Column(Modifier.padding(horizontal = 8.dp).clip(RoundedCornerShape(8.dp)).background(Surface2).clickable(onClick = onOpen)) {
        Row(Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Cover(track, Modifier.size(42.dp), 4)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(track.title, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Text(track.artist, color = Gray, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 12.sp)
            }
            IconButton(onClick = { Library.toggleFavorite(track) }) {
                Icon(if (track.id in favs) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder, "Favorite", tint = Color.White)
            }
            IconButton(onClick = { Playback.toggle(ctx) }) {
                Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playing) "Pause" else "Play", tint = Color.White)
            }
        }
        LinearProgressIndicator(
            progress = { if (dur > 0) (pos.toFloat() / dur).coerceIn(0f, 1f) else 0f },
            modifier = Modifier.fillMaxWidth().height(2.dp), color = Color.White, trackColor = Surface3,
        )
    }
}

@Composable
fun RoundIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, desc: String, onClick: () -> Unit) {
    Box(Modifier.size(40.dp).clip(CircleShape).background(Surface3).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, desc, tint = Color.White, modifier = Modifier.size(20.dp))
    }
}

/** App-wide snackbar (Undo) and the system delete-confirmation launcher for device songs (Android 11+). */
object UiBus {
    val snackbar = androidx.compose.material3.SnackbarHostState()
    var deleteLauncher: ((android.content.IntentSender, Track) -> Unit)? = null
    var goLibrary: (() -> Unit)? = null
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main)

    /** Hide the row, offer Undo for a few seconds, then delete: our downloads directly, device songs through Android's own confirmation. */
    fun deleteWithUndo(ctx: android.content.Context, t: Track) {
        Library.hide(t)
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            val r = snackbar.showSnackbar("Deleted “${t.title}”", actionLabel = "Undo", duration = androidx.compose.material3.SnackbarDuration.Short)
            if (r == androidx.compose.material3.SnackbarResult.ActionPerformed) { Library.unhide(t); return@launch }
            when {
                t.id.startsWith("dl:") -> Library.deleteDownload(t)
                t.id.startsWith("ms:") -> {
                    val uri = android.net.Uri.parse(t.uri)
                    if (android.os.Build.VERSION.SDK_INT >= 30) {
                        val pi = android.provider.MediaStore.createDeleteRequest(ctx.contentResolver, listOf(uri))
                        deleteLauncher?.invoke(pi.intentSender, t) ?: Library.unhide(t)
                    } else {
                        val ok = try { ctx.contentResolver.delete(uri, null, null) > 0 } catch (_: Exception) { false }
                        if (!ok) { Library.unhide(t); android.widget.Toast.makeText(ctx, "Android didn't allow deleting this file", android.widget.Toast.LENGTH_LONG).show() }
                    }
                }
                else -> Library.unhide(t)
            }
        }
    }
}

/**
 * Song row with swipes: right = favorite / unfavorite (white heart), left = delete (red trash) with Undo.
 * [onSwipeLeft] overrides delete (e.g. Favorites lists remove the favorite only); null with [allowDelete] = false turns left off.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SwipeRow(
    favorite: Boolean, onFavorite: () -> Unit, onSwipeLeft: (() -> Unit)?, leftLabel: String = "Delete",
    content: @Composable () -> Unit,
) {
    val state = rememberSwipeToDismissBoxState(confirmValueChange = { v ->
        when (v) {
            SwipeToDismissBoxValue.StartToEnd -> { onFavorite(); false }   // snap back
            SwipeToDismissBoxValue.EndToStart -> { onSwipeLeft?.invoke(); false }
            else -> false
        }
    }, positionalThreshold = { it * 0.35f })
    SwipeToDismissBox(
        state = state,
        enableDismissFromStartToEnd = true,
        enableDismissFromEndToStart = onSwipeLeft != null,
        backgroundContent = {
            val dir = state.dismissDirection
            val red = Color(0xFFD32F2F)
            Box(
                Modifier.fillMaxSize().background(
                    when (dir) { SwipeToDismissBoxValue.StartToEnd -> Surface3; SwipeToDismissBoxValue.EndToStart -> red; else -> Color.Transparent }
                ).padding(horizontal = 24.dp),
                contentAlignment = if (dir == SwipeToDismissBoxValue.EndToStart) Alignment.CenterEnd else Alignment.CenterStart,
            ) {
                if (dir == SwipeToDismissBoxValue.StartToEnd)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (favorite) Icons.Outlined.FavoriteBorder else Icons.Filled.Favorite, null, tint = Color.White)
                        Text(if (favorite) "  Unfavorite" else "  Favorite", color = Color.White, fontWeight = FontWeight.SemiBold)
                    }
                else if (dir == SwipeToDismissBoxValue.EndToStart)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("$leftLabel  ", color = Color.White, fontWeight = FontWeight.SemiBold)
                        Icon(if (leftLabel == "Delete") Icons.Filled.Delete else Icons.Filled.HeartBroken, null, tint = Color.White)
                    }
            }
        },
    ) { Box(Modifier.background(Black)) { content() } }
}

/** A library song row with the standard swipes (favorite / delete with Undo). */
@Composable
fun SwipeTrackRow(t: Track, queue: List<Track>, index: Int, subtitle: String? = null, favoritesList: Boolean = false, trailing: (@Composable () -> Unit)? = null) {
    val ctx = LocalContext.current
    val favs by Library.favorites.collectAsState()
    val canDelete = t.id.startsWith("dl:") || t.id.startsWith("ms:")
    SwipeRow(
        favorite = t.id in favs, onFavorite = { Library.toggleFavorite(t) },
        onSwipeLeft = when {
            favoritesList -> ({ Library.toggleFavorite(t) })
            canDelete -> ({ UiBus.deleteWithUndo(ctx, t) })
            else -> null
        },
        leftLabel = if (favoritesList) "Remove" else "Delete",
    ) { TrackRow(t, queue, index, subtitle, trailing) }
}
