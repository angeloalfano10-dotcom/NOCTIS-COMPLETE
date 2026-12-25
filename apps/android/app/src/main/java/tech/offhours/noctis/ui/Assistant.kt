package tech.offhours.noctis.ui

import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.AiSettings
import tech.offhours.noctis.data.WireBudget

/** How NOCTIS talks: personality, voice, answer length, what it calls you, what it knows about you. */
@Composable
fun AssistantPage(ui: Ui, m: AppModel, onBack: () -> Unit) {
    val ai = ui.local.ai
    var nickname by rememberSaveable { mutableStateOf(ai.nickname) }
    var about by rememberSaveable { mutableStateOf(ai.about) }
    val trimmedNickname = nickname.trim()
    val trimmedAbout = about.trim()
    val candidate = ai.copy(about = trimmedAbout)
    val aboutChanged = trimmedAbout != ai.about
    val fits = m.fits(candidate)

    SubPage("How it talks", onBack, "My NOCTIS", banner = if (ui.preview) ({ PreviewNote(LocalActions.current.leavePreview) }) else null) {
        Txt(if (ui.linked) "Changes reach NOCTIS right away and start from your next conversation." else "Saved on this phone. They reach NOCTIS once it’s linked.", T.Body, P.secondary)
        if (ui.hasPendingChanges) Notice("Saved on this phone. It reaches NOCTIS when it’s back online.")

        LabeledSection("Personality") { PersonalityPicker(ai.personality, ui.name) { p -> m.saveAi(ai.copy(personality = p)) } }

        LabeledSection("Voice") {
            VoicePicker(ai.voice) { v -> m.saveAi(ai.copy(voice = v), confirm = (if (isFemale(v)) "Female" else "Male") + " voice. It starts next conversation") }
            if (ui.remote != null && !ui.remote.voiceConsole) Footnote("NOCTIS can’t switch voices at the moment, so it keeps its current one. Your choice is saved.")
        }

        LabeledSection("Answers") {
            val chosen = AiSettings.LENGTHS.indexOf(ai.length).coerceAtLeast(0)
            val pick = { i: Int -> m.saveAi(ai.copy(length = AiSettings.LENGTHS[i])); Unit }
            // Three across cuts the words off with large text, so there they become a list with a tick.
            if (LocalDensity.current.fontScale > 1.15f) Tile(padding = 0.dp) {
                AiSettings.LENGTHS.forEachIndexed { i, length ->
                    if (i > 0) Hairline()
                    Box(Modifier.semantics { selected = i == chosen }) {
                        RowItem(null, AiSettings.lengthTitle(length), onClick = { pick(i) },
                            trailing = { if (i == chosen) Glyph(Glyphs.Check, tint = P.accent, size = 20.dp) })
                    }
                }
            } else Segmented(AiSettings.LENGTHS.map { AiSettings.lengthTitle(it) }, chosen, pick, "Answer length")
            Footnote(when (ai.length) {
                "brief" -> "One sentence, unless you ask for more. Best at bedtime."
                "short" -> "Two or three sentences."
                else -> "Fuller answers when the question needs it."
            })
        }

        LabeledSection("What it calls you") {
            NoctisField("Name", nickname, { nickname = it.take(AiSettings.NICKNAME_LIMIT) }, prompt = "Your first name", caps = KeyboardCapitalization.Words,
                ime = ImeAction.Done, onDone = { if (trimmedNickname != ai.nickname) m.saveAi(ai.copy(nickname = trimmedNickname)) })
            if (trimmedNickname != ai.nickname) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                SmallPill("Save", { m.saveAi(ai.copy(nickname = trimmedNickname)) })
            }
        }

        LabeledSection("About you") {
            NoctisField("Things worth knowing", about, { about = it.take(AiSettings.ABOUT_LIMIT) }, singleLine = false, minLines = 4, ime = ImeAction.Default,
                prompt = "For example: I start work at 8 on weekdays. I’m vegetarian. My partner is Sam.",
                supporting = "${about.length} of ${AiSettings.ABOUT_LIMIT}")
            if (aboutChanged && !fits) Notice(WireBudget.TOO_MUCH, NoticeKind.Error)
            if (aboutChanged) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                SmallPill("Save", { if (m.saveAi(candidate)) about = trimmedAbout }, kind = Kind.Secondary)
            }
            Footnote("NOCTIS keeps this in mind when it helps, and never reads it out unprompted. It’s shared with NOCTIS’s assistant service to answer you.")
        }

        LabeledSection("Try saying") {
            Tile(padding = 0.dp) {
                TrySaying.all.forEachIndexed { i, phrase ->
                    if (i > 0) Hairline(52.dp)
                    Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 13.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Glyph(Glyphs.Quote, tint = P.accent, size = 18.dp, modifier = Modifier.padding(top = 3.dp))
                        Txt(phrase, T.Body, modifier = Modifier.weight(1f))
                    }
                }
            }
            Footnote("Hold NOCTIS’s face while you ask. It listens only while you hold it.")
        }
    }
}
