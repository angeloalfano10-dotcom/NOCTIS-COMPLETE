package tech.offhours.noctis.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Color
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.unit.dp
import tech.offhours.noctis.data.AiSettings

@Composable
fun Radio(on: Boolean) {
    // As on the iPhone: an empty ring, and a filled amber circle with a tick that pops in when chosen.
    val k by androidx.compose.animation.core.animateFloatAsState(if (on) 1f else 0f, Pace.bouncy(), label = "radio")
    Box(Modifier.size(24.dp).clip(CircleShape).border(1.5.dp, P.tertiary.copy(alpha = 1f - k), CircleShape), contentAlignment = Alignment.Center) {
        Box(Modifier.size(24.dp).graphicsLayer { scaleX = k; scaleY = k; alpha = k.coerceIn(0f, 1f) }.clip(CircleShape).background(P.accent), contentAlignment = Alignment.Center) {
            Glyph(Glyphs.Check, tint = P.onAccent, size = 16.dp)
        }
    }
}

fun personalitySummary(p: String) = when (p) {
    "Warm" -> "Friendly and kind, like a friend"
    "Calm" -> "Soft and soothing, for bedtime"
    else -> "Clear and to the point, no small talk"
}

fun personalitySample(p: String, name: String): String {
    val who = name.trim()
    return when (p) {
        "Warm" -> "Morning" + (if (who.isEmpty()) "" else ", $who") + ". Coffee with Sam at nine, so there’s time for a slow breakfast."
        "Calm" -> "Coffee with Sam, at nine. Nothing before that. Take your time."
        else -> "09:00, coffee with Sam. Nothing before it."
    }
}

/** A choice drawn as a card: selected ones carry an amber ring. */
@Composable
fun ChoiceCard(on: Boolean, label: String, onPick: () -> Unit, modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val ring by androidx.compose.animation.animateColorAsState(if (on) P.accent else Color.Transparent, Pace.state(), label = "ring")
    Column(modifier.fillMaxWidth().pressable(onPick, role = Role.RadioButton, scale = 0.98f, dim = 1f, haptic = true).clip(CardShape).background(P.card)
        .border(2.dp, ring, CardShape).semantics { selected = on }.padding(18.dp).semantics { contentDescription = label },
        verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}

@Composable
fun PersonalityPicker(selected: String, name: String, onPick: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        AiSettings.PERSONALITIES.forEach { p ->
            val on = p == selected
            ChoiceCard(on, "$p. ${personalitySummary(p)}. Example: ${personalitySample(p, name)}", { if (!on) onPick(p) }) {
                Row(verticalAlignment = Alignment.Top) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Txt(p, T.Headline, P.primary); Txt(personalitySummary(p), T.Small, P.secondary)
                    }
                    Radio(on)
                }
                Txt(personalitySample(p, name), T.Small, if (on) P.primary else P.secondary,
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(if (on) P.accent.copy(alpha = 0.14f) else P.fill).padding(12.dp))
            }
        }
    }
}

fun isFemale(v: String) = v in listOf("Emily", "Sarah", "Skye")

@Composable
fun VoicePicker(selected: String, onPick: (String) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        listOf("Female" to "Emily", "Male" to "Smith").forEach { (title, voice) ->
            val on = isFemale(selected) == (title == "Female")
            ChoiceCard(on, "$title voice", { if (!on) onPick(voice) }, Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    VoiceMark(low = title == "Male"); Box(Modifier.weight(1f)); Radio(on)
                }
                Txt(title, T.Headline, P.primary)
            }
        }
    }
}

@Composable
private fun VoiceMark(low: Boolean) {
    val base = if (low) listOf(0.35f, 0.55f, 0.7f, 0.5f, 0.3f) else listOf(0.45f, 0.8f, 1f, 0.7f, 0.4f)
    Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.height(26.dp)) {
        base.forEach { h -> Box(Modifier.width(4.dp).height((26 * h).dp).clip(CircleShape).background(P.accent)) }
    }
}
