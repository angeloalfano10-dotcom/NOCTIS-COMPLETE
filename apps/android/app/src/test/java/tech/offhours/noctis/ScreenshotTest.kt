package tech.offhours.noctis

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.graphics.asAndroidBitmap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import tech.offhours.noctis.data.LocalData
import tech.offhours.noctis.data.MemoryNightStore
import tech.offhours.noctis.preview.*
import tech.offhours.noctis.ui.*
import java.io.File

/** Draws the screens on the JVM (Robolectric) and writes pictures when NOCTIS_SHOTS names a folder. Not a pass/fail test: it
 *  fails only when a screen throws while drawing. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h891dp-xxhdpi")
open class ScreenshotTest {
    @get:Rule val rule = createAndroidComposeRule<androidx.activity.ComponentActivity>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    @After fun end() { scope.cancel() }

    /** Where the pictures go, under the folder NOCTIS_SHOTS names. */
    protected open val folder = "screens"
    private val out: File? get() = System.getenv("NOCTIS_SHOTS")?.takeIf { it.isNotEmpty() }?.let { File(it, folder).apply { mkdirs() } }

    @org.junit.Before fun onlyWhenAsked() = assumeTrue("set NOCTIS_SHOTS to draw the screens", out != null)

    private val actions = Actions({}, {}, {}, {}, { it() }, {}, {}, {}, {})

    private fun settle(m: AppModel, until: (Ui) -> Boolean = { it.loaded && it.reach != Reach.Checking }) {
        m.start()
        val end = System.currentTimeMillis() + 8000
        while (System.currentTimeMillis() < end && !until(m.ui.value)) Thread.sleep(25)
        Thread.sleep(150)
    }

    private fun shot(name: String, dark: Boolean, m: AppModel, content: @androidx.compose.runtime.Composable (Ui) -> Unit) {
        rule.mainClock.autoAdvance = false
        rule.setContent {
            val ui by m.ui.collectAsState()
            NoctisTheme(dark) { CompositionLocalProvider(LocalActions provides actions, LocalSheets provides {}, LocalSheetInline provides true) { content(ui) } }
        }
        rule.mainClock.advanceTimeBy(1500)
        val dir = out ?: return
        val bmp = drawn()
        File(dir, "$name-${if (dark) "dark" else "light"}.png").outputStream().use { bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
    }

    /** The window drawn straight onto a bitmap: the compose test's own capture waits for a real screen. */
    private fun drawn(): android.graphics.Bitmap {
        val decor = rule.activity.window.decorView
        val w = rule.activity.resources.displayMetrics.widthPixels
        val h = rule.activity.resources.displayMetrics.heightPixels
        val bmp = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        rule.runOnUiThread {
            decor.measure(android.view.View.MeasureSpec.makeMeasureSpec(w, android.view.View.MeasureSpec.EXACTLY), android.view.View.MeasureSpec.makeMeasureSpec(h, android.view.View.MeasureSpec.EXACTLY))
            decor.layout(0, 0, w, h)
            decor.draw(android.graphics.Canvas(bmp))
        }
        return bmp
    }

    private fun sample() = Sample.model(scope).also { settle(it) }
    private fun unlinked() = AppModel(scope, SampleAccount, MemoryLocalStore(LocalData(guest = true, onboarded = true)), MemorySecretStore(), MemoryNightStore(),
        SampleWeather, SampleProvider(System::currentTimeMillis, java.time.ZoneId.systemDefault())).also { settle(it) }

    private fun main(m: AppModel, tab: MainTab, page: DevicePage? = null): @androidx.compose.runtime.Composable (Ui) -> Unit =
        { ui -> MainScreen(ui, m, tab, {}, page, {}, {}) }

    @Test fun tonight() { val m = sample(); shot("1-tonight", false, m, main(m, MainTab.Tonight)) }
    @Test fun tonightDark() { val m = sample(); shot("1-tonight", true, m, main(m, MainTab.Tonight)) }
    @Test fun sleep() { val m = sample(); shot("2-sleep", false, m, main(m, MainTab.Sleep)) }
    @Test fun sleepDark() { val m = sample(); shot("2-sleep", true, m, main(m, MainTab.Sleep)) }
    @Test fun device() { val m = sample(); shot("3-device", false, m, main(m, MainTab.Device)) }
    @Test fun deviceDark() { val m = sample(); shot("3-device", true, m, main(m, MainTab.Device)) }
    @Test fun linkNoctis() { val m = unlinked(); shot("4-link", false, m, main(m, MainTab.Device)) }
    @Test fun linkNoctisDark() { val m = unlinked(); shot("4-link", true, m, main(m, MainTab.Device)) }
    @Test fun talk() { val m = sample(); shot("5-talk", false, m, main(m, MainTab.Device, DevicePage.Talk)) }
    @Test fun connections() { val m = sample(); shot("6-connections", false, m, main(m, MainTab.Device, DevicePage.Connections)) }
    @Test fun welcome() { val m = AppModel(scope, SampleAccount, MemoryLocalStore(), MemorySecretStore(), MemoryNightStore(), SampleWeather, SampleProvider(System::currentTimeMillis, java.time.ZoneId.systemDefault()))
        settle(m) { it.loaded }; shot("7-welcome", true, m) { WelcomeScreen(it, m) } }
    @Test fun setup() { val m = unlinked(); shot("10-setup", false, m) { SetupScreen(it, m) } }
    @Test fun tonightUnlinked() { val m = unlinked(); shot("11-tonight-unlinked", false, m, main(m, MainTab.Tonight)) }
    @Test fun profile() { val m = sample(); shot("12-profile", false, m) { ProfileSheet(it, m, {}, {}) } }
    @Test fun profileDark() { val m = sample(); shot("12-profile", true, m) { ProfileSheet(it, m, {}, {}) } }
    @Test fun alarm() { val m = sample(); shot("13-alarm", false, m) { AlarmSheet(m, it, it.alarms?.firstOrNull(), {}) } }
    @Test fun consent() { val m = unlinked(); shot("14-consent", false, m) { ConsentSheet(it, m, true, {}, {}) } }
    @Test fun night() {
        val m = Sample.model(scope, nights = false); settle(m)
        runBlocking { m.startSleep() }
        shot("8-night", true, m) { SleepModeScreen(it, m) }
    }
    @Test fun morning() {
        val m = Sample.model(scope, nights = false); settle(m)
        runBlocking { m.startSleep(); m.wakeUp() }
        assumeTrue(m.ui.value.sleep.state == SleepState.Morning)
        shot("9-morning", false, m) { MorningScreen(it, m) }
    }
}

/** The same screens at the 2:1 shape Google Play's phone screenshots may have at most. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h822dp-xxhdpi")
class StoreShotsTest : ScreenshotTest() { override val folder = "store" }

/** Very tall pictures, to see whole pages at once when checking the design. Not for the store. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h2600dp-xhdpi")
class LongShotsTest : ScreenshotTest() { override val folder = "long" }
