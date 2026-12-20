package studio.filmcomputer.android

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
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.ui.CameraScreen
import studio.filmcomputer.android.ui.DevelopScreen
import studio.filmcomputer.android.ui.FcColors
import studio.filmcomputer.android.ui.FilmComputerMark
import studio.filmcomputer.android.ui.FilmComputerTheme
import studio.filmcomputer.android.ui.LibraryScreen
import studio.filmcomputer.android.ui.RollDetailScreen

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)

        setContent {
            FilmComputerTheme {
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
                    containerColor = FcColors.Stage,
                    snackbarHost = { SnackbarHost(snackbarHost) },
                ) { _ ->
                    Box(modifier = Modifier.fillMaxSize().background(FcColors.Stage)) {
                        when {
                            vm.initError != null -> {
                                Column(
                                    modifier = Modifier.fillMaxSize().padding(32.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.Center,
                                ) {
                                    Text("Film Computer", fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                                    Spacer(Modifier.height(10.dp))
                                    Text(vm.initError!!, color = FcColors.Danger, fontSize = 14.sp)
                                }
                            }
                            !vm.isReady -> {
                                Column(
                                    modifier = Modifier.fillMaxSize(),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.Center,
                                ) {
                                    FilmComputerMark(size = 24.dp)
                                    Spacer(Modifier.height(20.dp))
                                    CircularProgressIndicator(color = FcColors.Marker, strokeWidth = 1.6.dp)
                                    Spacer(Modifier.height(14.dp))
                                    Text("Preparing spectral calibration tables…", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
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
