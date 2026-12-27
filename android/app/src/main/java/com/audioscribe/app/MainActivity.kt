package com.audioscribe.app

import android.Manifest
import android.content.Context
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

enum class Tab(val label: String, val icon: ImageVector, val iconOn: ImageVector) {
    Library("Library", Icons.Outlined.LibraryMusic, Icons.Filled.LibraryMusic),
    Search("Search", Icons.Outlined.Search, Icons.Filled.Search),
    Online("Online", Icons.Outlined.Podcasts, Icons.Filled.Podcasts),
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
        Prefs.init(this); Dirs.app = applicationContext; Library.init(); History.load()
        setContent { MaterialTheme(colorScheme = scheme) { AppRoot() } }
    }

    override fun onStart() { super.onStart(); Playback.connect(this) }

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
    val current by Playback.current.collectAsState()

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

    BackHandler(enabled = playerOpen || album != null || soundOpen || recentOpen || tab != Tab.Library) {
        when { soundOpen -> soundOpen = false; playerOpen -> playerOpen = false; album != null -> album = null; recentOpen -> recentOpen = false; else -> tab = Tab.Library }
    }

    Box(Modifier.fillMaxSize().background(Black)) {
        Scaffold(
            containerColor = Black,
            bottomBar = {
                Column(Modifier.background(Black)) {
                    if (current != null) MiniPlayer(onOpen = { playerOpen = true })
                    NavigationBar(containerColor = Black, tonalElevation = 0.dp) {
                        Tab.entries.forEach { t ->
                            NavigationBarItem(
                                selected = tab == t, onClick = { tab = t; album = null; recentOpen = false },
                                icon = { Icon(if (tab == t) t.iconOn else t.icon, t.label) },
                                label = { Text(t.label) },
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
                    tab == Tab.Library -> HomeScreen(onAlbum = { album = it }, onRecent = { recentOpen = true })
                    tab == Tab.Search -> SearchScreen()
                    tab == Tab.Online -> OnlineScreen()
                    tab == Tab.Settings -> SettingsScreen(onSound = { soundOpen = true })
                }
            }
        }
        AnimatedVisibility(playerOpen && current != null, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            NowPlayingScreen(onClose = { playerOpen = false }, onSound = { soundOpen = true })
        }
        AnimatedVisibility(soundOpen, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
            SoundScreen(onClose = { soundOpen = false })
        }
    }
}

object LaunchedEffectHelper {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    fun rescan(ctx: Context) { scope.launch { try { Library.scan(ctx, MainActivity.hasAudioPermission(ctx)) } catch (_: Exception) { } } }
}
