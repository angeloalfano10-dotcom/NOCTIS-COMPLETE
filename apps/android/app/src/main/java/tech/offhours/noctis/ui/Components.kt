@file:OptIn(ExperimentalMaterial3Api::class)

package tech.offhours.noctis.ui

import androidx.compose.material3.SheetValue
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.random.Random

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.statusBars
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.withFrameMillis
import androidx.compose.runtime.produceState
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.rememberTextMeasurer
import kotlin.math.PI
import kotlin.math.sin

val CardShape = RoundedCornerShape(22.dp)
val PillShape = RoundedCornerShape(50)
val Margin = 20.dp
/** Where a row's words start when it has an icon: the line between rows starts here, as on the iPhone. */
val RowInset = 60.dp
/** Room at the bottom of a tab page, so the last card scrolls clear of the floating tab bar. */
val TabBarRoom = 124.dp

@Composable
fun Txt(text: String, style: TextStyle = T.Body, color: Color = P.primary, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE,
        align: TextAlign? = null) =
    Text(text, modifier, color = color, style = style, maxLines = maxLines, textAlign = align, overflow = if (maxLines < Int.MAX_VALUE) TextOverflow.Ellipsis else TextOverflow.Clip)

@Composable
fun Haptic(): (HapticFeedbackType) -> Unit { val h = LocalHapticFeedback.current; return { h.performHapticFeedback(it) } }

// ---------------------------------------------------------------- motion

/** The app's speeds, the same four as the iPhone app. Springs for anything that moves in space (Material 3 Expressive and
 *  Apple both use them: they can be caught mid-way and never stop with a jolt). */
object Pace {
    fun <T> press() = spring<T>(dampingRatio = 0.6f, stiffness = 900f)
    fun <T> state() = spring<T>(dampingRatio = 0.82f, stiffness = 650f)
    fun <T> page() = spring<T>(dampingRatio = 0.86f, stiffness = 260f)
    fun <T> bouncy() = spring<T>(dampingRatio = 0.58f, stiffness = 380f)
}

/** A press that feels physical: the thing shrinks a little under the finger and springs back. No ripple, as on the iPhone. */
fun Modifier.pressable(onClick: (() -> Unit)?, enabled: Boolean = true, role: Role = Role.Button, scale: Float = 0.97f, dim: Float = 0.9f,
                       label: String? = null, haptic: Boolean = false): Modifier = composed {
    if (onClick == null) return@composed this
    val src = remember { MutableInteractionSource() }
    val pressed by src.collectIsPressedAsState()
    val k by animateFloatAsState(if (pressed) scale else 1f, Pace.press(), label = "press")
    val a by animateFloatAsState(if (pressed) dim else 1f, Pace.press(), label = "dim")
    val h = LocalHapticFeedback.current
    this.graphicsLayer { scaleX = k; scaleY = k; alpha = a }
        .clickable(src, indication = null, enabled = enabled, role = role, onClickLabel = label) {
            if (haptic) h.performHapticFeedback(HapticFeedbackType.ContextClick)
            onClick()
        }
}

/** Counts the pieces of a page as they first appear, so each can arrive a moment after the one above it. */
class RiseOrder { var next = 0 }
val LocalRise = compositionLocalOf<RiseOrder?> { null }

/** Arrives softly: fades in and rises 18 dp on a spring, a beat after the piece above it. Still with reduced motion. */
fun Modifier.rise(): Modifier = composed {
    val order = LocalRise.current
    val reduce = rememberReducedMotion()
    val index = remember { order?.let { it.next++ } ?: 0 }
    val t = remember { Animatable(if (reduce || order == null) 1f else 0f) }
    LaunchedEffect(Unit) {
        if (t.value < 1f) { delay(55L * index.coerceAtMost(7)); t.animateTo(1f, spring(dampingRatio = 0.9f, stiffness = 170f)) }
    }
    graphicsLayer { alpha = t.value.coerceIn(0f, 1f); translationY = (1f - t.value) * 18.dp.toPx() }
}

// ---------------------------------------------------------------- pages and sections

private val BarHeight = 52.dp

/** A tab's page, built like the iPhone's: a large title that scrolls up under a quiet bar, where a small centred title
 *  takes over; the profile button at the top right; the cards; and room at the bottom for the floating tab bar. */
@Composable
fun TabPage(title: String, avatar: (@Composable () -> Unit)?, onBack: (() -> Unit)? = null, backLabel: String = "Back",
            bottomRoom: Dp = TabBarRoom, banner: (@Composable () -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val scroll = rememberScrollState()
    val density = LocalDensity.current
    var titleBottom by remember { mutableIntStateOf(Int.MAX_VALUE) }
    val collapsed by remember { derivedStateOf { scroll.value > titleBottom } }
    val bar by animateFloatAsState(if (collapsed) 1f else 0f, tween(180), label = "bar")
    val order = remember { RiseOrder() }
    Box(Modifier.fillMaxSize().background(P.page)) {
        CompositionLocalProvider(LocalRise provides order) {
            Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
                Spacer(Modifier.statusBarsPadding().height(BarHeight))
                Txt(title, T.LargeTitle, P.primary, Modifier.padding(horizontal = Margin).padding(top = 2.dp, bottom = 10.dp)
                    // It sits just under the bar, so once the page has scrolled by its height it has gone under the bar.
                    .onGloballyPositioned { titleBottom = it.size.height - with(density) { 6.dp.roundToPx() } }
                    .graphicsLayer {
                        // The large title shrinks a touch as it slides under the bar, the way the iPhone's does.
                        val p = (scroll.value / 120f).coerceIn(0f, 1f)
                        val k = 1f - 0.04f * p
                        scaleX = k; scaleY = k; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 1f)
                        alpha = 1f - bar
                    }
                    .semantics { heading() })
                Column(Modifier.padding(horizontal = Margin).padding(top = 4.dp, bottom = bottomRoom).navigationBarsPadding(),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    if (banner != null) banner()
                    Column(verticalArrangement = Arrangement.spacedBy(28.dp), content = content)
                }
            }
        }
        TopBar(title, bar, onBack, backLabel, avatar)
    }
}

/** The bar at the top: see-through over the page until the large title scrolls under it, then solid with a hairline (without a blur, words showed through). */
@Composable
private fun TopBar(title: String, shown: Float, onBack: (() -> Unit)?, backLabel: String, trailing: (@Composable () -> Unit)?) {
    val page = P.page
    val hair = P.hair
    Box(Modifier.fillMaxWidth().drawBehind {
        drawRect(page.copy(alpha = shown))
        drawRect(hair.copy(alpha = hair.alpha * shown), topLeft = Offset(0f, size.height - 0.5.dp.toPx()), size = Size(size.width, 0.5.dp.toPx()))
    }.statusBarsPadding().height(BarHeight)) {
        Txt(title, T.Headline, P.primary, Modifier.align(Alignment.Center).padding(horizontal = 96.dp).graphicsLayer { alpha = shown }, maxLines = 1)
        if (onBack != null) BackPill(backLabel, onBack, Modifier.align(Alignment.CenterStart).padding(start = 12.dp))
        if (trailing != null) Box(Modifier.align(Alignment.CenterEnd).padding(end = 12.dp)) { trailing() }
    }
}

/** The back button: a round button with a chevron, as on the iPhone. */
@Composable
fun BackPill(label: String, onClick: () -> Unit, modifier: Modifier = Modifier) =
    RoundButton(Glyphs.Back, "Back to $label", onClick, modifier, tint = P.primary, glyph = 22.dp)

/** A page pushed inside a tab: the same large title, with a back button that names the page under it. */
@Composable
fun SubPage(title: String, onBack: () -> Unit, backLabel: String = "Back", banner: (@Composable () -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) =
    TabPage(title, null, onBack, backLabel, banner = banner, content = content)

/** A round button floating on the page, as the iPhone's toolbar buttons do. */
@Composable
fun RoundButton(icon: ImageVector, label: String, onClick: () -> Unit, modifier: Modifier = Modifier, tint: Color = P.accent, size: Dp = 44.dp,
                glyph: Dp = 26.dp) {
    Box(modifier.size(size).shadow(if (P.dark) 0.dp else 6.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.10f), spotColor = Color.Black.copy(alpha = 0.14f))
        .clip(CircleShape).background(if (P.dark) Color(0xFF2C2C2E) else Color.White).pressable(onClick, label = label, scale = 0.9f, haptic = true),
        contentAlignment = Alignment.Center) {
        Glyph(icon, tint = tint, size = glyph, label = label)
    }
}

@Composable
fun IconTap(icon: ImageVector, label: String, onClick: () -> Unit, tint: Color = P.primary, modifier: Modifier = Modifier) {
    Box(modifier.size(48.dp).clip(CircleShape).pressable(onClick, label = label, scale = 0.9f), contentAlignment = Alignment.Center) {
        Glyph(icon, tint = tint, label = label)
    }
}

/** The profile button at the top right of every tab. */
@Composable
fun Avatar(name: String, onClick: () -> Unit) {
    RoundButton(Glyphs.PersonCircle, "Profile", onClick)
}

/** A person's initial in a soft circle. */
@Composable
fun Initial(name: String, size: Dp = 38.dp) {
    val letter = name.trim().firstOrNull()?.uppercase() ?: ""
    Box(Modifier.size(size).clip(CircleShape).background(P.fill), contentAlignment = Alignment.Center) {
        if (letter.isEmpty()) Glyph(Glyphs.Person, tint = P.secondary, size = size * 0.5f)
        else Txt(letter, T.Headline.copy(fontFamily = Rounded, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold), P.primary)
    }
}

@Composable
fun LabeledSection(title: String, detail: String? = null, trailing: String? = null, modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.rise(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                Txt(title, T.Section, P.primary, Modifier.weight(1f).semantics { heading() })
                if (trailing != null) Txt(trailing, T.Small, P.secondary, Modifier.padding(start = 12.dp))
            }
            if (detail != null) Txt(detail, T.Footnote, P.secondary)
        }
        content()
    }
}

/** A card: white on the grey page (one step lighter in Dark), softly rounded, no border. */
@Composable
fun Tile(modifier: Modifier = Modifier, padding: Dp = 18.dp, selected: Boolean = false, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val m = modifier.fillMaxWidth().pressable(onClick, scale = 0.985f, dim = 0.85f).clip(CardShape).background(P.card)
        .then(if (selected) Modifier.border(2.dp, P.accent, CardShape) else Modifier)
    Column(m.padding(padding), content = content)
}

@Composable fun Hairline(start: Dp = 16.dp) = Box(Modifier.fillMaxWidth().padding(start = start).height(0.5.dp).background(P.hair))

@Composable
fun Footnote(text: String, modifier: Modifier = Modifier) = Txt(text, T.Footnote, P.secondary, modifier.padding(horizontal = 4.dp))

@Composable
fun Chevron() = Glyph(Glyphs.Chevron, tint = P.tertiary.copy(alpha = 0.8f), size = 16.dp)

/** One row, as in Settings: an icon in amber, a title, a line under it, something on the right. */
@Composable
fun RowItem(glyph: ImageVector? = null, title: String, detail: String? = null, onClick: (() -> Unit)? = null,
            titleColor: Color = P.primary, glyphTint: Color = P.accent, trailing: @Composable (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).pressable(onClick, scale = 1f, dim = 0.55f).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        if (glyph != null) Box(Modifier.width(30.dp), contentAlignment = Alignment.Center) { Glyph(glyph, tint = glyphTint, size = 23.dp) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Txt(title, T.Label, titleColor)
            if (!detail.isNullOrEmpty()) Txt(detail, T.Small, P.secondary)
        }
        if (trailing != null) trailing()
    }
}

// ---------------------------------------------------------------- buttons

enum class Kind { Primary, Secondary, Destructive, Quiet }

@Composable
fun PillButton(title: String, onClick: () -> Unit, modifier: Modifier = Modifier, kind: Kind = Kind.Primary, busy: Boolean = false,
               icon: ImageVector? = null, enabled: Boolean = true, onNight: Boolean = false) {
    val (bg, fg) = when (kind) {
        Kind.Primary -> (if (onNight) Night.Lamp else P.accent) to (if (onNight) Night.Black else P.onAccent)
        Kind.Secondary -> (if (onNight) Color(0x2EFFFFFF) else P.fill) to (if (onNight) Night.Text else P.primary)
        Kind.Destructive -> P.error.copy(alpha = 0.12f) to P.error
        Kind.Quiet -> Color.Transparent to (if (onNight) Night.Lamp else P.accent)
    }
    // A faded amber with pale words can't be read, so a switched-off button turns plain grey instead.
    val off = !enabled && kind == Kind.Primary && !onNight
    val back = if (off) P.fill else bg
    val ink = if (off) P.secondary else fg
    Box(modifier.fillMaxWidth().heightIn(min = if (kind == Kind.Quiet) 44.dp else 52.dp).alpha(if (enabled || off) 1f else 0.4f)
        .pressable(if (busy) null else onClick, enabled = enabled, scale = if (kind == Kind.Quiet) 0.98f else 0.97f, haptic = kind != Kind.Quiet)
        .clip(PillShape).background(back).padding(horizontal = if (kind == Kind.Quiet) 12.dp else 22.dp, vertical = 8.dp)
        .semantics { if (busy) contentDescription = "$title, working" },
        contentAlignment = Alignment.Center) {
        if (busy) EyesLoader(width = 46.dp, color = ink)
        else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (icon != null) Glyph(icon, tint = ink, size = 20.dp)
            Txt(title, T.Button, ink, align = TextAlign.Center)
        }
    }
}

/** A small capsule button: "Add another", "Check again". */
@Composable
fun SmallPill(title: String, onClick: () -> Unit, modifier: Modifier = Modifier, busy: Boolean = false, icon: ImageVector? = null,
              kind: Kind = Kind.Secondary) {
    val prominent = kind == Kind.Primary
    val fg = when { prominent -> P.onAccent; kind == Kind.Destructive -> P.error; else -> P.primary }
    Box(modifier.heightIn(min = 44.dp).pressable(if (busy) null else onClick, haptic = true), contentAlignment = Alignment.Center) {
        Box(Modifier.heightIn(min = 34.dp).clip(PillShape).background(if (prominent) P.accent else P.fill).padding(horizontal = 16.dp, vertical = 6.dp),
            contentAlignment = Alignment.Center) {
            if (busy) EyesLoader(width = 34.dp, color = if (prominent) P.onAccent else P.secondary)
            else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (icon != null) Glyph(icon, tint = fg, size = 16.dp)
                Txt(title, T.Eyebrow, fg, maxLines = 1)
            }
        }
    }
}

enum class NoticeKind { Info, Error, Good }

/** A short note in the page: an icon and a line, no box, as on the iPhone. */
@Composable
fun Notice(text: String, kind: NoticeKind = NoticeKind.Info, modifier: Modifier = Modifier) {
    val color = when (kind) { NoticeKind.Error -> P.error; NoticeKind.Good -> P.ok; else -> P.secondary }
    Row(modifier.fillMaxWidth().padding(horizontal = 4.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Glyph(if (kind == NoticeKind.Good) Glyphs.Check else Glyphs.Info, tint = color, size = 17.dp, modifier = Modifier.padding(top = 1.dp))
        Txt(text, T.Small, if (kind == NoticeKind.Error) P.error else P.secondary, Modifier.weight(1f))
    }
}

// ---------------------------------------------------------------- inputs

@Composable
fun NoctisField(title: String, value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, prompt: String = "",
                keyboard: KeyboardType = KeyboardType.Text, caps: KeyboardCapitalization = KeyboardCapitalization.None,
                ime: ImeAction = ImeAction.Next, onDone: (() -> Unit)? = null, password: Boolean = false, minLines: Int = 1,
                singleLine: Boolean = true, supporting: String? = null, error: Boolean = false, trailing: @Composable (() -> Unit)? = null) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Txt(title, T.Eyebrow, P.secondary, Modifier.padding(horizontal = 4.dp))
        OutlinedTextField(
            value = value, onValueChange = onChange, modifier = Modifier.fillMaxWidth(), singleLine = singleLine, minLines = minLines,
            placeholder = { Txt(prompt, T.Body, P.tertiary) }, textStyle = T.Body.copy(color = P.primary), shape = RoundedCornerShape(14.dp),
            isError = error, trailingIcon = trailing,
            visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(keyboardType = keyboard, capitalization = caps, imeAction = ime),
            keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }, onNext = { }, onGo = { onDone?.invoke() }),
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = P.accent, unfocusedBorderColor = Color.Transparent, errorBorderColor = P.error, cursorColor = P.accent,
                focusedContainerColor = P.card, unfocusedContainerColor = P.card, errorContainerColor = P.card))
        if (supporting != null) Txt(supporting, T.Footnote, if (error) P.error else P.secondary, Modifier.padding(horizontal = 4.dp))
    }
}

/** The iPhone's segmented control: a grey track, and a white piece that slides to the choice on a spring. */
@Composable
fun Segmented(items: List<String>, selected: Int, onSelect: (Int) -> Unit, title: String, modifier: Modifier = Modifier) {
    val haptic = Haptic()
    BoxWithConstraints(modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(P.fill).padding(2.dp)
        .semantics { contentDescription = title }) {
        val n = items.size.coerceAtLeast(1)
        val w = maxWidth / n
        // With large text a label can outgrow its slot. All labels shrink together, so none is cut to "Chi…".
        val style = T.Small.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
        val measurer = rememberTextMeasurer()
        val room = with(LocalDensity.current) { (w - 8.dp).toPx() }
        val widest = items.maxOfOrNull { measurer.measure(it, style, maxLines = 1).size.width } ?: 0
        val fit = if (widest > room) room / widest * 0.95f else 1f   // a little spare: small type runs a touch wide
        val x by animateDpAsState(w * selected.coerceIn(0, n - 1), Pace.state(), label = "seg")
        Box(Modifier.offset(x = x).width(w).heightIn(min = 36.dp).shadow(2.dp, RoundedCornerShape(8.dp), ambientColor = Color.Black.copy(alpha = 0.08f))
            .clip(RoundedCornerShape(8.dp)).background(if (P.dark) Color(0xFF636366) else Color.White))
        Row(Modifier.fillMaxWidth().selectableGroup()) {
            items.forEachIndexed { i, label ->
                val on = i == selected
                Box(Modifier.weight(1f).heightIn(min = 36.dp).selectable(selected = on, role = Role.RadioButton,
                    interactionSource = remember { MutableInteractionSource() }, indication = null,
                    onClick = { if (!on) haptic(HapticFeedbackType.SegmentTick); onSelect(i) }).padding(horizontal = 4.dp),
                    contentAlignment = Alignment.Center) {
                    Txt(label, style.copy(fontSize = style.fontSize * fit, fontWeight = if (on) androidx.compose.ui.text.font.FontWeight.SemiBold else androidx.compose.ui.text.font.FontWeight.Medium),
                        P.primary, align = TextAlign.Center, maxLines = 1)
                }
            }
        }
    }
}

/** The iPhone's switch: amber when on, the white knob sliding across on a spring and stretching a little while pressed. */
@Composable
fun NoctisSwitch(checked: Boolean, onChange: (Boolean) -> Unit, label: String) {
    val haptic = Haptic()
    val src = remember { MutableInteractionSource() }
    val pressed by src.collectIsPressedAsState()
    val x by animateDpAsState(if (checked) 22.dp else 2.dp, Pace.bouncy(), label = "knob")
    val stretch by animateDpAsState(if (pressed) 7.dp else 0.dp, Pace.state(), label = "stretch")
    val track by animateColorAsState(if (checked) P.accent else (if (P.dark) Color(0x52787880) else Color(0x29787880)), tween(200), label = "track")
    Box(Modifier.size(width = 51.dp, height = 31.dp).clip(PillShape).background(track)
        .clickable(src, indication = null, role = Role.Switch) { haptic(HapticFeedbackType.ToggleOn); onChange(!checked) }
        .semantics { contentDescription = label; toggleableState = androidx.compose.ui.state.ToggleableState(checked) }) {
        Box(Modifier.offset(x = if (checked) x - stretch else x, y = 2.dp).size(width = 27.dp + stretch, height = 27.dp)
            .shadow(3.dp, PillShape, ambientColor = Color.Black.copy(alpha = 0.15f), spotColor = Color.Black.copy(alpha = 0.2f)).clip(PillShape).background(Color.White))
    }
}

// ---------------------------------------------------------------- sheets

/** A sheet, like the iPhone's: a close button at the top left, a large title, the content scrolling, a bar of buttons below. */
@Composable
fun SheetPage(title: String, onClose: () -> Unit, detail: String? = null, bar: (@Composable ColumnScope.() -> Unit)? = null,
              canDismiss: () -> Boolean = { true }, content: @Composable ColumnScope.() -> Unit) {
    val scroll = rememberScrollState()
    val shown by animateFloatAsState(if (scroll.value > 40) 1f else 0f, tween(180), label = "sheetbar")
    val body: @Composable () -> Unit = {
        Column(Modifier.fillMaxHeight(if (LocalSheetInline.current) 1f else 0.95f).imePadding()) {
            Box(Modifier.fillMaxWidth().height(48.dp).padding(horizontal = 12.dp)) {
                RoundButton(Glyphs.Close, "Close", onClose, Modifier.align(Alignment.CenterStart), tint = P.accent, size = 44.dp, glyph = 18.dp)
                Txt(title, T.Headline, P.primary, Modifier.align(Alignment.Center).padding(horizontal = 60.dp).graphicsLayer { alpha = shown }, maxLines = 1)
            }
            Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = Margin).padding(top = 4.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(26.dp)) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Txt(title, T.LargeTitle, P.primary, Modifier.semantics { heading() })
                    if (detail != null) Txt(detail, T.Body, P.secondary)
                }
                content()
            }
            val hair = P.hair
            if (bar != null) Column(Modifier.fillMaxWidth().background(P.page).drawBehind {
                drawRect(hair, size = Size(size.width, 0.5.dp.toPx()))
            }.padding(horizontal = Margin, vertical = 12.dp).navigationBarsPadding(),
                verticalArrangement = Arrangement.spacedBy(4.dp), content = bar)
            else Spacer(Modifier.navigationBarsPadding())
        }
    }
    if (LocalSheetInline.current) {
        Column(Modifier.fillMaxSize().background(P.page).statusBarsPadding().padding(top = 8.dp)) { body() }
        return
    }
    // A swipe or back must not hide a sheet that still has unsaved words: it stays up and asks.
    val mayHide by rememberUpdatedState(canDismiss)
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { it != SheetValue.Hidden || mayHide() })
    ModalBottomSheet(onDismissRequest = onClose, sheetState = state, containerColor = P.page, contentColor = P.primary,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp), scrimColor = Color.Black.copy(alpha = 0.32f),
        dragHandle = { Box(Modifier.padding(top = 6.dp, bottom = 2.dp).size(36.dp, 5.dp).clip(PillShape).background(P.tertiary.copy(alpha = 0.35f))) },
        contentWindowInsets = { WindowInsets(0) }) { body() }
}

/** Draws sheets in the page instead of over it: only for the pictures the tests take, which can't see a sheet's own window. */
val LocalSheetInline = staticCompositionLocalOf { false }

// ---------------------------------------------------------------- the night window

/** Seconds since this screen started, ticking at about 20 frames a second while [moving]; still otherwise. */
@Composable
fun rememberSkyTime(moving: Boolean): Float {
    val t by produceState(0f, moving) {
        if (!moving) return@produceState
        val start = withFrameMillis { it }
        var last = 0L
        while (true) {
            withFrameMillis { now -> if (now - last >= 50) { last = now; value = (now - start) / 1000f } }
        }
    }
    return t
}

private class Star(val x: Float, val y: Float, val r: Float, val a: Float, val speed: Float, val phase: Float)

private val Stars: List<Star> = run {
    var seed = 0x9E3779B97F4A7C15uL
    fun next(): Float { seed = seed * 6364136223846793005uL + 1442695040888963407uL; return ((seed shr 33) and 0xFFFFFFuL).toFloat() / 0x1000000.toFloat() }
    List(72) {
        val x = next(); val y = next(); val r = 0.45f + next() * 0.75f; val a = 0.25f + next() * 0.6f
        val tw = next() < 0.4f
        Star(x, y, r, a, if (tw) 0.6f + next() * 1.6f else 0f, next() * 6.28f)
    }
}

private fun fall(cycle: Int): FloatArray {
    var seed = (cycle.toULong() * 2654435761uL) xor 0x5DEECE66uL
    fun next(): Float { seed = seed * 6364136223846793005uL + 1442695040888963407uL; return ((seed shr 33) and 0xFFFFFFuL).toFloat() / 0x1000000.toFloat() }
    return floatArrayOf(0.15f + next() * 0.7f, 0.05f + next() * 0.3f, -(0.25f + next() * 0.2f), 0.12f + next() * 0.1f)
}

/** 1 in the small hours, a quarter in the middle of the day. */
private fun starlight(minute: Float): Float {
    val hour = minute / 60f
    val fromMidnight = minOf(hour, 24f - hour)
    val t = ((fromMidnight - 4f) / 6f).coerceIn(0f, 1f)
    return 1f - 0.75f * t * t * (3f - 2f * t)
}

val SkyBlue = Color(0xFF6F8CFF)

/** The night sky NOCTIS lives in, as on the iPhone: deep blue-black, a glow that follows the real time of day (amber at dusk
 *  and dawn, blue in the small hours), stars that twinkle, and now and then one that falls. Dark in Light mode too. */
@Composable
fun NightSky(modifier: Modifier = Modifier, hour: Float, strength: Float = 2.4f, alive: Boolean = true) {
    val reduce = rememberReducedMotion()
    val moving = alive && !reduce
    val t = rememberSkyTime(moving)
    val minute = hour * 60f
    val glow = remember(hour) { Atmosphere.glow(minute) }
    val light = starlight(minute)
    Canvas(modifier) {
        drawRect(Brush.verticalGradient(listOf(Color(0xFF070812), Color(0xFF141018))))
        val reach = maxOf(size.width, size.height)
        fun lamp(c: Color, o: Float, x: Float, y: Float, radius: Float) {
            val center = Offset(size.width * x, size.height * y)
            drawRect(Brush.radialGradient(listOf(c.copy(alpha = minOf(o, 0.85f)), c.copy(alpha = 0f)), center = center, radius = radius))
        }
        lamp(SkyBlue, glow.blue * strength, glow.blueX, glow.blueY, reach * 0.75f)
        lamp(Night.Lamp, glow.amber * strength, glow.amberX, glow.amberY, reach * 0.9f)
        val px = density
        Stars.forEach { s ->
            val shimmer = if (moving && s.speed > 0f) 0.6f + 0.4f * sin(t * s.speed + s.phase) else 1f
            drawCircle(Color.White.copy(alpha = (s.a * light * shimmer).coerceIn(0f, 1f)), radius = s.r * px, center = Offset(s.x * size.width, s.y * size.height * 0.8f))
        }
        if (moving && light > 0.5f) {
            val every = 13f
            val cycle = (t / every).toInt()
            val into = t - cycle * every
            if (into < 0.9f) {
                val f = fall(cycle)
                val p = into / 0.9f
                val head = Offset((f[0] + f[2] * p) * size.width, (f[1] + f[3] * p) * size.height)
                val tail = Offset(head.x - f[2] * size.width * 0.18f, head.y - f[3] * size.height * 0.18f)
                val fade = sin(p * PI.toFloat())
                drawLine(Brush.linearGradient(listOf(Color.White.copy(alpha = 0f), Color.White.copy(alpha = 0.85f * fade * light)), start = tail, end = head),
                    tail, head, strokeWidth = 1.2f * px, cap = StrokeCap.Round)
            }
        }
    }
}

/** A rounded window onto the night, for the one thing a tab is about. What goes in it is set in white. */
@Composable
fun NightWindow(modifier: Modifier = Modifier, hour: Float = 22f, corner: Dp = 30.dp, content: @Composable BoxScope.() -> Unit) {
    val shape = RoundedCornerShape(corner)
    Box(modifier.rise().fillMaxWidth().shadow(if (P.dark) 0.dp else 14.dp, shape, ambientColor = Color(0xFF070812).copy(alpha = 0.25f), spotColor = Color(0xFF070812).copy(alpha = 0.35f))
        .clip(shape).border(1.dp, Color.White.copy(alpha = 0.10f), shape)) {
        NightSky(Modifier.matchParentSize(), hour)
        content()
    }
}

/** 0 at night, 1 in full day: a smooth step around sunrise (6 to 8) and sunset (17 to 19). */
fun dayness(hour: Float): Float {
    fun step(x: Float, a: Float, b: Float) = ((x - a) / (b - a)).coerceIn(0f, 1f)
    return when {
        hour < 12f -> step(hour, 6f, 8f)
        else -> 1f - step(hour, 17f, 19f)
    } * 0.85f
}

/** A tap asks for confirmation. A deliberate hold and TalkBack's action are shortcuts. */
@Composable
fun HoldButton(title: String, hint: String, onDone: () -> Unit, onTap: () -> Unit, modifier: Modifier = Modifier) {
    val progress = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    val haptic = Haptic()
    val complete by rememberUpdatedState(onDone)
    val ask by rememberUpdatedState(onTap)
    var down by remember { mutableStateOf(false) }
    val k by animateFloatAsState(if (down) 0.97f else 1f, Pace.press(), label = "hold")
    Box(modifier.fillMaxWidth().height(androidx.compose.foundation.layout.IntrinsicSize.Min).heightIn(min = 56.dp).graphicsLayer { scaleX = k; scaleY = k }.clip(PillShape).background(Color(0x24FFFFFF)).pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown()
            down = true
            var fired = false
            // Keep gesture timing independent of the user's animation speed and Reduce Motion.
            val animation = scope.launch {
                progress.snapTo(0f)
                progress.animateTo(1f, tween(1000, easing = LinearEasing))
            }
            val hold = scope.launch {
                delay(1000)
                fired = true
                haptic(HapticFeedbackType.LongPress)
                complete()
            }
            try {
                val up = waitForUpOrCancellation()
                if (!fired && up != null) ask()
            } finally {
                hold.cancel()
                animation.cancel()
                down = false
                scope.launch { progress.snapTo(0f) }
            }
        }
    }.semantics(mergeDescendants = true) { contentDescription = "$title. $hint"; role = Role.Button; onClick(label = hint) { complete(); true } },
        contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(progress.value).background(Night.Lamp.copy(alpha = 0.55f)).align(Alignment.CenterStart))
        Txt(title, T.Button, Night.Text, Modifier.padding(horizontal = 22.dp, vertical = 14.dp), align = TextAlign.Center)
    }
}

/** A short line that drops in under the top of the screen and leaves by itself: "Saved", "NOCTIS linked". */
@Composable
fun Toast(text: String?, modifier: Modifier = Modifier) {
    var last by remember { mutableStateOf("") }
    if (text != null) last = text
    AnimatedVisibility(visible = text != null, modifier = modifier, enter = fadeIn(tween(160)) + slideInVertically(Pace.page()) { -it },
        exit = fadeOut(tween(200)) + slideOutVertically(tween(220)) { -it / 2 }) {
        Box(Modifier.padding(horizontal = Margin, vertical = 6.dp).shadow(14.dp, PillShape, ambientColor = Color.Black.copy(alpha = 0.18f), spotColor = Color.Black.copy(alpha = 0.22f))
            .clip(PillShape).background(if (P.dark) Color(0xFF2C2C2E) else Color.White).border(0.5.dp, P.hair, PillShape)
            .padding(horizontal = 20.dp, vertical = 12.dp).semantics { liveRegion = LiveRegionMode.Polite }) {
            Txt(last, T.Label, P.primary, align = TextAlign.Center)
        }
    }
}

// ---------------------------------------------------------------- the floating tab bar

class TabMark(val title: String, val glyph: ImageVector)

/** The tab bar, floating over the page as on the iPhone: a capsule with a soft shadow, and a lens that slides under the
 *  chosen tab on a spring, squashing a little as it goes. The chosen icon gives a small hop. */
@Composable
fun FloatingTabBar(items: List<TabMark>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    val itemW = 86.dp
    val haptic = Haptic()
    val x = remember { Animatable(selected.toFloat()) }
    LaunchedEffect(selected) { x.animateTo(selected.toFloat(), spring(dampingRatio = 0.72f, stiffness = 420f)) }
    val travel = (x.value - selected).let { kotlin.math.abs(it) }.coerceAtMost(1f)
    // Solid: with no blur behind it, words showing through the bar look like a mistake.
    val bar = if (P.dark) Color(0xFF1C1C1E) else Color.White
    Box(modifier.shadow(if (P.dark) 0.dp else 18.dp, PillShape, ambientColor = Color.Black.copy(alpha = 0.10f), spotColor = Color.Black.copy(alpha = 0.16f))
        .clip(PillShape).background(bar).border(0.5.dp, P.hair.copy(alpha = if (P.dark) 0.6f else 0.25f), PillShape).padding(4.dp).selectableGroup()) {
        // The lens: wider while it travels, like a drop of glass.
        Box(Modifier.offset(x = itemW * x.value - itemW * 0.06f * travel).width(itemW + itemW * 0.12f * travel).height(56.dp)
            .clip(PillShape).background(if (P.dark) Color(0x33FFFFFF) else Color(0x14000000)))
        Row {
            items.forEachIndexed { i, item ->
                val on = i == selected
                val hop = remember { Animatable(1f) }
                LaunchedEffect(on) { if (on) { hop.snapTo(0.82f); hop.animateTo(1f, spring(dampingRatio = 0.45f, stiffness = 500f)) } }
                val tint by animateColorAsState(if (on) P.accent else P.primary, tween(160), label = "tab")
                Column(Modifier.width(itemW).height(56.dp).selectable(on, role = Role.Tab, interactionSource = remember { MutableInteractionSource() },
                    indication = null) { if (!on) haptic(HapticFeedbackType.SegmentTick); onSelect(i) },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    Glyph(item.glyph, Modifier.graphicsLayer { scaleX = hop.value; scaleY = hop.value }, tint = tint, size = 26.dp)
                    Spacer(Modifier.height(2.dp))
                    Txt(item.title, T.Caption, tint, maxLines = 1)
                }
            }
        }
    }
}
