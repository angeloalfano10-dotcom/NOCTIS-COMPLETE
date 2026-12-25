package tech.offhours.noctis.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp

/** Who receives what, kept in one place so every screen says the same thing. Anything that names another company is here. */
object Disclosure {
    const val ASSISTANT_SERVICE = "xiaozhi.me"
    const val GOOGLE_SERVICE = "Google, through NOCTIS’s own online service"
    const val TURN_OFF_MESSAGE = "NOCTIS’s service deletes your name, what you told it, the people you added and your Google connection. This phone is unlinked, and you’ll need a new code to link it again. If NOCTIS can’t be reached, it keeps them until you contact us."
}

class PrivacyLine(val glyph: ImageVector, val title: String, val detail: String)

/** The privacy notice in four parts, written once so the agreement sheet, the profile and the NOCTIS tab say the same thing as
 *  docs/PRIVACY_POLICY.md and the Data safety form in Google Play. Change the notice and this together. */
enum class PrivacyPart(val title: String) {
    Shared("What is shared"), Receivers("Who receives it"), Kept("How long it’s kept"), Choices("Your choices");

    val lines: List<PrivacyLine> get() = when (this) {
        Shared -> listOf(
            PrivacyLine(Glyphs.Person, "About you", "What NOCTIS should call you, how it speaks, and anything you tell it about yourself."),
            PrivacyLine(Glyphs.Mail, "Your account", "Your name and email address, if you signed in. Nothing if you use the app without an account."),
            PrivacyLine(Glyphs.People, "People", "Names and email addresses of the people NOCTIS may write to for you."),
            PrivacyLine(Glyphs.Calendar, "Calendar and email", "Only if you connect them. From Google Calendar, NOCTIS gets event titles and times. With Gmail it sends notes you have approved; it doesn’t read your inbox."),
            PrivacyLine(Glyphs.Moon, "Alarms and room sound levels", "No wake word: NOCTIS only listens while you hold or double-tap its face. Alarms sync both ways. During a tracked night it sends room sound levels and burst counts, never audio."))
        Receivers -> listOf(
            PrivacyLine(Glyphs.Device, "NOCTIS’s own online service", "Run by offhours on Cloudflare. Messages are sealed on this phone and opened only by the service, to sync with your NOCTIS."),
            PrivacyLine(Glyphs.Voice, Disclosure.ASSISTANT_SERVICE, "NOCTIS talks through an online voice and chat service run by another company. Parts of what you share are passed to it so NOCTIS can answer as you asked. Its answers are written by an AI service."),
            PrivacyLine(Glyphs.Link, Disclosure.GOOGLE_SERVICE, "If you connect Calendar or Gmail, Google asks you first. The connection is held by NOCTIS’s own service, never by another company, and you can disconnect any time."))
        Kept -> listOf(
            PrivacyLine(Glyphs.Lock, "On this phone", "Until you delete your account, clear the data or uninstall the app. Up to 90 nights of room sound levels and burst counts."),
            PrivacyLine(Glyphs.Device, "At NOCTIS’s service", "Your settings, people and Google connection, until you turn off sharing or delete your account. Then they are deleted."),
            PrivacyLine(Glyphs.Moon, "On NOCTIS", "The latest night’s readings, until the next night starts or NOCTIS restarts."))
        Choices -> listOf(
            PrivacyLine(Glyphs.Shield, "Turn off sharing", "NOCTIS’s service deletes what you told it and your Google connection, and this phone is unlinked."),
            PrivacyLine(Glyphs.Calendar, "Disconnect a calendar", "In Calendar, email and weather. Google access is removed at Google too."),
            PrivacyLine(Glyphs.Trash, "Delete everything", "Profile > Delete account and data. Your account, this phone’s copy and the service’s copy are deleted."),
            PrivacyLine(Glyphs.Mail, "Ask us", "To see, correct, move or delete what we hold: hello@offhours.tech. We answer within one month."))
    }
}

/** One part, every line showing: used where the owner is asked to agree, so nothing that matters is behind a tap. */
@Composable
fun PrivacyPartList(part: PrivacyPart) = Tile(padding = 0.dp) {
    part.lines.forEachIndexed { i, line ->
        if (i > 0) Hairline(RowInset)
        RowItem(line.glyph, line.title, line.detail)
    }
}

/** A row that opens and closes in place. TalkBack reads it as a button and says whether it is expanded. */
@Composable
fun DropdownRow(title: String, glyph: ImageVector? = null, open: Boolean, onToggle: () -> Unit, content: @Composable () -> Unit) {
    Column {
        RowItem(glyph, title, onClick = onToggle, trailing = {
            Glyph(if (open) Glyphs.ChevronDown else Glyphs.Chevron, tint = P.tertiary, size = 18.dp)
        })
        Box(Modifier.semantics { stateDescription = if (open) "Expanded" else "Collapsed" })
        AnimatedVisibility(open) { Box(Modifier.padding(bottom = 8.dp)) { content() } }
    }
}

/** The four parts as dropdowns in one card. */
@Composable
fun PrivacyDropdowns() {
    var open by remember { mutableStateOf(setOf<PrivacyPart>()) }
    Tile(padding = 0.dp) {
        PrivacyPart.entries.forEachIndexed { i, part ->
            if (i > 0) Hairline()
            DropdownRow(part.title, open = part in open, onToggle = { open = if (part in open) open - part else open + part }) {
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    part.lines.forEach { line ->
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) { Txt(line.title, T.Label); Txt(line.detail, T.Small, P.secondary) }
                    }
                }
            }
        }
    }
}

/** The full notice: always on screen wherever privacy is, never inside a dropdown. */
@Composable
fun PrivacyNoticeRow() {
    val ctx = LocalContext.current
    RowItem(Glyphs.Shield, "Privacy notice", "offhours.tech/privacy", onClick = { openUrl(ctx, Legal.PRIVACY) }, trailing = { Chevron() })
}
