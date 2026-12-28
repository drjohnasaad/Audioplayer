package com.audioscribe.app

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.compose.AsyncImagePainter
import coil.request.ImageRequest

/** Shared Spotify-style gallery pieces for Free Music and Radio: square cover tiles on horizontal shelves. */

/** Two-letter initials of a name (any script), for the generated tile. */
fun initials(name: String): String {
    val words = name.replace(Regex("[^\\p{L}\\p{N} ]"), " ").split(" ").filter { it.isNotBlank() }
    return when {
        words.isEmpty() -> "♪"
        words.size == 1 -> words[0].take(2).uppercase()
        else -> (words[0].take(1) + words[1].take(1)).uppercase()
    }
}

/** A dark, colored gradient that is stable per name (no green family hues). */
fun tileBrush(name: String): Brush {
    var hue = ((name.hashCode() ushr 1) % 360).toFloat()
    if (hue in 80f..170f) hue += 120f   // skip greens
    val top = Color.hsv(hue % 360, 0.45f, 0.45f)
    val bottom = Color.hsv((hue + 35) % 360, 0.35f, 0.14f)
    return Brush.linearGradient(listOf(top, bottom))
}

/**
 * Cover image from the catalog's own URL (Coil, memory + disk cache). Until it loads, or when there is none or it fails,
 * a generated colored tile with initials (stations) or a music note (albums) is shown.
 * [logo] = station logo: drawn whole and centered on a dark tile instead of filling it.
 */
@Composable
fun CoverImage(url: String?, name: String, modifier: Modifier = Modifier, corner: Dp = 8.dp, logo: Boolean = false, initialsFallback: Boolean = false) {
    val ctx = LocalContext.current
    var ok by remember(url) { mutableStateOf(false) }
    Box(modifier.clip(RoundedCornerShape(corner)).background(if (logo && ok) Surface2 else Color.Transparent), contentAlignment = Alignment.Center) {
        if (!ok) {
            Box(Modifier.fillMaxSize().background(tileBrush(name)), contentAlignment = Alignment.Center) {
                if (logo || initialsFallback) Text(initials(name), color = Color.White.copy(alpha = 0.92f), fontSize = 30.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                else Icon(Icons.Filled.MusicNote, null, tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.fillMaxSize(0.38f))
            }
        }
        if (!url.isNullOrBlank()) {
            AsyncImage(
                model = ImageRequest.Builder(ctx).data(url).crossfade(true).build(),
                contentDescription = name,
                contentScale = if (logo) ContentScale.Fit else ContentScale.Crop,
                onState = { ok = it is AsyncImagePainter.State.Success },
                modifier = if (logo) Modifier.fillMaxSize().padding(14.dp) else Modifier.fillMaxSize(),
            )
        }
    }
}

@Composable
fun ShelfHeader(title: String, onSeeAll: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(horizontal = 16.dp, vertical = 8.dp))
        if (onSeeAll != null) TextButton(onClick = onSeeAll) { Text("See all", color = Gray); Icon(Icons.Filled.ChevronRight, null, tint = Gray) }
    }
}

/** A shelf: header + a horizontal row of tiles, with a loading row while empty. */
@Composable
fun <T> Shelf(title: String, items: List<T>?, onSeeAll: (() -> Unit)? = null, tile: @Composable (T) -> Unit) {
    if (items != null && items.isEmpty()) return   // loaded, nothing to show
    ShelfHeader(title, if (items.isNullOrEmpty()) null else onSeeAll)
    if (items == null) {
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), userScrollEnabled = false) {
            items(4) { Box(Modifier.size(150.dp).clip(RoundedCornerShape(8.dp)).background(Surface2)) }
        }
    } else {
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            items(items.size) { i -> tile(items[i]) }
        }
    }
}

/** Album / book tile: big square cover, title and subtitle under it. */
@Composable
fun AlbumTile(art: String?, title: String, subtitle: String, onClick: () -> Unit) {
    Column(Modifier.width(150.dp).clickable(onClick = onClick)) {
        CoverImage(art, title, Modifier.size(150.dp))
        Text(title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 6.dp))
        if (subtitle.isNotBlank()) Text(subtitle, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Station tile: logo large and centered (or generated initials), name under it, heart in the corner; long-press favorites. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun StationTile(t: Track, onPlay: () -> Unit) {
    val favs by Radio.favorites.collectAsState()
    val current by Playback.current.collectAsState()
    val fav = favs.any { it.id == t.id }
    Column(Modifier.width(140.dp).combinedClickable(onClick = onPlay, onLongClick = { Radio.toggleFavorite(t) })) {
        Box(Modifier.size(140.dp)) {
            CoverImage(t.artUrl, t.title, Modifier.fillMaxSize(), logo = true)
            Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(30.dp).clip(CircleShape).background(Color(0x99000000))
                .clickable { Radio.toggleFavorite(t) }, contentAlignment = Alignment.Center) {
                Icon(if (fav) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder, if (fav) "Remove from favorites" else "Add to favorites",
                    tint = Color.White, modifier = Modifier.size(17.dp))
            }
        }
        Text(t.title, color = Color.White, fontSize = 13.sp, fontWeight = if (current?.id == t.id) FontWeight.Bold else FontWeight.SemiBold,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
        Text(t.artist, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
