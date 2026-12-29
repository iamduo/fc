package studio.filmcomputer.android

import android.content.Context
import android.graphics.Color as AndroidColor
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import studio.filmcomputer.android.ui.CameraScreen
import studio.filmcomputer.android.ui.DevelopScreen
import studio.filmcomputer.android.ui.FilmComputerMark
import studio.filmcomputer.android.ui.FilmComputerTheme
import studio.filmcomputer.android.ui.LibraryScreen
import studio.filmcomputer.android.ui.LocalOpticalPalette
import studio.filmcomputer.android.ui.OpticalThemeMode
import studio.filmcomputer.android.ui.RollDetailScreen

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)

        val prefs = getSharedPreferences("fc_prefs", Context.MODE_PRIVATE)
        val initialMode = runCatching {
            OpticalThemeMode.valueOf(prefs.getString("optical_theme_mode", OpticalThemeMode.DARKROOM.name)!!)
        }.getOrDefault(OpticalThemeMode.DARKROOM)

        setContent {
            var themeMode by remember { mutableStateOf(initialMode) }

            val toggleThemeMode: () -> Unit = {
                themeMode = if (themeMode == OpticalThemeMode.DARKROOM) {
                    OpticalThemeMode.LIGHT_TABLE
                } else {
                    OpticalThemeMode.DARKROOM
                }
                prefs.edit().putString("optical_theme_mode", themeMode.name).apply()
            }

            // Sync system status & navigation bar icon contrast with active mode (Camera stays dark)
            val view = LocalView.current
            val lightBars = themeMode == OpticalThemeMode.LIGHT_TABLE && vm.route !is Route.Camera
            SideEffect {
                val controller = WindowCompat.getInsetsController(window, view)
                controller.isAppearanceLightStatusBars = lightBars
                controller.isAppearanceLightNavigationBars = lightBars
            }

            FilmComputerTheme(mode = themeMode, onToggleMode = toggleThemeMode) {
                val palette = LocalOpticalPalette.current
                val snackbarHost = remember { SnackbarHostState() }
                LaunchedEffect(vm.statusMessage) {
                    val msg = vm.statusMessage ?: return@LaunchedEffect
                    snackbarHost.showSnackbar(msg)
                    vm.clearMessage()
                }

                BackHandler(enabled = vm.route !is Route.Library) {
                    vm.route = Route.Library
                }

                Scaffold(
                    containerColor = palette.bg,
                    snackbarHost = { SnackbarHost(snackbarHost) },
                ) { _ ->
                    Box(modifier = Modifier.fillMaxSize().background(palette.bg)) {
                        when {
                            vm.initError != null -> {
                                Column(
                                    modifier = Modifier.fillMaxSize().padding(32.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.Center,
                                ) {
                                    Text("Film Computer", fontSize = 20.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                                    Spacer(Modifier.height(10.dp))
                                    Text(vm.initError!!, color = palette.danger, fontSize = 14.sp)
                                }
                            }
                            !vm.isReady -> {
                                Column(
                                    modifier = Modifier.fillMaxSize(),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.Center,
                                ) {
                                    FilmComputerMark(size = 26.dp)
                                    Spacer(Modifier.height(20.dp))
                                    CircularProgressIndicator(color = palette.signal, strokeWidth = 1.6.dp)
                                    Spacer(Modifier.height(14.dp))
                                    Text(
                                        "PREPARING 81λ SPECTRAL CALIBRATION TABLES…",
                                        fontSize = 9.5.sp,
                                        fontFamily = FontFamily.Monospace,
                                        letterSpacing = 1.0.sp,
                                        color = palette.ink2,
                                    )
                                }
                            }
                            else -> {
                                when (val r = vm.route) {
                                    Route.Library -> LibraryScreen(vm)
                                    is Route.RollDetail -> RollDetailScreen(vm, r.rollId)
                                    is Route.Develop -> DevelopScreen(vm, r.frameId, r.scopeIds)
                                    Route.Camera -> CameraScreen(vm)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (vm.route is Route.Camera && (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN || keyCode == KeyEvent.KEYCODE_VOLUME_UP)) {
            if (event?.repeatCount == 0) {
                vm.shutterTrigger++
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }
}
