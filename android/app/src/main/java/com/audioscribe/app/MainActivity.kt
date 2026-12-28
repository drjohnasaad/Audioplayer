package com.audioscribe.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import androidx.core.view.WindowCompat

val Black = Color(0xFF000000)
val Surface1 = Color(0xFF121212)
val Surface2 = Color(0xFF1E1E1E)
val Surface3 = Color(0xFF2A2A2A)
val Gray = Color(0xFFB3B3B3)
val DimGray = Color(0xFF727272)

private val scheme = darkColorScheme(
    primary = Color.White, onPrimary = Black, secondary = Gray, onSecondary = Black,
    tertiary = Gray, background = Black, onBackground = Color.White, surface = Surface1, onSurface = Color.White,
    surfaceVariant = Surface2, onSurfaceVariant = Gray, outline = DimGray, secondaryContainer = Surface3,
    onSecondaryContainer = Color.White, primaryContainer = Surface3, onPrimaryContainer = Color.White,
    surfaceContainer = Surface1, surfaceContainerHigh = Surface2, surfaceContainerHighest = Surface3,
    error = Color(0xFFCF6679),
)

/** All six tabs are always shown (no flags or first-run gating). Short labels so they fit 360 dp phones; [title] is read by TalkBack. */
enum class Tab(val label: String, val icon: ImageVector, val iconOn: ImageVector, val title: String = label) {
    Library("Library", Icons.Outlined.LibraryMusic, Icons.Filled.LibraryMusic),
    Search("Search", Icons.Outlined.Search, Icons.Filled.Search),
    Free("Free", Icons.Outlined.Album, Icons.Filled.Album, "Free Music"),
    Radio("Radio", Icons.Outlined.Radio, Icons.Filled.Radio),
    Online("Podcasts", Icons.Outlined.Podcasts, Icons.Filled.Podcasts),
    Settings("Settings", Icons.Outlined.Settings, Icons.Filled.Settings),
}

class MainActivity : ComponentActivity() {
    companion object {
        fun audioPermission() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE
        fun hasAudioPermission(ctx: Context) = ContextCompat.checkSelfPermission(ctx, audioPermission()) == PackageManager.PERMISSION_GRANTED
        fun hasMic(ctx: Context) = ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, true)
        Prefs.init(this); Offline.init(); Dirs.app = applicationContext; Library.init(); History.load()
        installImageLoader(applicationContext)
        setContent { MaterialTheme(colorScheme = scheme) { AppRoot() } }
        handleVoice(intent)
        Updater.check(this)   // at most once a day; silent when offline
    }

    override fun onStart() { super.onStart(); Playback.connect(this) }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); handleVoice(intent) }

    /** "Play X on Melodia" (Assistant / voice search): library first, then radio stations by name. */
    private fun handleVoice(intent: Intent?) {
        if (intent?.action != android.provider.MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH) return
        val q = intent.getStringExtra(android.app.SearchManager.QUERY)?.trim() ?: ""
        LaunchedEffectHelper.scope.launch {
            if (Library.tracks.value.isEmpty()) Library.scan(this@MainActivity, hasAudioPermission(this@MainActivity))
            val songs = if (q.isEmpty()) Library.tracks.value.shuffled().take(50) else Library.search(q)
            val list = songs.ifEmpty { if (q.isNotEmpty()) Radio.world(q).take(20) else emptyList() }
            if (list.isNotEmpty()) Playback.play(this@MainActivity, list, 0)
            else android.widget.Toast.makeText(this@MainActivity, "Nothing found for “$q”", android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    // Keep the screen awake only while the app is in the foreground; the phone sleeps normally in the background.
    override fun onResume() { super.onResume(); window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    override fun onPause() { window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); Playback.saveNow(); super.onPause() }
}

@Composable
fun AppRoot() {
    val ctx = LocalContext.current
    var tab by remember { mutableStateOf(Tab.Library) }
    var playerOpen by remember { mutableStateOf(false) }
    var album by remember { mutableStateOf<String?>(null) }
    var soundOpen by remember { mutableStateOf(false) }
    var recentOpen by remember { mutableStateOf(false) }
    var favOpen by remember { mutableStateOf(false) }
    // Android 11+: deleting a device song goes through the system's own confirmation
    var pendingDelete by remember { mutableStateOf<Track?>(null) }
    val deleter = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { r ->
        val t = pendingDelete; pendingDelete = null
        if (r.resultCode != android.app.Activity.RESULT_OK && t != null) Library.unhide(t)
    }
    DisposableEffect(Unit) {
        UiBus.deleteLauncher = { sender, t -> pendingDelete = t; deleter.launch(androidx.activity.result.IntentSenderRequest.Builder(sender).build()) }
        UiBus.goLibrary = { tab = Tab.Library }
        onDispose { UiBus.deleteLauncher = null; UiBus.goLibrary = null }
    }
    val current by Playback.current.collectAsState()
    val offline by Offline.state.collectAsState()
    val asking by AskUi.open.collectAsState()
    val openShow by PodcastUi.openShow.collectAsState()

    val perms = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        LaunchedEffectHelper.rescan(ctx)
    }
    LaunchedEffect(Unit) {
        val want = buildList {
            if (!MainActivity.hasAudioPermission(ctx)) add(MainActivity.audioPermission())
            if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
                add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (want.isNotEmpty()) perms.launch(want.toTypedArray())
        Library.scan(ctx, MainActivity.hasAudioPermission(ctx))
        Playback.restore(ctx)
    }

    BackHandler(enabled = playerOpen || album != null || soundOpen || recentOpen || favOpen || tab != Tab.Library || openShow != null) {
        when { soundOpen -> soundOpen = false; openShow != null -> PodcastUi.openShow.value = null; playerOpen -> playerOpen = false; album != null -> album = null; recentOpen -> recentOpen = false; favOpen -> favOpen = false; else -> tab = Tab.Library }
    }

    Box(Modifier.fillMaxSize().background(Black)) {
        Scaffold(
            containerColor = Black,
            snackbarHost = { SnackbarHost(UiBus.snackbar) { d -> Snackbar(d, containerColor = Surface3, contentColor = Color.White, actionColor = Color.White) } },
            bottomBar = {
                Column(Modifier.background(Black)) {
                    if (current != null) MiniPlayer(onOpen = { playerOpen = true })
                    // Labels keep a fixed size even with a large system font, so six tabs fit side by side on a 360 dp phone.
                    val density = androidx.compose.ui.platform.LocalDensity.current
                    val labelSize = (10f / maxOf(1f, density.fontScale)).coerceAtLeast(8.5f).sp
                    NavigationBar(containerColor = Black, tonalElevation = 0.dp) {
                        Tab.entries.forEach { t ->
                            NavigationBarItem(
                                selected = tab == t, onClick = { tab = t; album = null; recentOpen = false; favOpen = false },
                                icon = { Icon(if (tab == t) t.iconOn else t.icon, t.title) },
                                label = { Text(t.label, fontSize = labelSize, maxLines = 1, softWrap = false, overflow = androidx.compose.ui.text.style.TextOverflow.Clip) },
                                alwaysShowLabel = true,
                                colors = NavigationBarItemDefaults.colors(
                                    selectedIconColor = Color.White, selectedTextColor = Color.White,
                                    unselectedIconColor = DimGray, unselectedTextColor = DimGray, indicatorColor = Surface2,
                                ),
                            )
                        }
                    }
                }
            },
        ) { pad ->
            Box(Modifier.padding(pad).fillMaxSize()) {
                when {
                    album != null && tab == Tab.Library -> AlbumScreen(album!!, onBack = { album = null })
                    recentOpen && tab == Tab.Library -> RecentScreen(onBack = { recentOpen = false })
                    favOpen && tab == Tab.Library -> FavoritesScreen(onBack = { favOpen = false })
                    tab == Tab.Library -> LibrarySegments(onAlbum = { album = it }, onRecent = { recentOpen = true }, onFavorites = { favOpen = true })
                    offline && (tab == Tab.Free || tab == Tab.Radio || tab == Tab.Online) -> OfflineBanner()
                    tab == Tab.Free -> FreeMusicScreen()
                    tab == Tab.Radio -> RadioScreen()
                    tab == Tab.Search -> SearchScreen()
                    tab == Tab.Online -> OnlineScreen()
                    tab == Tab.Settings -> SettingsScreen(onSound = { soundOpen = true })
                }
            }
        }
        AnimatedVisibility(playerOpen && current != null, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            NowPlayingScreen(onClose = { playerOpen = false }, onSound = { soundOpen = true })
        }
        // a podcast's show page opens over the tabs (and over Now Playing for "All episodes")
        AnimatedVisibility(openShow != null, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            openShow?.let { p -> Box(Modifier.fillMaxSize().background(Black).systemBarsPadding()) { PodcastShowScreen(p, onBack = { PodcastUi.openShow.value = null }) } }
        }
        UpdateDialog()
        LowBatteryOfflinePrompt()
        AnimatedVisibility(asking != null, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            asking?.let { a -> AskScreen(a, onClose = { AskUi.open.value = null }) }
        }
        AnimatedVisibility(soundOpen, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            SoundScreen(onClose = { soundOpen = false })
        }
    }
}

object LaunchedEffectHelper {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    fun rescan(ctx: Context) { scope.launch { try { Library.scan(ctx, MainActivity.hasAudioPermission(ctx)) } catch (_: Exception) { } } }
}

/** "A new Melodia version is available": notes, Update (download with % then install) / Later / Skip this version. */
@Composable
fun UpdateDialog() {
    val ctx = LocalContext.current
    val st by Updater.state.collectAsState()
    val r = when (val x = st) { is Updater.State.Available -> x.r; is Updater.State.Downloading -> x.r; is Updater.State.Failed -> x.r; else -> return }
    AlertDialog(
        onDismissRequest = { if (st !is Updater.State.Downloading) Updater.later() },
        containerColor = Surface2, titleContentColor = Color.White, textContentColor = Gray,
        title = { Text("A new Melodia version is available") },
        text = {
            Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                Text("Melodia ${r.version} for Android (you have ${BuildConfig.VERSION_NAME}).", color = Color.White)
                Spacer(Modifier.height(8.dp))
                Text(r.notes.replace(Regex("[#*`]"), "").trim().take(1500))
                when (val x = st) {
                    is Updater.State.Downloading -> {
                        Spacer(Modifier.height(12.dp))
                        if (x.progress >= 0f) {
                            LinearProgressIndicator(progress = { x.progress }, color = Color.White, trackColor = Surface3, modifier = Modifier.fillMaxWidth())
                            Text("Downloading… ${(x.progress * 100).toInt()}%", color = Color.White, fontSize = 12.sp)
                        } else LinearProgressIndicator(color = Color.White, trackColor = Surface3, modifier = Modifier.fillMaxWidth())
                    }
                    is Updater.State.Failed -> Text("\n${x.message}", color = Color.White)
                    else -> if (!Updater.canInstall(ctx)) Text("\nAndroid will ask you to allow Melodia to install apps once. It installs over this version; your music and settings stay.",
                        color = Gray, fontSize = 12.sp)
                }
            }
        },
        confirmButton = {
            if (st !is Updater.State.Downloading) TextButton(onClick = {
                if (!Updater.canInstall(ctx)) Updater.openInstallPermission(ctx) else Updater.download(ctx, r)
            }) { Text(if (st is Updater.State.Failed) "Retry" else if (!Updater.canInstall(ctx)) "Allow & update" else "Update", color = Color.White) }
        },
        dismissButton = {
            if (st !is Updater.State.Downloading) Row {
                TextButton(onClick = { Updater.skip(r) }) { Text("Skip this version", color = Gray) }
                TextButton(onClick = { Updater.later() }) { Text("Later", color = Gray) }
            }
        },
    )
}
