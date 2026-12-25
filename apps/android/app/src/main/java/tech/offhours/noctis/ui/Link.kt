package tech.offhours.noctis.ui

import androidx.compose.animation.core.animateFloat
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.dp
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Pairing
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.Pairing as PairingRules

/** The shape of one eye: a soft round top and a tighter rounded base. The code cells take it, so each digit lands in an eye. */
val DomeShape = androidx.compose.foundation.shape.GenericShape { size, _ ->
    val w = size.width; val h = size.height
    val ry = minOf(w / 2f, h * 0.62f)
    val br = minOf(w * 0.14f, h * 0.3f)
    moveTo(0f, ry)
    arcTo(androidx.compose.ui.geometry.Rect(0f, 0f, w, ry * 2f), 180f, 180f, false)
    lineTo(w, h - br)
    quadraticTo(w, h, w - br, h)
    lineTo(br, h)
    quadraticTo(0f, h, 0f, h - br)
    close()
}

/** Six eyes for the code NOCTIS reads out, over one real text field so paste, autofill and TalkBack all work. A typed digit
 *  lights its eye up and pops in; a wrong code shakes the row; while checking, the eyes breathe. */
@Composable
fun CodeInput(code: String, onChange: (String) -> Unit, onDone: () -> Unit, modifier: Modifier = Modifier, error: Boolean = false, working: Boolean = false) {
    val focus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    val shake = remember { androidx.compose.animation.core.Animatable(0f) }
    val reduce = rememberReducedMotion()
    androidx.compose.runtime.LaunchedEffect(error) {
        if (error && !reduce) for (x in listOf(-12f, 10f, -7f, 4f, 0f)) shake.animateTo(x, androidx.compose.animation.core.tween(55))
    }
    val breath = androidx.compose.animation.core.rememberInfiniteTransition(label = "breath").animateFloat(1f, 0.55f,
        androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween<Float>(700), androidx.compose.animation.core.RepeatMode.Reverse), label = "b")
    BasicTextField(
        value = code,
        onValueChange = { v ->
            val parsedLink = PairingRules.parseCodeOrLink(v)
            val next = if (parsedLink != null && v.contains("noctis://", ignoreCase = true)) {
                parsedLink
            } else {
                v.filter { it.isDigit() }.take(6)
            }
            onChange(next)
        },
        modifier = modifier.fillMaxWidth().focusRequester(focus).onFocusChanged { focused = it.isFocused }
            .semantics { contentDescription = "Six-digit code from NOCTIS" },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { onDone() }), singleLine = true,
        textStyle = TextStyle(color = Color.Transparent), cursorBrush = SolidColor(Color.Transparent),
        decorationBox = { inner ->
            Box(Modifier.fillMaxWidth().graphicsLayer { translationX = shake.value * density }) {
                Row(Modifier.fillMaxWidth().widthIn(max = 380.dp).align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (i in 0 until 6) {
                        val filled = i < code.length
                        val next = focused && i == code.length && !working
                        val pop by animateFloatAsState(if (filled) 1f else 0.6f, Pace.bouncy(), label = "pop")
                        val fill by androidx.compose.animation.animateColorAsState(if (filled) P.primary else P.card, Pace.state(), label = "fill")
                        val edge = when { next -> P.accent; error -> P.error; else -> P.hair }
                        Box(Modifier.weight(1f).aspectRatio(0.82f).graphicsLayer { alpha = if (working && filled) breath.value else 1f }
                            .clip(DomeShape).background(fill).border(if (next) 2.5.dp else 1.dp, edge, DomeShape),
                            contentAlignment = Alignment.Center) {
                            Txt(code.getOrNull(i)?.toString() ?: "", T.Code, if (P.dark) Color.Black else Color.White,
                                Modifier.graphicsLayer { scaleX = pop; scaleY = pop; alpha = if (filled) 1f else 0f })
                        }
                    }
                }
                Box(Modifier.matchParentSize().alpha(0.01f)) { inner() }
            }
        })
}

/** How to link NOCTIS: the two steps, the six boxes, the button. Used in setup and in the NOCTIS tab. */
@Composable
fun LinkPanel(ui: Ui, m: AppModel, onLinked: () -> Unit, showsHeading: Boolean = true, headingStyle: TextStyle = T.Title,
              showsContinue: Boolean = true) {
    val heading = headingStyle.copy(lineBreak = LineBreak.Heading)
    val actions = LocalActions.current
    var code by remember { mutableStateOf("") }
    var local by remember { mutableStateOf<String?>(null) }
    val working = ui.pairing == Pairing.Working
    val failure = (ui.pairing as? Pairing.Failed)?.text ?: local

    fun submit() {
        local = null
        m.dismissPairingError()
        val normalized = PairingRules.parseCodeOrLink(code)
        if (normalized == null) { local = "Enter the six digits or a valid pairing link."; return }
        actions.consentThen { m.pair(normalized) }
    }

    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        if (ui.linked) {
            Txt("Linked to ${ui.boardName}.", heading, P.primary)
            Txt("This phone can change NOCTIS’s settings. You can unlink it any time in the NOCTIS tab.", T.Body, P.secondary)
            if (showsContinue) PillButton("Continue", onLinked)
        } else {
            if (showsHeading) Txt("Link your NOCTIS.", heading, P.primary, Modifier.semantics { heading() })
            Tile {
                Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Step(1, "Hold NOCTIS’s face and say “Link my phone.”", "No wake word. It only listens while you hold it.")
                    Step(2, "Enter the six-digit code.", "Type it here or open a NOCTIS pairing link. It works for 10 minutes.")
                }
            }
            CodeInput(code, { code = it; if (local != null) local = null; m.dismissPairingError() }, ::submit, error = failure != null, working = working)
            failure?.let { Notice(it, NoticeKind.Error) }
            PillButton("Link NOCTIS", ::submit, busy = working, enabled = code.length == 6)
            Txt("You’ll be asked to agree to sharing before anything is sent.", T.Footnote, P.secondary)
        }
    }
    if (!ui.linked) {
        Box(Modifier.fillMaxWidth().padding(top = 12.dp), contentAlignment = Alignment.Center) {
            // The small capsule holds one line only; with large text the full-width button can wrap instead of cutting off.
            if (LocalDensity.current.fontScale > 1.15f) PillButton("Look around with sample data", actions.preview, kind = Kind.Secondary)
            else SmallPill("Look around with sample data", actions.preview)
        }
    }
}

@Composable
private fun Step(n: Int, title: String, detail: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(28.dp).clip(CircleShape).background(P.accent), contentAlignment = Alignment.Center) {
            Txt("$n", T.Eyebrow.copy(fontFamily = Rounded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold), P.onAccent)
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) { Txt(title, T.Label.copy(lineBreak = LineBreak.Heading), P.primary); Txt(detail, T.Small.copy(lineBreak = LineBreak.Paragraph), P.secondary) }
    }
}
