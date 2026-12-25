package tech.offhours.noctis.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.graphics.Color as AndroidColor
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.BackHandler
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.net.toUri
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.AppViewModel
import tech.offhours.noctis.Gate
import tech.offhours.noctis.SleepState
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.DeviceAlarm

/** What a screen can ask the app to do beyond changing its own state. */
class Actions(
    val openProfile: () -> Unit,
    val tab: (MainTab) -> Unit,
    val place: () -> Unit,
    val openUrl: (String) -> Unit,
    val consentThen: (() -> Unit) -> Unit,
    val editAlarm: (DeviceAlarm?) -> Unit,
    val sharing: () -> Unit,
    val preview: () -> Unit,
    val device: (DevicePage) -> Unit,
    val leavePreview: () -> Unit = {},
)

val LocalActions = staticCompositionLocalOf<Actions> { error("no actions") }

/** Opens a sheet above the tabs. */
val LocalSheets = staticCompositionLocalOf<(Sheet) -> Unit> { error("no sheets") }

enum class MainTab { Tonight, Sleep, Device }

/** The sheets that sit above the tabs. */
sealed interface Sheet {
    data object Profile : Sheet
    data object Place : Sheet
    data object People : Sheet
    data object Sharing : Sheet
    data object Licences : Sheet
    data class Consent(val then: () -> Unit) : Sheet
    data class Alarm(val alarm: DeviceAlarm?) : Sheet
}

fun Context.findActivity(): Activity? = when (this) { is Activity -> this; is ContextWrapper -> baseContext.findActivity(); else -> null }

@Composable
fun NoctisRoot(vm: AppViewModel) {
    val ui by vm.ui.collectAsState()
    val m = vm.model
    val ctx = LocalContext.current
    var sheet by remember { mutableStateOf<Sheet?>(null) }
    var tab by rememberSaveable { mutableStateOf(MainTab.Tonight) }
    var page by rememberSaveable { mutableStateOf<DevicePage?>(null) }

    val actions = remember(m) {
        Actions(
            openProfile = { sheet = Sheet.Profile },
            tab = { tab = it; page = null },
            place = { sheet = Sheet.Place },
            openUrl = { url -> openUrl(ctx, url) },
            consentThen = { then -> if (m.ui.value.sharingAllowed) then() else sheet = Sheet.Consent(then) },
            editAlarm = { sheet = Sheet.Alarm(it) },
            sharing = { sheet = Sheet.Sharing },
            preview = { vm.startPreview() },
            device = { tab = MainTab.Device; page = it },
            leavePreview = { vm.leavePreview() },
        )
    }

    // The loading, welcome and night screens are dark whatever the phone is set to, so their status bar icons stay light.
    val screen = Screen.of(ui)
    val darkBars = P.dark || !ui.loaded || screen == Screen.Welcome || screen == Screen.Tracking
    SystemBars(darkStatus = darkBars, darkNavigation = darkBars)

    CompositionLocalProvider(LocalActions provides actions, LocalSheets provides { s: Sheet -> sheet = s }) {
        Box(Modifier.fillMaxSize().background(P.page)) {
            if (!ui.loaded) {
                Box(Modifier.fillMaxSize().background(Night.Black), contentAlignment = Alignment.Center) { EyesLoader(width = 64.dp, color = androidx.compose.ui.graphics.Color.White) }
            } else {
                AnimatedContent(targetState = screen, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "screen") { screen ->
                    when (screen) {
                        Screen.Welcome -> WelcomeScreen(ui, m)
                        Screen.Setup -> SetupScreen(ui, m)
                        // The window draws behind the keyboard, so the tabs make room for it themselves (the other screens with fields do too).
                        Screen.Main -> Box(Modifier.fillMaxSize().imePadding()) {
                            MainScreen(ui, m, tab, { tab = it; page = null }, page, { page = it }, onLeavePreview = { vm.leavePreview() })
                        }
                        Screen.Tracking -> SleepModeScreen(ui, m)
                        Screen.Morning -> MorningScreen(ui, m)
                    }
                }
                sheet?.let { s -> Sheets(s, ui, m, vm, close = { sheet = null }, open = { sheet = it }) }
            }
            Toast(ui.toast, Modifier.align(Alignment.TopCenter).statusBarsPadding())
        }
    }
}

/** Status and navigation bar icons that can be read on what is drawn behind them. */
@Composable
private fun SystemBars(darkStatus: Boolean, darkNavigation: Boolean) {
    val activity = LocalContext.current.findActivity() as? ComponentActivity ?: return
    DisposableEffect(activity, darkStatus, darkNavigation) {
        activity.enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(AndroidColor.TRANSPARENT, AndroidColor.TRANSPARENT) { darkStatus },
            // the same see-through scrims Android uses by default behind three-button navigation
            navigationBarStyle = SystemBarStyle.auto(AndroidColor.argb(0xe6, 0xFF, 0xFF, 0xFF), AndroidColor.argb(0x80, 0x1b, 0x1b, 0x1b)) { darkNavigation },
        )
        onDispose { }
    }
}

enum class Screen {
    Welcome, Setup, Main, Tracking, Morning;
    companion object {
        fun of(ui: Ui): Screen = when {
            ui.gate != Gate.Main -> if (ui.gate == Gate.Welcome) Welcome else Setup
            ui.sleep.state == SleepState.Tracking -> Tracking
            ui.sleep.state == SleepState.Morning -> Morning
            else -> Main
        }
    }
}

fun openUrl(ctx: Context, url: String) {
    val uri = url.toUri()
    try {
        CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(ctx, uri)
    } catch (e: Exception) {
        runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }
}
