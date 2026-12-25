package tech.offhours.noctis.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Reach
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.BridgeError
import tech.offhours.noctis.data.CalendarEvent
import tech.offhours.noctis.data.Note
import tech.offhours.noctis.data.Toolkit

/** One Google account NOCTIS uses (Calendar or Gmail): what it is for, whether it is connected, and the button. */
@Composable
fun AccountCard(ui: Ui, m: AppModel, toolkit: Toolkit, why: String, glyph: ImageVector, extra: (@Composable () -> Unit)? = null) {
    val actions = LocalActions.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val conn = ui.remote?.conn(toolkit)
    val linked = conn?.linked == true
    // Beside a large-text name the button left no room, and addresses broke mid-word.
    val stacked = LocalDensity.current.fontScale > 1.15f || LocalConfiguration.current.screenWidthDp < 380

    val disconnect = {
        busy = true; error = null
        scope.launch {
            try { m.disconnect(toolkit) } catch (e: CancellationException) { throw e }
            catch (e: BridgeError) { error = e.text } finally { busy = false }
        }
        Unit
    }
    Tile(padding = 0.dp) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(P.accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
                    Glyph(glyph, tint = P.accent, size = 22.dp)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Txt(toolkit.title, T.Label)
                    Txt(when {
                        !ui.linked -> "Not linked yet"
                        linked -> conn?.account?.ifEmpty { null } ?: "Connected"
                        conn?.available == false && ui.remote != null -> "Not available right now"
                        else -> "Not connected"
                    }, T.Small, P.secondary)
                }
                if (linked && !stacked) SmallPill("Disconnect", disconnect, busy = busy)
            }
            if (linked && stacked) SmallPill("Disconnect", disconnect, busy = busy)
            Txt(when {
                !ui.linked -> "Link NOCTIS first. The connection lives with NOCTIS, not on this phone."
                conn?.available == false && ui.remote != null && !linked -> "Not available from NOCTIS’s service right now."
                else -> why
            }, T.Small, P.secondary)
            error?.let { Notice(it, NoticeKind.Error) }
            when {
                !ui.linked -> SmallPill("Link NOCTIS", { actions.tab(MainTab.Device) })
                linked -> {}
                else -> PillButton("Connect ${toolkit.title}", {
                    busy = true; error = null
                    scope.launch {
                        try {
                            val url = m.connectionLink(toolkit)
                            if (url != null) actions.openUrl(url) else m.say("${toolkit.title} is connected")
                        } catch (e: CancellationException) { throw e }
                        catch (e: BridgeError) { error = e.text } finally { busy = false }
                    }
                }, busy = busy, icon = Glyphs.Link)
            }
            extra?.invoke()
        }
    }
}

@Composable
fun UpcomingTile(ui: Ui, m: AppModel) {
    if (ui.remote?.calendar?.linked != true) return
    Tile {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Txt("Coming up", T.Label, modifier = Modifier.semantics { heading() })
            EventList(ui, m)
        }
    }
}

@Composable
private fun EventList(ui: Ui, m: AppModel) {
    val events = ui.events
    when {
        events != null && events.isEmpty() -> Txt("Nothing in the next week.", T.Small, P.secondary)
        events != null -> {
            val order = LinkedHashMap<String, MutableList<CalendarEvent>>()
            events.take(6).forEach { order.getOrPut(it.date) { mutableListOf() }.add(it) }
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                order.forEach { (day, list) ->
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Txt(Words.dayLabel(day, m.clockNow()), T.Small, P.accent)
                        list.forEach { e ->
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Txt(e.time, T.Small, P.secondary, Modifier.widthIn(min = 62.dp))
                                Txt(e.title, T.Label, modifier = Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }
        ui.reach == Reach.Offline -> Txt("Can’t reach NOCTIS right now.", T.Small, P.secondary)
        else -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            EyesLoader(); Txt("Looking at your calendar", T.Small, P.secondary)
        }
    }
}

/** Calendar, email, the people NOCTIS may write to, and the weather place. */
@Composable
fun ConnectionsPage(ui: Ui, m: AppModel, onBack: () -> Unit) {
    val actions = LocalActions.current
    SubPage("Connections", onBack, "My NOCTIS", banner = if (ui.preview) ({ PreviewNote(LocalActions.current.leavePreview) }) else null) {
        Txt("Say “move my dentist to Friday” or “tell Maya I’m late”. NOCTIS uses these to do it. Disconnect any time.", T.Body, P.secondary)
        if (ui.linked) {
            if (ui.reach == Reach.Offline) Notice("${ui.reachNote ?: "NOCTIS isn’t answering right now."} Connecting waits until it’s back.")
            LabeledSection("Calendar") {
                AccountCard(ui, m, Toolkit.Calendar, "NOCTIS tells you what’s first in the morning, and adds or moves plans when you ask. It reads titles and times.", Glyphs.Calendar)
                UpcomingTile(ui, m)
            }
            LabeledSection("Email") {
                AccountCard(ui, m, Toolkit.Gmail, "So NOCTIS can send a short note for you, only to the people below. It reads each note back and asks before it sends. It doesn’t read your inbox.", Glyphs.Mail) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        PeopleRow(ui)
                        val notes = ui.remote?.notes.orEmpty()
                        if (notes.isNotEmpty() && ui.remote?.gmail?.linked == true) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Txt("Recent notes", T.Small, P.secondary)
                                notes.take(5).forEach { NoteRow(it) }
                            }
                        }
                    }
                }
            }
        } else {
            Tile {
                Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Glyph(Glyphs.Link, tint = P.accent, size = 24.dp)
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Txt("Link your NOCTIS first", T.Headline)
                            Txt("Google Calendar and Gmail connect to NOCTIS, not to this phone.", T.Small, P.secondary)
                        }
                    }
                    PillButton("Link NOCTIS", { actions.tab(MainTab.Device) }, kind = Kind.Secondary)
                }
            }
        }
        LabeledSection("Weather") {
            Tile(padding = 0.dp, onClick = actions.place) {
                RowItem(Glyphs.Sun, ui.local.place?.name ?: "Choose a place",
                    ui.local.place?.detail?.ifEmpty { null } ?: "For tomorrow’s forecast in this app", trailing = { Chevron() })
            }
            Footnote("Forecasts come from Open-Meteo. Only the place’s coordinates are sent. NOCTIS finds its own weather.")
        }
    }
}

@Composable
private fun PeopleRow(ui: Ui) {
    val sheet = LocalSheets.current
    val names = ui.local.contacts.map { it.name }
    val line = when (names.size) {
        0 -> "Nobody yet. Add the people you message most."
        in 1..3 -> names.joinToString(", ")
        else -> names.take(2).joinToString(", ") + " and ${names.size - 2} more"
    } + if (ui.local.contactsPending && names.isNotEmpty()) ". Waiting to reach NOCTIS." else ""
    Column {
        Hairline(0.dp)
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).pressable({ sheet(Sheet.People) }, scale = 1f, dim = 0.55f).padding(top = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Glyph(Glyphs.People, tint = P.accent, size = 23.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Txt("People NOCTIS can email", T.Label)
                Txt(line, T.Small, P.secondary)
            }
            Chevron()
        }
    }
}

@Composable
private fun NoteRow(note: Note) {
    // With large text the time goes underneath, so the subject keeps the full width.
    if (LocalDensity.current.fontScale > 1.15f) Column {
        Txt("To ${note.to}: ${note.subject}", T.Small)
        Txt(note.at, T.Small, P.secondary)
    } else Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Txt("To ${note.to}: ${note.subject}", T.Small, modifier = Modifier.weight(1f))
        Txt(note.at, T.Small, P.secondary)
    }
}
