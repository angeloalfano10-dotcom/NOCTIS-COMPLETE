package tech.offhours.noctis.ui

import androidx.compose.runtime.saveable.rememberSaveable
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.dp
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.Toolkit

/** First run: link NOCTIS, say how it should talk, learn how sleep works, connect the calendar. Every step can be skipped. */
@Composable
fun SetupScreen(ui: Ui, m: AppModel) {
    val actions = LocalActions.current
    var step by rememberSaveable { mutableIntStateOf(0) }
    var name by rememberSaveable { mutableStateOf(ui.local.ai.nickname) }
    val steps = if (ui.linked) 4 else 3
    var forward by remember { mutableStateOf(true) }

    fun go(to: Int) { val t = to.coerceIn(0, steps - 1); if (t != step) { forward = t > step; step = t } }
    fun saveName() { m.saveAi(ui.local.ai.copy(nickname = name.trim()), confirm = null) }
    fun finish() { saveName(); m.finishSetup() }
    BackHandler(enabled = step > 0) { go(step - 1) }

    Column(Modifier.fillMaxSize().background(P.page).statusBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().height(56.dp).padding(start = 12.dp, end = Margin), verticalAlignment = Alignment.CenterVertically) {
            if (step > 0) RoundButton(Glyphs.Back, "Back", { go(step - 1) }, tint = P.primary, glyph = 22.dp) else Box(Modifier.width(44.dp).height(44.dp))
            Box(Modifier.weight(1f))
            Txt("Step ${step + 1} of $steps", T.Small, P.secondary)
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = Margin), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            repeat(steps) { i ->
                val c by androidx.compose.animation.animateColorAsState(if (i <= step) P.accent else P.fill, Pace.page(), label = "step")
                Box(Modifier.weight(1f).height(4.dp).clip(PillShape).background(c))
            }
        }
        AnimatedContent(step, Modifier.weight(1f), transitionSpec = {
            (slideInHorizontally(Pace.page()) { if (forward) it / 3 else -it / 3 } + fadeIn(androidx.compose.animation.core.tween(220))) togetherWith (slideOutHorizontally(Pace.page()) { if (forward) -it / 4 else it / 4 } + fadeOut(androidx.compose.animation.core.tween(150)))
        }, label = "setup") { s ->
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = Margin, vertical = 18.dp),
                verticalArrangement = Arrangement.spacedBy(18.dp)) {
                when (s) {
                    0 -> {
                        // Smaller on a small phone, so the code boxes are on screen without scrolling as far.
                        val short = LocalConfiguration.current.screenHeightDp < 720
                        NightWindow { NoctisDevice(Modifier.width(if (short) 76.dp else 110.dp).padding(vertical = if (short) 8.dp else 14.dp).align(Alignment.Center), bloom = 0.55f) }
                        LinkPanel(ui, m, onLinked = { go(1) }, headingStyle = T.Display, showsContinue = false)
                    }
                    1 -> {
                        Txt("How should it talk to you?", T.Display.copy(lineBreak = LineBreak.Heading), P.primary, Modifier.semantics { heading() })
                        Txt("You can change this any time, or just ask NOCTIS to be calmer.", T.Body, P.secondary)
                        NoctisField("What should NOCTIS call you?", name, { name = it }, prompt = "Your first name", caps = KeyboardCapitalization.Words,
                            ime = ImeAction.Done)
                        PersonalityPicker(ui.local.ai.personality, name) { p -> m.saveAi(ui.local.ai.copy(personality = p), confirm = null) }
                        LabeledSection("Voice") { VoicePicker(ui.local.ai.voice) { v -> m.saveAi(ui.local.ai.copy(voice = v), confirm = null) } }
                    }
                    2 -> {
                        Txt("Your room overnight.", T.Display.copy(lineBreak = LineBreak.Heading), P.primary, Modifier.semantics { heading() })
                        Txt("Leave your phone outside the bedroom. Swipe down on NOCTIS and tap Start sleep. Come back for the report in the morning.", T.Body, P.secondary)
                        Tile(padding = 0.dp) {
                            RowItem(Glyphs.Moon, "Quiet and active periods", "See when your room was quiet, when it was active and when readings were missing.")
                            Hairline(RowInset)
                            RowItem(Glyphs.Alarm, "A gentler alarm", "Within your wake window, NOCTIS can ring early if it hears you stir.")
                            Hairline(RowInset)
                            RowItem(Glyphs.Shield, "No sleep audio saved", "NOCTIS counts changes in room sound. Your phone gets numbers only.")
                        }
                        Footnote("Your phone never needs microphone access. Room sound can’t tell whether you were asleep.")
                    }
                    else -> {
                        Txt("Your day, out loud.", T.Display.copy(lineBreak = LineBreak.Heading), P.primary, Modifier.semantics { heading() })
                        Txt("Connect your calendar and email so NOCTIS can tell you what’s first and send a quick note when you ask.", T.Body, P.secondary)
                        AccountCard(ui, m, Toolkit.Calendar, "What’s first in the morning, and plans added by voice.", Glyphs.Calendar)
                        AccountCard(ui, m, Toolkit.Gmail, "Short notes to people you choose, read back before sending.", Glyphs.Mail)
                    }
                }
            }
        }
        Column(Modifier.fillMaxWidth().background(P.page).padding(horizontal = Margin, vertical = 12.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when (step) {
                0 -> if (ui.linked) PillButton("Continue", { go(1) }) else PillButton("Do this later", { go(1) }, kind = Kind.Quiet)
                1 -> PillButton("Continue", { saveName(); go(2) })
                2 -> PillButton("Continue", { if (ui.linked) go(3) else finish() })
                else -> { PillButton("Finish", ::finish); PillButton("Skip for now", ::finish, kind = Kind.Quiet) }
            }
        }
    }
}
