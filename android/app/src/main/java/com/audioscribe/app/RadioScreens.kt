package com.audioscribe.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/** A full list of stations behind a shelf or a chip. */
private data class StationList(val title: String, val load: suspend () -> List<Track>)

private object RadioCache {   // shelves stay loaded while the app runs
    val shelves = mutableStateMapOf<String, List<Track>>()
}

private val egyptChips get() = Radio.chips(Radio.Region.Egypt)
private val usaChips get() = Radio.chips(Radio.Region.USA)

/** Shelves, in order: (title, loader). Favorites and the search come first in the screen. */
private val shelfDefs: List<Pair<String, suspend () -> List<Track>>> get() = listOf<Pair<String, suspend () -> List<Track>>>(
    "Featured Egypt" to { Radio.featuredEgypt() },
    "Coptic & Christian Radio" to { Radio.christian() },
    "Egypt (Arabic)" to { Radio.country("EG") },
    "USA" to { Radio.country("US") },
) + (if (ContentFilter.showIslamic) listOf<Pair<String, suspend () -> List<Track>>>("Quran" to { Radio.country("EG", Radio.Chip("Quran", listOf("quran"), listOf("قرآن", "القرآن"))) }) else emptyList()) + listOf<Pair<String, suspend () -> List<Track>>>(
    "News" to {
        coroutineScope {
            val eg = async { Radio.country("EG", egyptChips.first { it.label == "News" }) }
            val us = async { Radio.country("US", usaChips.first { it.label == "News" }) }
            eg.await().take(25) + us.await().take(25)
        }
    },
)

@Composable
fun RadioScreen() {
    var open by remember { mutableStateOf<StationList?>(null) }
    LaunchedEffect(Unit) { Radio.loadFavorites() }
    open?.let { l ->
        BackHandler { open = null }
        StationListScreen(l, onBack = { open = null })
        return
    }
    RadioHome(onOpen = { open = it })
}

@Composable
private fun RadioHome(onOpen: (StationList) -> Unit) {
    val ctx = LocalContext.current
    val kb = LocalSoftwareKeyboardController.current
    val favs by Radio.favorites.collectAsState()
    var q by rememberSaveable { mutableStateOf("") }
    var region by rememberSaveable { mutableStateOf(Radio.Region.Egypt) }

    LaunchedEffect(Unit) {
        coroutineScope { shelfDefs.filter { it.first !in RadioCache.shelves }.forEach { (t, load) -> async { RadioCache.shelves[t] = try { load() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { emptyList() } } } }
    }

    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Text("Radio", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 16.dp, top = 16.dp, end = 16.dp))
            Text("Free live radio from the Radio Browser directory, most played first. Tap to play, hold or tap the heart to keep a station.",
                color = Gray, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            OutlinedTextField(
                value = q, onValueChange = { q = it }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                placeholder = { Text("Search ${region.label} stations") }, leadingIcon = { Icon(Icons.Filled.Search, null) },
                trailingIcon = { if (q.isNotEmpty()) IconButton(onClick = { q = "" }) { Icon(Icons.Filled.Clear, "Clear") } },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = {
                    kb?.hide()
                    val s = q.trim(); if (s.isEmpty()) return@KeyboardActions
                    val r = region
                    onOpen(StationList("“$s” in ${r.label}") { if (r == Radio.Region.World) Radio.world(s) else Radio.country(if (r == Radio.Region.Egypt) "EG" else "US", search = s) })
                }),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Color.White, cursorColor = Color.White),
            )
            // region + genre chips (same chips as the iPhone)
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(listOf(Radio.Region.Egypt, Radio.Region.USA, Radio.Region.World)) { r ->
                    RadioChip(r.label, region == r) { region = r }
                }
            }
            val chips = Radio.chips(region)
            if (chips.isNotEmpty()) LazyRow(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(chips) { c ->
                    val cc = if (region == Radio.Region.Egypt) "EG" else "US"
                    RadioChip(c.label, false, outlined = true) { onOpen(StationList("${c.label} · ${region.label}") { Radio.country(cc, c) }) }
                }
            }
        }
        if (favs.isNotEmpty()) item {
            Shelf("Favorites", favs, onSeeAll = { onOpen(StationList("Favorites") { Radio.favorites.value }) }) { t -> StationTile(t) { Playback.play(ctx, favs, favs.indexOf(t)) } }
        }
        shelfDefs.forEach { (title, load) ->
            item(key = title) {
                val list = RadioCache.shelves[title]
                Shelf(title, list, onSeeAll = { onOpen(StationList(title, load)) }) { t ->
                    val l = list ?: emptyList()
                    StationTile(t) { Playback.play(ctx, l, l.indexOf(t)) }
                }
            }
        }
        item {
            if (shelfDefs.all { RadioCache.shelves[it.first]?.isEmpty() == true })
                Text("Couldn't reach the radio directory. Check the connection and open Radio again.", color = Gray, modifier = Modifier.padding(16.dp))
            Spacer(Modifier.height(28.dp))
        }
    }
}

@Composable
private fun RadioChip(label: String, selected: Boolean, outlined: Boolean = false, onClick: () -> Unit) {
    FilterChip(selected = selected, onClick = onClick, label = { Text(label) },
        colors = FilterChipDefaults.filterChipColors(containerColor = if (outlined) Black else Surface2, labelColor = Color.White,
            selectedContainerColor = Color.White, selectedLabelColor = Black),
        border = if (outlined) FilterChipDefaults.filterChipBorder(enabled = true, selected = selected, borderColor = DimGray) else null)
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun StationListScreen(l: StationList, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var list by remember(l.title) { mutableStateOf<List<Track>?>(null) }
    val favs by Radio.favorites.collectAsState()
    val current by Playback.current.collectAsState()
    LaunchedEffect(l.title) { list = l.load() }
    val shown = if (l.title == "Favorites") favs else list
    LazyColumn(Modifier.fillMaxSize().background(Black)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
                Text(l.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            when {
                shown == null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp), color = Color.White, trackColor = Surface3)
                shown.isEmpty() -> Text("No stations found.", color = Gray, modifier = Modifier.padding(16.dp))
            }
        }
        itemsIndexed(shown ?: emptyList(), key = { _, t -> t.id }) { i, t ->
            val fav = favs.any { it.id == t.id }
            Row(Modifier.fillMaxWidth().combinedClickable(onClick = { Playback.play(ctx, shown!!, i) }, onLongClick = { Radio.toggleFavorite(t) })
                .padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                CoverImage(t.artUrl, t.title, Modifier.size(56.dp), 6.dp, logo = true)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(t.title, color = Color.White, fontWeight = if (current?.id == t.id) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(t.artist, color = Gray, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                IconButton(onClick = { Radio.toggleFavorite(t) }) {
                    Icon(if (fav) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder, if (fav) "Remove from favorites" else "Add to favorites", tint = Color.White)
                }
            }
        }
        item { Spacer(Modifier.height(28.dp)) }
    }
}
