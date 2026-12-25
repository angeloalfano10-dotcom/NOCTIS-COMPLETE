package tech.offhours.noctis.ui

import androidx.compose.animation.core.animateFloat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.height
import androidx.compose.ui.draw.clip
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.LaunchedEffect
import kotlinx.coroutines.delay
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.R
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.Account
import tech.offhours.noctis.data.Cancelled
import tech.offhours.noctis.data.Person
import java.time.Instant
import kotlin.random.Random

/** The night sky behind the welcome screen, setup and sleep: the same sky as the night window, over the whole screen. */
@Composable
fun NightBackdrop(modifier: Modifier = Modifier, hour: Float? = null, content: @Composable () -> Unit) {
    val h = hour ?: remember { java.time.LocalTime.now().let { it.hour + it.minute / 60f } }
    Box(modifier.fillMaxSize().background(Color(0xFF070812))) {
        NightSky(Modifier.matchParentSize(), h, strength = 2.2f)
        content()
    }
}

/** The offhours mark: the amber crescent and the wordmark, as on the website. */
@Composable
fun OffhoursMark(color: Color = P.primary) {
    Row(Modifier.semantics(mergeDescendants = true) { contentDescription = "offhours" }, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Glyph(Glyphs.Crescent, tint = Night.Lamp, size = 21.dp)
        Txt("offhours", T.Mark, color)
    }
}

/** A warm light behind NOCTIS that breathes slowly, like a bedside lamp. */
@Composable
private fun LampGlow(modifier: Modifier) {
    val reduce = rememberReducedMotion()
    val k = if (reduce) 0f else androidx.compose.animation.core.rememberInfiniteTransition(label = "lamp").animateFloat(0f, 1f,
        androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween<Float>(4500), androidx.compose.animation.core.RepeatMode.Reverse), label = "k").value
    Canvas(modifier) {
        drawCircle(Brush.radialGradient(listOf(Night.Lamp.copy(alpha = 0.13f + 0.09f * k), Night.Lamp.copy(alpha = 0f)), radius = size.minDimension / 2))
    }
}

/** Runs [content] in the dark palette, whatever the phone is set to. */
@Composable
fun ForceDark(content: @Composable () -> Unit) = NoctisTheme(dark = true, content = content)

@Composable
fun WelcomeScreen(ui: Ui, m: AppModel) = ForceDark {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var email by remember { mutableStateOf(false) }
    val now = remember { m.clockNow() }
    val room = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp
    val fontScale = androidx.compose.ui.platform.LocalDensity.current.fontScale
    val short = room < 720                                   // a small phone: the headline must still clear the buttons

    val arrived = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(Unit) { delay(120); arrived.animateTo(1f, Pace.page()) }
    val a = arrived.value
    NightBackdrop(hour = now.hour + now.minute / 60f) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = Margin).padding(bottom = 12.dp)) {
          Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            Box(Modifier.padding(top = 12.dp).graphicsLayer { alpha = a.coerceIn(0f, 1f) }) { OffhoursMark(Night.Text) }
            Spacer(Modifier.height((room * 0.04f).dp))
            Box(Modifier.fillMaxWidth().graphicsLayer { alpha = a.coerceIn(0f, 1f); val k = 0.9f + 0.1f * a; scaleX = k; scaleY = k; translationY = (1 - a) * 24.dp.toPx() },
                contentAlignment = Alignment.Center) {
                val w = (minOf(androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp - 150, (room * (if (short) 0.21f else 0.27f) / fontScale).toInt())).coerceIn(if (short || fontScale > 1.15f) 120 else 170, 280).dp
                LampGlow(Modifier.size(w * if (short) 1.2f else 1.7f))     // the glow takes layout room, so less of it when there is little
                NoctisDevice(Modifier.width(w), bloom = 0.6f, wakeUp = true)
            }
            Spacer(Modifier.height((room * 0.05f).dp))
            Column(Modifier.fillMaxWidth().graphicsLayer { alpha = a.coerceIn(0f, 1f); translationY = (1 - a) * 10.dp.toPx() },
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    EyeDots(Color.White, 7.dp)
                    Txt(Words.nowLine(now), T.Small, Color.White.copy(alpha = 0.72f))
                }
                Txt("Own your off hours.", T.Display.copy(lineBreak = LineBreak.Heading), Color.White, Modifier.semantics { heading() })
                Txt("Set your alarm on the clock and put your phone away.", T.Body.copy(lineBreak = LineBreak.Heading), Color.White.copy(alpha = 0.72f))
            }
          }
            Column(Modifier.fillMaxWidth().padding(top = 20.dp).graphicsLayer { alpha = a.coerceIn(0f, 1f) }, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                error?.let { Notice(it, NoticeKind.Error) }
                GoogleButton(busy) {
                    val activity = ctx.findActivity() ?: return@GoogleButton
                    error = null
                    busy = true
                    scope.launch {
                        try { m.signInWithGoogle(activity) }
                        catch (e: Cancelled) { }
                        catch (e: CancellationException) { throw e }
                        catch (e: Exception) { error = Account.explain(e) }
                        finally { busy = false }
                    }
                }
                PillButton("Continue with email", { error = null; email = true }, kind = Kind.Secondary, icon = Glyphs.Mail, enabled = !busy, onNight = true)
                // Side by side while they fit; with large text each link gets its own line, so no word is cut in two.
                if (fontScale > 1.15f) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                    QuietLink("Use without an account", enabled = !busy) { m.continueAsGuest() }
                    QuietLink("Privacy") { LocalActionsOpen(ctx, Legal.PRIVACY) }
                } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    QuietLink("Use without an account", enabled = !busy) { m.continueAsGuest() }
                    Txt("·", T.Small, Color.White.copy(alpha = 0.5f))
                    QuietLink("Privacy") { LocalActionsOpen(ctx, Legal.PRIVACY) }
                }
            }
        }
        if (email) EmailSheet(m, onClose = { email = false })
    }
}

@Composable
private fun QuietLink(title: String, enabled: Boolean = true, onClick: () -> Unit) {
    Box(Modifier.heightIn(min = 44.dp).clip(PillShape).pressable(onClick, enabled = enabled, scale = 0.97f).padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center) { Txt(title, T.Button, Night.Lamp) }
}

private fun LocalActionsOpen(ctx: android.content.Context, url: String) = openUrl(ctx, url)

object Legal {
    const val PRIVACY = "https://offhours.tech/privacy"
    const val CONTACT = "mailto:hello@offhours.tech"
    const val SITE = "https://offhours.tech"
}

/** Google's own sign-in button, as its branding guidelines draw it: a white pill, the four-colour G, dark text. */
@Composable
fun GoogleButton(busy: Boolean, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).pressable(if (busy) null else onClick, label = "Sign in with Google", haptic = true)
        .clip(PillShape).background(Color.White).padding(horizontal = 22.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center) {
        if (busy) EyesLoader(width = 44.dp, color = Color(0xFF3C4043))
        else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Image(painterResource(R.drawable.ic_google), null, Modifier.size(20.dp))
            Txt("Continue with Google", T.Button.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), Color(0xFF1F1F1F))
        }
    }
}

/** Sign in, create an account, or reset a password: all by email, through Firebase. */
@Composable
fun EmailSheet(m: AppModel, onClose: () -> Unit) {
    var mode by remember { mutableStateOf(0) }            // 0 sign in, 1 create, 2 reset
    var name by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var sent by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun go() {
        if (busy) return
        error = null
        if (email.isBlank() || (mode != 2 && password.length < 8) || (mode == 1 && name.isBlank())) {
            error = when {
                mode == 1 && name.isBlank() -> "Tell us what to call you."
                email.isBlank() -> "Enter your email address."
                else -> "Use a password with at least 8 characters."
            }
            return
        }
        busy = true
        scope.launch {
            try {
                when (mode) {
                    0 -> { m.signIn(email, password); onClose() }
                    1 -> { m.createAccount(name, email, password); onClose() }
                    else -> { m.account.resetPassword(email); sent = true }
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { error = Account.explain(e) }
            finally { busy = false }
        }
    }

    SheetPage(title = when (mode) { 0 -> "Sign in"; 1 -> "Create account"; else -> "Reset password" }, onClose = onClose,
        detail = if (mode == 2) "We email you a link to choose a new password." else null,
        bar = {
            PillButton(when (mode) { 0 -> "Sign in"; 1 -> "Create account"; else -> "Send the link" }, ::go, busy = busy)
            if (mode == 0) { PillButton("Create an account", { mode = 1; error = null }, kind = Kind.Quiet) }
            else PillButton("I have an account", { mode = 0; error = null; sent = false }, kind = Kind.Quiet)
        }) {
        error?.let { Notice(it, NoticeKind.Error) }
        if (sent) Notice("If there is an account for that email, the link is on its way.", NoticeKind.Good)
        if (mode == 1) NoctisField("What should NOCTIS call you?", name, { name = it }, prompt = "Your first name", caps = KeyboardCapitalization.Words)
        NoctisField("Email", email, { email = it }, prompt = "you@example.com", keyboard = KeyboardType.Email,
            ime = if (mode == 2) ImeAction.Done else ImeAction.Next, onDone = if (mode == 2) ::go else null)
        if (mode != 2) NoctisField("Password", password, { password = it }, prompt = "At least 8 characters", password = true,
            keyboard = KeyboardType.Password, ime = ImeAction.Done, onDone = ::go)
        if (mode == 0) SmallPill("Forgot your password?", { mode = 2; error = null })
    }
}
