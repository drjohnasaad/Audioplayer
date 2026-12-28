package com.audioscribe.app

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionToken
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** One ExoPlayer for the whole app. The MediaSessionService wraps it for notification/lock-screen controls. */
object Playback {
    private var _player: ExoPlayer? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    val current = MutableStateFlow<Track?>(null)
    val isPlaying = MutableStateFlow(false)
    val shuffle = MutableStateFlow(false)
    val repeatOne = MutableStateFlow(false)
    val duration = MutableStateFlow(0L)
    private val _sessionId = MutableStateFlow(0)
    val sessionId: StateFlow<Int> = _sessionId
    private var controller: MediaController? = null
    private var lastId: String? = null

    /** Persists the current song's position (every few seconds, and on pause/stop). */
    fun saveNow() {
        val p = _player ?: return
        val t = Library.byId(p.currentMediaItem?.mediaId) ?: return
        if (p.playbackState == Player.STATE_ENDED) return
        History.savePosition(t, p.currentPosition, p.duration.takeIf { it != C.TIME_UNSET } ?: t.durationMs)
    }

    /** On launch: put the last song back in the mini player, paused at its saved position. */
    fun restore(ctx: Context) {
        val p = player(ctx)
        if (p.mediaItemCount > 0) return
        val t = History.last() ?: return
        val lib = Library.byId(t.id) ?: t.also { if (!it.isLocal) Library.extra[it.id] = it }
        if (lib.isLocal && Library.byId(lib.id) == null) return   // file no longer in the library
        p.setMediaItems(listOf(item(lib)), 0, History.resumePosition(lib))
        p.playWhenReady = false
        p.prepare()
        lastId = lib.id
        current.value = lib
        duration.value = lib.durationMs
    }

    @OptIn(UnstableApi::class)
    fun player(ctx: Context): ExoPlayer {
        _player?.let { return it }
        val p = ExoPlayer.Builder(ctx.applicationContext)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekBackIncrementMs(15_000).setSeekForwardIncrementMs(30_000)
            .build()
        p.addListener(object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) { sync(player) }
            override fun onIsPlayingChanged(playing: Boolean) { if (!playing) saveNow() }
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                // the previous song ran to its end: clear its resume point
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) lastId?.let { History.finished(it) }
                lastId = mediaItem?.mediaId
                // a song started again from the queue continues where it was left
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO || reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK) {
                    val t = Library.byId(mediaItem?.mediaId) ?: return
                    val r = History.resumePosition(t)
                    if (r > 0 && (_player?.currentPosition ?: 0) < 2000) _player?.seekTo(r)
                }
            }
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED) lastId?.let { History.finished(it) }
            }
            override fun onAudioSessionIdChanged(audioSessionId: Int) { _sessionId.value = audioSessionId; SoundFx.attach(audioSessionId) }
        })
        _player = p
        _sessionId.value = p.audioSessionId
        History.load()
        // save the position every few seconds while playing
        scope.launch { while (true) { kotlinx.coroutines.delay(4000); if (p.isPlaying) saveNow() } }
        SoundFx.attach(p.audioSessionId)
        return p
    }

    private fun sync(p: Player) {
        val t = Library.byId(p.currentMediaItem?.mediaId)
        if (t != null && t.id != current.value?.id && p.playWhenReady) History.touch(t)
        current.value = t
        isPlaying.value = p.isPlaying
        shuffle.value = p.shuffleModeEnabled
        repeatOne.value = p.repeatMode == Player.REPEAT_MODE_ONE
        duration.value = p.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: (t?.durationMs ?: 0)
    }

    /** Binds to the service so it can go foreground and show the media notification. */
    fun connect(ctx: Context) {
        if (controller != null) return
        player(ctx)
        val token = SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))
        val f = MediaController.Builder(ctx, token).buildAsync()
        f.addListener({ controller = try { f.get() } catch (_: Exception) { null } }, { r -> r.run() })
    }

    /** Media item for the player, the notification, the lock screen and Android Auto. Covers are served through
     *  ArtProvider (content://) so other apps (system UI, Android Auto) can read them; http covers pass through. */
    fun item(t: Track): MediaItem {
        val art = Artwork.cachedFile(t)?.let { ArtProvider.uriFor(it) } ?: t.artUrl?.takeIf { it.startsWith("http") }?.let { Uri.parse(it) }
        val b = MediaItem.Builder().setMediaId(t.id).setUri(t.uri)
        if (t.mime != null) b.setMimeType(t.mime)
        return b
            .setMediaMetadata(MediaMetadata.Builder().setTitle(t.title).setArtist(t.artist.ifBlank { null })
                .setAlbumTitle(t.album.ifBlank { null }).setArtworkUri(art).build())
            .build()
    }

    fun play(ctx: Context, queueIn: List<Track>, indexIn: Int) {
        if (queueIn.isEmpty()) return
        // Offline mode: only local files and downloads play.
        val chosen = queueIn[indexIn.coerceIn(0, queueIn.lastIndex)]
        if (Offline.on && !chosen.isLocal) {
            android.widget.Toast.makeText(ctx, "Offline mode is on. Turn it off to stream.", android.widget.Toast.LENGTH_SHORT).show(); return
        }
        val queue = if (Offline.on) queueIn.filter { it.isLocal } else queueIn
        val index = queue.indexOf(chosen).coerceAtLeast(0)
        restoreSpeed(ctx, chosen)
        queue.filter { !it.isLocal || it.id.startsWith("ep:") || it.id.startsWith("fm:") || it.isLive }.forEach { Library.extra[it.id] = it }
        val p = player(ctx)
        saveNow()
        val start = queue[index.coerceIn(0, queue.lastIndex)]
        p.setMediaItems(queue.map { item(it) }, index.coerceIn(0, queue.lastIndex), History.resumePosition(start))
        lastId = start.id
        p.prepare(); p.play()
        current.value = start
        History.touch(start)
        if (start.isLive) Radio.countClick(start)
        // fetch art in the background, then refresh metadata so the notification gets the cover
        scope.launch {
            val t = queue[index.coerceIn(0, queue.lastIndex)]
            Artwork.get(ctx, t)
            val i = (0 until p.mediaItemCount).firstOrNull { p.getMediaItemAt(it).mediaId == t.id } ?: return@launch
            if (p.getMediaItemAt(i).mediaMetadata.artworkUri == null) p.replaceMediaItem(i, item(t))
        }
    }

    /** Playback speed (pitch kept); long audio remembers it per show / book. */
    fun setSpeed(ctx: Context, t: Track, s: Float) {
        player(ctx).setPlaybackSpeed(s)
        Prefs.putString("speed_" + Util.md5(t.album.ifBlank { t.artist }), s.toString())
    }
    fun restoreSpeed(ctx: Context, t: Track) {
        val long = t.durationMs > 10 * 60_000 || t.id.startsWith("ep:") || t.id.startsWith("fm:LibriVox")
        val s = if (long) Prefs.getString("speed_" + Util.md5(t.album.ifBlank { t.artist }))?.toFloatOrNull() ?: 1f else 1f
        player(ctx).setPlaybackSpeed(s)
    }

    fun toggle(ctx: Context) { val p = player(ctx); if (p.isPlaying) p.pause() else { if (p.playbackState == Player.STATE_ENDED) p.seekTo(0); p.play() } }
    fun next(ctx: Context) = player(ctx).seekToNextMediaItem()
    fun previous(ctx: Context) { val p = player(ctx); if (p.currentPosition > 3000) p.seekTo(0) else p.seekToPreviousMediaItem() }
    fun seekTo(ctx: Context, ms: Long) = player(ctx).seekTo(ms.coerceAtLeast(0))
    fun skip(ctx: Context, deltaMs: Long) { val p = player(ctx); p.seekTo((p.currentPosition + deltaMs).coerceIn(0, maxOf(p.duration, 0))) }
    fun position(ctx: Context): Long = _player?.currentPosition ?: 0
    fun toggleShuffle(ctx: Context) { val p = player(ctx); p.shuffleModeEnabled = !p.shuffleModeEnabled }
    fun toggleRepeatOne(ctx: Context) { val p = player(ctx); p.repeatMode = if (p.repeatMode == Player.REPEAT_MODE_ONE) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE }
}

