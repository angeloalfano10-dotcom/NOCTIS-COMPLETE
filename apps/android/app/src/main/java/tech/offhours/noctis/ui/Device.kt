package tech.offhours.noctis.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.jsonOf
import kotlin.math.hypot
import kotlin.math.min
import kotlin.random.Random

enum class Mood { Rest, Think, Sleep }

/** How the eyes move: blinking, glancing, a small hop. [lookAt] pulls them toward a point (-1..1), null lets them wander. */
class EyesState {
    val lookX = Animatable(0f)
    val lookY = Animatable(0f)
    val open = Animatable(1f)
    val lift = Animatable(0f)
    val squash = Animatable(1f)
}

@Composable
fun rememberEyes(mood: Mood, hop: Int = 0, reduceMotion: Boolean = false, seed: Int = 1, wakeUp: Boolean = false): EyesState {
    val s = remember { EyesState().also { if (wakeUp && !reduceMotion) kotlinx.coroutines.runBlocking { it.open.snapTo(0.06f) } } }
    LaunchedEffect(mood, reduceMotion) {
        val rnd = Random(seed)
        if (mood == Mood.Sleep) {
            launch { s.lookX.animateTo(0f, spring(stiffness = Spring.StiffnessLow)) }
            s.open.animateTo(0.14f, tween(600))
            if (reduceMotion) return@LaunchedEffect
            while (true) { s.squash.animateTo(1.04f, tween(2400)); s.squash.animateTo(1f, tween(2600)) }
        }
        if (s.open.value < 0.2f) { delay(650); s.open.animateTo(1f, spring(0.55f, 220f)); delay(1200) }   // waking up
        else s.open.animateTo(1f, tween(300))
        if (reduceMotion) return@LaunchedEffect
        launch {                                             // blinking, sometimes twice
            while (true) {
                delay(rnd.nextLong(2400, 6500))
                repeat(if (rnd.nextFloat() < 0.22f) 2 else 1) { s.open.animateTo(0.06f, tween(80)); s.open.animateTo(1f, tween(120)); delay(90) }
            }
        }
        while (true) {                                       // a new small behaviour now and then
            if (mood == Mood.Think) {
                s.lookX.animateTo(-0.8f, spring(0.8f, 120f)); delay(500)
                s.lookX.animateTo(0.8f, spring(0.8f, 120f)); delay(500)
                continue
            }
            delay(rnd.nextLong(2800, 6200))
            when (rnd.nextInt(5)) {
                0 -> { s.lookX.animateTo(-0.85f, spring(0.75f, 160f)); delay(900); s.lookX.animateTo(0.85f, spring(0.75f, 160f)); delay(700) }
                1 -> { s.lookY.animateTo(-0.6f, spring(0.8f, 160f)); delay(1100) }
                2 -> { s.lookX.animateTo(if (rnd.nextBoolean()) 0.7f else -0.7f, spring(0.8f, 140f)); delay(1500) }
                3 -> { s.squash.animateTo(0.88f, tween(140)); s.squash.animateTo(1f, spring(0.4f, 300f)) }
                else -> delay(600)
            }
            launch { s.lookY.animateTo(0f, spring(0.8f, 160f)) }
            s.lookX.animateTo(0f, spring(0.8f, 160f))
        }
    }
    LaunchedEffect(hop) {
        if (hop == 0) return@LaunchedEffect
        s.squash.animateTo(0.82f, tween(110))
        launch { s.squash.animateTo(1.08f, spring(0.45f, 260f)); s.squash.animateTo(1f, spring(0.6f, 300f)) }
        s.lift.animateTo(-1f, tween(170)); s.lift.animateTo(0f, spring(0.42f, 230f))
    }
    return s
}

/** The NOCTIS eyes: two soft white ovals, no mouth, with a glow that fades out. Personality comes from movement only. */
@Composable
fun Eyes(state: EyesState, modifier: Modifier = Modifier, color: Color = Color.White, bloom: Float = 0f, inset: Float = 0f) {
    Canvas(modifier) {
        // [inset] is the share of each side kept free for the glow: the eyes are laid out in the box inside it.
        translate(size.width * inset, size.height * inset) { eyesIn(state, Size(size.width * (1 - 2 * inset), size.height * (1 - 2 * inset)), color, bloom) }
    }
}

private fun DrawScope.eyesIn(state: EyesState, size: Size, color: Color, bloom: Float) {
    run {
        val w = min(size.width * 0.27f, size.height * 0.75f)
        val gap = w * 0.95f
        val baseH = w * 1.16f
        val cy = size.height / 2f + state.lift.value * w * 0.45f + state.lookY.value * w * 0.22f
        for (side in listOf(-1f, 1f)) {
            val turn = 1f + 0.07f * (state.lookX.value * side).coerceAtLeast(0f)   // the eye on the look side grows a bit
            val ew = w * turn * (2f - state.squash.value).coerceIn(0.9f, 1.15f)
            val eh = baseH * turn * state.open.value * state.squash.value
            val cx = size.width / 2f + side * (gap / 2f + w / 2f) + state.lookX.value * w * 0.42f
            if (bloom > 0f) {
                val r = ew * 1.5f
                drawCircle(Brush.radialGradient(listOf(color.copy(alpha = 0.22f * bloom), color.copy(alpha = 0.06f * bloom), Color.Transparent),
                    center = Offset(cx, cy), radius = r), radius = r, center = Offset(cx, cy))
            }
            drawOval(color, topLeft = Offset(cx - ew / 2f, cy - eh / 2f), size = Size(ew, eh))
        }
    }
}

/** The small "eyes" shown while something loads. */
@Composable
fun EyesLoader(modifier: Modifier = Modifier, width: Dp = 40.dp, color: Color = P.secondary) {
    val s = rememberEyes(Mood.Think, seed = 3)
    Box(modifier.size(width, width / 2).clearAndSetSemantics { contentDescription = "Loading" }) { Eyes(s, Modifier.fillMaxSize(), color) }
}

/** The two small dots in front of "It’s 21:14. Good evening." */
@Composable
fun EyeDots(color: Color = P.primary, dot: Dp = 8.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(dot * 0.55f), verticalAlignment = Alignment.CenterVertically) {
        repeat(2) { Box(Modifier.size(dot).clip(CircleShape).background(color)) }
    }
}

private object Case {
    const val ASPECT = 0.99f
    val frontX = 0.05f..0.95f
    val frontY = 0.13f..0.935f
    const val TOP_Y = 0.06f
    const val RIM = 0.045f
    const val CORNER = 0.05f
}

/** NOCTIS from the front: the white plastic case with its top just in view, the black glass almost edge to edge with a small white
 *  border, and the eyes. Touch it and the eyes follow your finger; tap it and they hop. */
@Composable
fun NoctisDevice(modifier: Modifier = Modifier, mood: Mood = Mood.Rest, hopSignal: Int = 0, bloom: Float = 0.5f, interactive: Boolean = true, wakeUp: Boolean = false) {
    val reduce = rememberReducedMotion()
    var hop by remember { mutableIntStateOf(0) }
    val eyes = rememberEyes(mood, hop + hopSignal, reduce, wakeUp = wakeUp)
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val touchable = if (interactive) Modifier.pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown()
            var moved = 0f
            var last = down.position
            val lookTo = { p: Offset ->
                scope.launch { eyes.lookX.animateTo(((p.x - size.width / 2f) / size.width * 2.4f).coerceIn(-1f, 1f), spring(0.8f, 400f)) }
                scope.launch { eyes.lookY.animateTo(((p.y - size.height * 0.5f) / size.height * 2.4f).coerceIn(-1f, 1f), spring(0.8f, 400f)) }
            }
            lookTo(down.position)
            while (true) {
                val ev = awaitPointerEvent()
                val c = ev.changes.firstOrNull() ?: break
                if (!c.pressed) break
                moved += hypot(c.position.x - last.x, c.position.y - last.y)
                last = c.position
                lookTo(c.position)
            }
            scope.launch { eyes.lookX.animateTo(0f, spring(0.8f, 160f)) }
            scope.launch { eyes.lookY.animateTo(0f, spring(0.8f, 160f)) }
            if (moved < 24f) hop++
        }
    } else Modifier
    BoxWithConstraints(modifier.aspectRatio(Case.ASPECT).then(touchable).semantics { contentDescription = "NOCTIS" }) {
        Canvas(Modifier.fillMaxSize()) { drawCase() }
        // The eyes sit in a square across the glass, a touch below its middle, as on the real device (same as the iPhone app).
        val w = maxWidth
        val h = maxHeight
        val rim = w * Case.RIM
        val glassL = w * Case.frontX.start + rim
        val glassW = w * (Case.frontX.endInclusive - Case.frontX.start) - rim * 2
        val glassT = h * Case.frontY.start + rim
        val glassH = h * (Case.frontY.endInclusive - Case.frontY.start) - rim * 2
        val side = glassW * 0.52f
        val pad = side * 0.6f                                   // room for the glow to fade out instead of stopping at an edge
        Eyes(eyes, Modifier.offset(x = glassL + glassW / 2 - side / 2 - pad, y = glassT + glassH * 0.52f - side / 2 - pad)
            .size(side + pad * 2), bloom = bloom, inset = 0.6f / 2.2f)
    }
}

private fun DrawScope.drawCase() {
    val w = size.width
    val h = size.height
    val light = Color(0xFFF7F6F3)
    val mid = Color(0xFFEAE8E4)
    val grain = Color(0xFF9C978F)
    val frontL = w * Case.frontX.start
    val frontT = h * Case.frontY.start
    val front = Rect(Offset(frontL, frontT), Size(w * (Case.frontX.endInclusive - Case.frontX.start), h * (Case.frontY.endInclusive - Case.frontY.start)))
    val corner = w * Case.CORNER

    // the table
    val floorW = front.width + w * 0.04f
    drawOval(Brush.radialGradient(listOf(Color.Black.copy(alpha = 0.32f), Color.Transparent), center = Offset(front.center.x, front.bottom),
        radius = floorW * 0.5f), topLeft = Offset(front.left - w * 0.02f, front.bottom - h * 0.035f), size = Size(floorW, h * 0.07f))

    // the top, just in view
    val topY = h * Case.TOP_Y
    drawRoundRect(Brush.verticalGradient(listOf(light.copy(alpha = 0.92f), light), startY = topY, endY = front.top),
        topLeft = Offset(front.left, topY), size = Size(front.width, front.top - topY + corner * 2), cornerRadius = CornerRadius(corner))
    drawRoundRect(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.12f), Color.Transparent), startY = topY, endY = topY + h * 0.02f),
        topLeft = Offset(front.left, topY), size = Size(front.width, h * 0.02f), cornerRadius = CornerRadius(corner))
    // the microphone, a small hole in the top
    val micW = w * 0.018f
    drawOval(grain.copy(alpha = 0.9f), topLeft = Offset(front.center.x + front.width * 0.08f - micW / 2, (topY + front.top) / 2 - w * 0.0045f), size = Size(micW, w * 0.009f))
    drawOval(Color.Black.copy(alpha = 0.6f), topLeft = Offset(front.center.x + front.width * 0.08f - micW * 0.4f, (topY + front.top) / 2 - w * 0.0045f - w * 0.003f + w * 0.0018f),
        size = Size(micW * 0.8f, w * 0.0054f))

    // the front
    drawRoundRect(Brush.verticalGradient(0f to light, 0.55f to mid, 1f to mid, startY = front.top, endY = front.bottom),
        topLeft = front.topLeft, size = front.size, cornerRadius = CornerRadius(corner))
    drawRoundRect(Brush.horizontalGradient(0f to Color.Black.copy(alpha = 0.06f), 0.12f to Color.Transparent, 0.84f to Color.Transparent,
        1f to Color.Black.copy(alpha = 0.12f), startX = front.left, endX = front.right),
        topLeft = front.topLeft, size = front.size, cornerRadius = CornerRadius(corner))
    drawRoundRect(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.10f)), startY = front.center.y, endY = front.bottom),
        topLeft = front.topLeft, size = front.size, cornerRadius = CornerRadius(corner))
    // a hairline around the white, so it holds its shape on a white page
    drawRoundRect(Color.Black.copy(alpha = 0.09f), topLeft = front.topLeft, size = front.size, cornerRadius = CornerRadius(corner),
        style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1f))
    // the edge between the top and the front catches the light
    drawLine(Color.White.copy(alpha = 0.5f), Offset(front.left + corner, front.top + 0.4f), Offset(front.right - corner, front.top + 0.4f),
        strokeWidth = maxOf(1f, w * 0.0025f))

    // the glass
    val rim = w * Case.RIM
    val glass = Rect(Offset(front.left + rim, front.top + rim), Size(front.width - rim * 2, front.height - rim * 2))
    val gc = CornerRadius(corner * 0.45f)
    drawRoundRect(grain.copy(alpha = 0.55f), topLeft = Offset(glass.left - w * 0.004f, glass.top - w * 0.006f),
        size = Size(glass.width + w * 0.008f, glass.height + w * 0.008f), cornerRadius = CornerRadius(corner * 0.45f + w * 0.004f))
    drawRoundRect(Color.White.copy(alpha = 0.45f), topLeft = Offset(glass.left - w * 0.002f, glass.top + w * 0.004f),
        size = Size(glass.width + w * 0.004f, glass.height), cornerRadius = gc)
    drawRoundRect(Brush.verticalGradient(listOf(Color(0xFF0F0F10), Color(0xFF050505)), startY = glass.top, endY = glass.bottom),
        topLeft = glass.topLeft, size = glass.size, cornerRadius = gc)
    // the glass sits a little below the rim: a thin shadow along its top
    val shade = maxOf(1f, w * 0.012f)
    drawRect(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.85f), Color.Transparent), startY = glass.top, endY = glass.top + shade),
        topLeft = Offset(glass.left + gc.x, glass.top), size = Size(glass.width - gc.x * 2, shade))
    drawRoundRect(Color.White.copy(alpha = 0.07f), topLeft = glass.topLeft, size = glass.size, cornerRadius = gc,
        style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1f))
    // a window across the room, softly reflected on the right
    drawRect(Brush.horizontalGradient(listOf(Color.Transparent, Color.White.copy(alpha = 0.035f), Color.Transparent),
        startX = glass.left + glass.width * 0.66f, endX = glass.left + glass.width * 0.9f),
        topLeft = Offset(glass.left + glass.width * 0.66f, glass.top + 2f), size = Size(glass.width * 0.24f, glass.height - 4f))
}

@Composable
fun rememberReducedMotion(): Boolean {
    val ctx = LocalContext.current
    return remember {
        try { android.provider.Settings.Global.getFloat(ctx.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
        catch (e: Exception) { false }
    }
}

private val NightDisplayModes = listOf("Eyes", "Dim clock", "Dark", "Red dim")
private val NightDisplayDescriptions = listOf(
    "Tap the sleepy eyes for the time.",
    "Keep the time softly lit.",
    "Screen off until a tap or alarm.",
    "Soft red clock for dark rooms.",
)

/** Night display mode control on NOCTIS (`display: 0..3`, matching firmware and cloud). */
@Composable
fun NightDisplaySection(ui: Ui, m: AppModel) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val haptic = Haptic()
    val remoteMode = ui.remote?.display
    var selected by remember { mutableIntStateOf(remoteMode ?: 0) }
    LaunchedEffect(remoteMode) { if (remoteMode != null) selected = remoteMode }

    LabeledSection("Night display", "How NOCTIS’s screen looks while you sleep.") {
        Segmented(
            items = NightDisplayModes,
            selected = selected,
            onSelect = { mode ->
                val previous = selected
                selected = mode
                scope.launch {
                    val ok = m.control(jsonOf("key" to "display", "value" to mode))
                    if (!ok) selected = ui.remote?.display ?: previous
                    haptic(if (ok) HapticFeedbackType.Confirm else HapticFeedbackType.Reject)
                }
            },
            title = "Night display",
        )
        Footnote(NightDisplayDescriptions[selected.coerceIn(0, NightDisplayDescriptions.lastIndex)])
    }
}
