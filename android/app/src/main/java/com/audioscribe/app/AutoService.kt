package com.audioscribe.app

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.guava.future
import kotlinx.coroutines.launch

/**
 * The playback service: media notification, lock screen, Bluetooth controls and Android Auto.
 * As a MediaLibraryService it also gives Android Auto a browse tree, search, and "play X on Melodia" voice requests.
 */
@OptIn(UnstableApi::class)
class PlaybackService : MediaLibraryService() {
    private var session: MediaLibrarySession? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    companion object {
        const val ROOT = "root"
        private val folders = linkedMapOf(
            "recent" to "Recently played", "favorites" to "Favorites", "albums" to "Albums & playlists", "songs" to "Songs",
            "free" to "Free Music downloads", "radio_favs" to "Radio favorites", "radio_eg" to "Egypt (Arabic) radio", "radio_us" to "USA radio",
        )
        /** Stations fetched for the car, so a tapped one can be resolved by id. */
        private val stationCache = HashMap<String, Track>()
    }

    override fun onCreate() {
        super.onCreate()
        // Android Auto can start the service without the app having been opened
        Prefs.init(this); Offline.init(); Dirs.app = applicationContext; Library.init(); History.load(); Radio.loadFavorites()
        if (Library.tracks.value.isEmpty()) scope.launch { try { Library.scan(this@PlaybackService, MainActivity.hasAudioPermission(this@PlaybackService)) } catch (_: Exception) { } }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaLibrarySession.Builder(this, Playback.player(this), Callback()).setSessionActivity(open).build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        Playback.saveNow()
        val p = session?.player
        if (p == null || !p.playWhenReady || p.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        Playback.saveNow()
        session?.release(); session = null
        super.onDestroy()
    }

    private fun folder(id: String, title: String): MediaItem = MediaItem.Builder().setMediaId(id)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(title).setIsBrowsable(true).setIsPlayable(false)
            .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_MIXED).build()).build()

    private fun playable(t: Track): MediaItem {
        val base = Playback.item(t)
        return base.buildUpon().setMediaMetadata(base.mediaMetadata.buildUpon().setIsBrowsable(false).setIsPlayable(true)
            .setMediaType(if (t.isLive) MediaMetadata.MEDIA_TYPE_RADIO_STATION else MediaMetadata.MEDIA_TYPE_MUSIC).build()).build()
    }

    private suspend fun children(id: String): List<MediaItem> {
        val lib = Library.tracks.value
        return when {
            id == ROOT -> folders.map { (k, v) -> folder(k, v) }
            id == "recent" -> History.recent(40).map { playable(it.first) }
            id == "favorites" -> Library.favorites.value.mapNotNull { Library.byId(it) }.map { playable(it) }
            id == "songs" -> lib.take(500).map { playable(it) }
            id == "free" -> lib.filter { it.id.startsWith("dl:") }.sortedByDescending { it.dateAdded }.map { playable(it) }
            id == "albums" -> lib.filter { it.album.isNotBlank() }.groupBy { it.album }.keys.sorted().take(200).map { folder("album:$it", it) }
            id.startsWith("album:") -> lib.filter { it.album == id.removePrefix("album:") }.map { playable(it) }
            id == "radio_favs" -> Radio.favorites.value.onEach { stationCache[it.id] = it }.map { playable(it) }
            id == "radio_eg" -> Radio.country("EG").take(60).onEach { stationCache[it.id] = it }.map { playable(it) }
            id == "radio_us" -> Radio.country("US").take(60).onEach { stationCache[it.id] = it }.map { playable(it) }
            else -> emptyList()
        }
    }

    private fun resolve(id: String): Track? = Library.byId(id) ?: stationCache[id] ?: Radio.favorites.value.firstOrNull { it.id == id }

    /** Voice / search: library songs first (title, artist, album, lyrics), then radio stations by name. */
    private suspend fun search(q: String): List<Track> {
        val songs = Library.search(q)
        val stations = if (songs.size < 10) Radio.world(q).take(20).onEach { stationCache[it.id] = it } else emptyList()
        return songs.take(50) + stations
    }

    private inner class Callback : MediaLibrarySession.Callback {
        override fun onGetLibraryRoot(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, params: LibraryParams?)
            : ListenableFuture<LibraryResult<MediaItem>> {
            CarAutoPlay.onCarBrowserConnected(this@PlaybackService, browser.packageName)
            return Futures.immediateFuture(LibraryResult.ofItem(folder(ROOT, "Melodia"), params))
        }

        override fun onGetItem(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, mediaId: String)
            : ListenableFuture<LibraryResult<MediaItem>> =
            Futures.immediateFuture(resolve(mediaId)?.let { LibraryResult.ofItem(playable(it), null) }
                ?: folders[mediaId]?.let { LibraryResult.ofItem(folder(mediaId, it), null) }
                ?: LibraryResult.ofError(LibraryResult.RESULT_ERROR_BAD_VALUE))

        override fun onGetChildren(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, parentId: String, page: Int, pageSize: Int,
                                   params: LibraryParams?): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = scope.future {
            val all = children(parentId)
            val from = (page * pageSize).coerceAtMost(all.size); val to = (from + pageSize).coerceAtMost(all.size)
            LibraryResult.ofItemList(ImmutableList.copyOf(if (pageSize in 1 until Int.MAX_VALUE) all.subList(from, to) else all), params)
        }

        override fun onSearch(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, query: String, params: LibraryParams?)
            : ListenableFuture<LibraryResult<Void>> = scope.future {
            val n = search(query).size
            session.notifySearchResultChanged(browser, query, n, params)
            LibraryResult.ofVoid()
        }

        override fun onGetSearchResult(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, query: String, page: Int, pageSize: Int,
                                       params: LibraryParams?): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = scope.future {
            LibraryResult.ofItemList(ImmutableList.copyOf(search(query).map { playable(it) }), params)
        }

        /** Items from the car arrive with only an id (or a voice search query): turn them into playable items. */
        override fun onAddMediaItems(mediaSession: MediaSession, controller: MediaSession.ControllerInfo, mediaItems: MutableList<MediaItem>)
            : ListenableFuture<MutableList<MediaItem>> = scope.future {
            val out = ArrayList<MediaItem>()
            for (m in mediaItems) {
                val q = m.requestMetadata.searchQuery
                if (!q.isNullOrBlank() && m.mediaId.isBlank()) {
                    val hits = search(q); hits.forEach { if (!it.isLocal || it.isLive) Library.extra[it.id] = it }
                    out += hits.map { Playback.item(it) }
                } else {
                    val t = resolve(m.mediaId)
                    if (t != null) { if (!t.isLocal || t.isLive) Library.extra[t.id] = t; out += Playback.item(t) }
                }
            }
            out
        }

        /** Bluetooth "play" with nothing loaded (and Android's resumption): continue the last song. */
        override fun onPlaybackResumption(mediaSession: MediaSession, controller: MediaSession.ControllerInfo)
            : ListenableFuture<MediaSession.MediaItemsWithStartPosition> = scope.future {
            val t = CarAutoPlay.startTracks(this@PlaybackService).ifEmpty { listOfNotNull(History.last()) }
            t.forEach { if (!it.isLocal || it.isLive) Library.extra[it.id] = it }
            MediaSession.MediaItemsWithStartPosition(t.map { Playback.item(it) }, 0, t.firstOrNull()?.let { History.resumePosition(it) } ?: 0)
        }
    }
}
