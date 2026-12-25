package tech.offhours.noctis.ui

import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.AppViewModel
import tech.offhours.noctis.BuildConfig
import tech.offhours.noctis.DeleteOutcome
import tech.offhours.noctis.Say
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.Account
import tech.offhours.noctis.data.Contact
import tech.offhours.noctis.data.Place
import tech.offhours.noctis.data.WireBudget
import java.time.Instant

/** The sheet that is open, if any. */
@Composable
fun Sheets(s: Sheet, ui: Ui, m: AppModel, vm: AppViewModel, close: () -> Unit, open: (Sheet) -> Unit) {
    when (s) {
        Sheet.Profile -> ProfileSheet(ui, m, close, open)
        Sheet.Place -> PlaceSheet(ui, m, close)
        Sheet.People -> PeopleSheet(ui, m, close)
        Sheet.Sharing -> ConsentSheet(ui, m, ask = false, then = {}, close = close)
        is Sheet.Consent -> ConsentSheet(ui, m, ask = true, then = s.then, close = close)
        is Sheet.Alarm -> AlarmSheet(m, ui, s.alarm, close)
        Sheet.Licences -> LicencesSheet(close)
    }
}

// ---------------------------------------------------------------- sharing

/** What is shared, with whom, and how to stop it. Asked the first time the owner links NOCTIS, and read again from the profile. */
@Composable
fun ConsentSheet(ui: Ui, m: AppModel, ask: Boolean, then: () -> Unit, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var confirmOff by remember { mutableStateOf(false) }
    val allowed = ui.sharingAllowed
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val detail = when {
        ask -> "Nothing is sent to NOCTIS until you agree. This is what goes where."
        !allowed -> "Sharing is off. This phone sends NOCTIS nothing."
        ui.local.sharingAllowedAt != null -> {
            val d = Instant.ofEpochMilli(ui.local.sharingAllowedAt!!).atZone(m.clockNow().zone)
            "You agreed on ${d.dayOfMonth} ${d.month.getDisplayName(java.time.format.TextStyle.SHORT, locale)} ${d.year}. This is what goes where."
        }
        else -> "This is what goes where."
    }
    SheetPage(if (ask) "Before you link" else "Sharing", close, detail,
        bar = {
            if (ask) {
                // Two plain buttons of the same size: nothing is ticked for the owner, and saying no is as easy as yes.
                PillButton("Agree and continue", { m.allowSharing(); close(); then() })
                PillButton("Not now", close, kind = Kind.Secondary)
            } else if (allowed) {
                PillButton("Turn off sharing", { confirmOff = true }, kind = Kind.Destructive, busy = ui.unlinking)
            }
        }) {
        // At the moment of agreeing every part is open and readable without a tap.
        Column(verticalArrangement = Arrangement.spacedBy(26.dp)) {
            PrivacyPart.entries.forEach { part -> LabeledSection(part.title) { PrivacyPartList(part) } }
            Tile(padding = 0.dp) { PrivacyNoticeRow() }
        }
    }
    if (confirmOff) TurnOffDialog({ confirmOff = false }) { scope.launch { m.withdrawSharing(); close() } }
}

@Composable
fun TurnOffDialog(onCancel: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(onDismissRequest = onCancel, containerColor = P.card,
        title = { Txt("Turn off sharing?", T.Headline) }, text = { Txt(Disclosure.TURN_OFF_MESSAGE, T.Body, P.secondary) },
        confirmButton = { TextButton({ onCancel(); onConfirm() }) { Txt("Turn off and unlink", T.Button, P.error) } },
        dismissButton = { TextButton(onCancel) { Txt("Cancel", T.Button, P.secondary) } })
}

// ---------------------------------------------------------------- the profile

@Composable
fun ProfileSheet(ui: Ui, m: AppModel, close: () -> Unit, open: (Sheet) -> Unit) {
    val actions = LocalActions.current
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val person = ui.person
    var confirmSignOut by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var confirmErase by remember { mutableStateOf(false) }
    var confirmOff by remember { mutableStateOf(false) }
    var sendingLink by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { m.reloadPerson() }

    val title = when {
        ui.preview -> "Preview"
        person == null -> "Without an account"
        else -> person.name.ifEmpty { person.email }
    }
    val subtitle = when {
        ui.preview -> "Sample data. Nothing here is sent or saved."
        person == null -> "Your settings stay on this phone and your NOCTIS."
        else -> {
            val how = if (person.google) "Google" else "Email"
            if (person.email.isEmpty() || person.name.isEmpty()) how else "${person.email} · $how"
        }
    }
    val sharingLine = when {
        !ui.sharingAllowed -> "Off. Nothing is sent to NOCTIS."
        ui.linked -> "On. Settings and people go to NOCTIS’s services."
        else -> "You agreed. Nothing is sent until you link NOCTIS."
    }

    SheetPage("Profile", close) {
        Tile {
            Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                val letter = (person?.let { it.name.ifEmpty { it.email } } ?: "").trim().firstOrNull()?.uppercase() ?: ""
                Box(Modifier.size(64.dp).clip(CircleShape).background(P.fill), contentAlignment = Alignment.Center) {
                    if (letter.isEmpty()) Glyph(Glyphs.Person, tint = P.secondary, size = 30.dp) else Txt(letter, T.Title)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Txt(title, T.Headline)
                    Txt(subtitle, T.Small, P.secondary)
                }
            }
        }

        LabeledSection("Account") {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(padding = 0.dp) {
                    when {
                        ui.preview -> TapRow(Glyphs.SignOut, "Leave preview", "Back to the app. Nothing from the preview is kept.") { close(); actions.leavePreview() }
                        person != null -> {
                            if (!person.google && !person.verified) {
                                RowItem(Glyphs.Mail, "Confirm your email", "We’ll send a link to ${person.email}.", trailing = {
                                    SmallPill("Send link", {
                                        if (!sendingLink) {
                                            sendingLink = true; error = null
                                            scope.launch {
                                                try { m.account.sendVerification(); m.say("Link sent to ${person.email}") }
                                                catch (e: kotlinx.coroutines.CancellationException) { throw e }
                                                catch (e: Exception) { error = Account.explain(e) }
                                                finally { sendingLink = false }
                                            }
                                        }
                                    }, busy = sendingLink)
                                })
                                Hairline(RowInset)
                            }
                            TapRow(Glyphs.SignOut, "Sign out") { confirmSignOut = true }
                            Hairline(RowInset)
                            TapRow(Glyphs.Trash, "Delete account and data", "Removes your account and everything here, and asks NOCTIS to forget you.",
                                danger = true, busy = ui.deleting) { confirmDelete = true }
                        }
                        else -> {
                            TapRow(Glyphs.Person, "Sign in", "With Google or email. Optional.") { close(); scope.launch { m.signOut() } }
                            Hairline(RowInset)
                            TapRow(Glyphs.Trash, "Clear data on this phone", "Removes everything here, and asks NOCTIS to forget you.",
                                danger = true, busy = ui.deleting) { confirmDelete = true }
                        }
                    }
                }
                error?.let { Notice(it, NoticeKind.Error) }
            }
        }

        LabeledSection("Privacy") {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(padding = 0.dp) {
                    PrivacyNoticeRow()
                    Hairline(RowInset)
                    TapRow(Glyphs.Lock, "Sharing with NOCTIS", sharingLine, chevron = true) { open(Sheet.Sharing) }
                }
                PrivacyDropdowns()
                Tile(padding = 0.dp) {
                    RowItem(Glyphs.Eye, "The microphone",
                        "Your phone never listens. During a tracked night NOCTIS sends room sound levels, never audio. Voice conversations are separate.")
                    if (ui.nights.isNotEmpty() && !ui.preview) {
                        Hairline(RowInset)
                        TapRow(Glyphs.Trash, "Erase sleep history", "${ui.nights.size} on this phone", danger = true) { confirmErase = true }
                    }
                }
                if (ui.sharingAllowed) PillButton("Turn off sharing", { confirmOff = true }, kind = Kind.Destructive, busy = ui.unlinking)
            }
        }

        LabeledSection("About") {
            Tile(padding = 0.dp) {
                RowItem(Glyphs.Moon, "NOCTIS by offhours", "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
                Hairline(RowInset)
                TapRow(Glyphs.Link, "offhours.tech", chevron = true) { actions.openUrl(Legal.SITE) }
                Hairline(RowInset)
                TapRow(Glyphs.Mail, "Contact us", "hello@offhours.tech", chevron = true) { actions.openUrl(Legal.CONTACT) }
                Hairline(RowInset)
                TapRow(Glyphs.Info, "Licences", "The fonts, and the software NOCTIS is built on", chevron = true) { open(Sheet.Licences) }
            }
        }

        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Txt("NOCTIS is not a medical device. The report shows room activity, not sleep stages.", T.Footnote, P.secondary, align = androidx.compose.ui.text.style.TextAlign.Center)
            Txt("© 2026 offhours. Own your off hours.", T.Footnote, P.secondary, align = androidx.compose.ui.text.style.TextAlign.Center)
        }
    }

    if (confirmSignOut) AlertDialog(onDismissRequest = { confirmSignOut = false }, containerColor = P.card,
        title = { Txt("Sign out?", T.Headline) }, text = { Txt("NOCTIS stays linked and keeps your settings.", T.Body, P.secondary) },
        confirmButton = { TextButton({ confirmSignOut = false; close(); scope.launch { m.signOut() } }) { Txt("Sign out", T.Button, P.error) } },
        dismissButton = { TextButton({ confirmSignOut = false }) { Txt("Cancel", T.Button, P.secondary) } })

    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, containerColor = P.card,
        title = { Txt(if (person == null) "Clear this phone?" else "Delete your account?", T.Headline) },
        text = {
            Txt(if (person == null) "This removes everything the app keeps on this phone, your tracked nights too, asks NOCTIS to forget what you told it, and unlinks it. It can’t be undone."
                else "This deletes your offhours account and everything the app keeps on this phone, your tracked nights too, asks NOCTIS to forget what you told it, and unlinks it. It can’t be undone.",
                T.Body, P.secondary)
        },
        confirmButton = {
            TextButton({
                confirmDelete = false; error = null
                scope.launch {
                    when (val r = m.deleteEverything()) {
                        DeleteOutcome.Done -> { m.eraseNights(); close() }     // the app goes back to its start by itself
                        is DeleteOutcome.Failed -> error = r.text.ifEmpty { null }
                    }
                }
            }) { Txt(if (person == null) "Clear this phone" else "Delete account and data", T.Button, P.error) }
        },
        dismissButton = { TextButton({ confirmDelete = false }) { Txt("Cancel", T.Button, P.secondary) } })

    if (confirmErase) AlertDialog(onDismissRequest = { confirmErase = false }, containerColor = P.card,
        title = { Txt("Erase your sleep history?", T.Headline) },
        text = { Txt("Every tracked night is removed from this phone. NOCTIS holds the latest readings until another night starts or it restarts.", T.Body, P.secondary) },
        confirmButton = { TextButton({ confirmErase = false; m.eraseNights(); m.say("Sleep history erased") }) { Txt("Erase ${if (ui.nights.size == 1) "1 night" else "${ui.nights.size} nights"}", T.Button, P.error) } },
        dismissButton = { TextButton({ confirmErase = false }) { Txt("Cancel", T.Button, P.secondary) } })

    if (confirmOff) TurnOffDialog({ confirmOff = false }) { scope.launch { m.withdrawSharing() } }
}

@Composable
private fun TapRow(glyph: androidx.compose.ui.graphics.vector.ImageVector, title: String, detail: String? = null, danger: Boolean = false,
                   chevron: Boolean = false, busy: Boolean = false, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(enabled = !busy, role = androidx.compose.ui.semantics.Role.Button, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Box(Modifier.width(30.dp), contentAlignment = Alignment.Center) { Glyph(glyph, tint = if (danger) P.error else P.accent, size = 23.dp) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Txt(title, T.Label, if (danger) P.error else P.primary)
                if (detail != null) Txt(detail, T.Small, P.secondary)
            }
        }
        if (busy) Box(Modifier.padding(end = 16.dp)) { EyesLoader(width = 34.dp, color = P.error) }
        else if (chevron) Box(Modifier.padding(end = 16.dp)) { Chevron() }
    }
}

// ---------------------------------------------------------------- the weather's place

@Composable
fun PlaceSheet(ui: Ui, m: AppModel, close: () -> Unit) {
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Place>>(emptyList()) }
    var phase by remember { mutableStateOf(0) }            // 0 idle, 1 searching, 2 found, 3 failed
    var attempt by remember { mutableStateOf(0) }
    val q = query.trim()

    LaunchedEffect(q, attempt) {
        if (q.length < 2) { results = emptyList(); phase = 0; return@LaunchedEffect }
        phase = 1
        delay(350)                                          // wait for the typing to pause
        try {
            results = m.searchPlaces(q)
            phase = 2
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            results = emptyList(); phase = 3
        }
    }

    SheetPage("Weather", close, "Search for the town or city you wake up in. This sets the forecast in this app.") {
        ui.local.place?.let { p ->
            Row(Modifier.clip(PillShape).background(P.fill).heightIn(min = 36.dp).padding(horizontal = 14.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Glyph(Glyphs.Pin, tint = P.accent, size = 17.dp)
                Txt("Now: ${p.name}", T.Label)
            }
        }
        NoctisField("Place", query, { query = it }, prompt = "Search for a town or city", caps = KeyboardCapitalization.Words,
            ime = androidx.compose.ui.text.input.ImeAction.Search, onDone = { attempt++ })
        when (phase) {
            0 -> Txt("Type at least two letters, then tap the place.", T.Small, P.secondary)
            1 -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                EyesLoader(width = 40.dp, color = P.secondary); Txt("Searching", T.Small, P.secondary)
            }
            3 -> Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Notice("The search didn’t work. Check this phone is online, then try again.", NoticeKind.Error)
                SmallPill("Try again", { attempt++ })
            }
            else -> if (results.isEmpty()) Txt("No places match “$q”. Try the nearest city, or check the spelling.", T.Small, P.secondary)
            else Tile(padding = 0.dp) {
                results.forEachIndexed { i, place ->
                    if (i > 0) Hairline(RowInset)
                    RowItem(Glyphs.Pin, place.name, place.detail.ifEmpty { null }, onClick = { m.setPlace(place); close() },
                        trailing = { if (place == ui.local.place) Glyph(Glyphs.Check, tint = P.accent, size = 20.dp) })
                }
            }
        }
    }
}

// ---------------------------------------------------------------- people

/** The people NOCTIS may write to. Add and remove here, then save the list once. */
@Composable
fun PeopleSheet(ui: Ui, m: AppModel, close: () -> Unit) {
    var list by remember { mutableStateOf(ui.local.contacts) }
    var name by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmDiscard by remember { mutableStateOf(false) }
    val changed = list != ui.local.contacts
    val hasEntry = name.isNotBlank() && email.isNotBlank()
    val full = list.size >= Contact.LIMIT
    val fits = m.fits(list)
    val unsaved = changed || hasEntry

    fun add(): Boolean {
        val n = name.trim().take(Contact.NAME_LIMIT)
        val e = email.trim()
        error = when {
            full -> "Up to ${Contact.LIMIT} people."
            n.isEmpty() -> "Add a name, the way you’d say it to NOCTIS."
            !Contact.isValidEmail(e) -> "That email doesn’t look complete."
            list.any { it.name.lowercase() == n.lowercase() } -> "There’s already someone called $n."
            else -> null
        }
        if (error != null) return false
        list = list + Contact(n, e)
        name = ""; email = ""
        return true
    }

    fun save() {
        if (hasEntry && !add()) return
        if (m.saveContacts(list)) close()
    }

    SheetPage("People", { if (unsaved) confirmDiscard = true else close() },
        "Say “tell Maya I’m running late” and NOCTIS writes a short note from your Gmail. It only writes to people here, reads the note back and waits for your yes.",
        bar = { PillButton("Save", ::save, enabled = (changed || hasEntry) && fits) },
        canDismiss = { !unsaved }) {
        LabeledSection("People", trailing = if (list.isEmpty()) null else "${list.size} of ${Contact.LIMIT}") {
            if (list.isEmpty()) Tile {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Txt("Nobody yet", T.Headline)
                    Txt("Add the people you message most. NOCTIS won’t write to anyone else.", T.Small, P.secondary)
                }
            } else Tile(padding = 0.dp) {
                list.forEachIndexed { i, c ->
                    if (i > 0) Hairline(70.dp)
                    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(start = 18.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Box(Modifier.size(38.dp).clip(CircleShape).background(P.fill), contentAlignment = Alignment.Center) {
                            Txt(c.name.trim().firstOrNull()?.uppercase() ?: "", T.Headline)
                        }
                        Column(Modifier.weight(1f)) {
                            Txt(c.name, T.Label)
                            Txt(c.email, T.Small, P.secondary, maxLines = 2)
                        }
                        IconTap(Glyphs.Trash, "Remove ${c.name}", { list = list.filter { it != c } }, tint = P.secondary)
                    }
                }
            }
        }
        LabeledSection("Add someone") {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                NoctisField("Name", name, { name = it.take(Contact.NAME_LIMIT); error = null }, prompt = "Maya", caps = KeyboardCapitalization.Words)
                NoctisField("Email", email, { email = it.take(Contact.EMAIL_LIMIT); error = null }, prompt = "maya@example.com",
                    keyboard = KeyboardType.Email, ime = androidx.compose.ui.text.input.ImeAction.Done, onDone = { add() })
                if (error != null) Notice(error!!, NoticeKind.Error) else if (full) Notice("Up to ${Contact.LIMIT} people.")
                PillButton("Add to the list", { add() }, kind = Kind.Secondary, icon = Glyphs.Plus, enabled = !full)
            }
        }
        if (!fits) Notice(WireBudget.TOO_MUCH, NoticeKind.Error)
    }
    if (confirmDiscard) AlertDialog(onDismissRequest = { confirmDiscard = false }, containerColor = P.card,
        title = { Txt("Discard your changes?", T.Headline) },
        confirmButton = { TextButton({ confirmDiscard = false; close() }) { Txt("Discard", T.Button, P.error) } },
        dismissButton = { TextButton({ confirmDiscard = false }) { Txt("Keep editing", T.Button, P.secondary) } })
}

// ---------------------------------------------------------------- licences

private class Piece(val name: String, val by: String, val licence: String)

private val Software = listOf(
    Piece("Jetpack Compose, AndroidX and Material 3", "Google", "Apache License 2.0"),
    Piece("Firebase Authentication", "Google", "Apache License 2.0"),
    Piece("Credential Manager and Google Identity", "Google", "Apache License 2.0"),
    Piece("OkHttp and Okio", "Square", "Apache License 2.0"),
    Piece("Kotlin and kotlinx.coroutines", "JetBrains", "Apache License 2.0"),
)

private fun asset(ctx: android.content.Context, name: String): String = try {
    reflow(ctx.assets.open("licences/$name").bufferedReader().use { it.readText() })
} catch (e: Exception) { "The licence text comes with the app’s source code." }

/** Paragraphs keep their breaks; the hard line breaks inside them go, so the text fills the width of the phone. */
private fun reflow(text: String) = text.replace("\r\n", "\n").split("\n\n")
    .map { it.split(Regex("\\s+")).filter { w -> w.isNotEmpty() }.joinToString(" ") }.filter { it.isNotEmpty() }.joinToString("\n\n")

@Composable
fun LicencesSheet(close: () -> Unit) {
    val ctx = LocalContext.current
    var open by remember { mutableStateOf(setOf<String>()) }
    @Composable
    fun card(id: String, title: String, detail: String, name: String) {
        val on = id in open
        Tile(padding = 0.dp) {
            DropdownRow(title, null, on, { open = if (on) open - id else open + id }) {
                Txt(remember(name) { asset(ctx, name) }, T.Footnote, P.secondary, Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
            }
        }
        Txt(detail, T.Footnote, P.secondary, Modifier.padding(horizontal = 4.dp))
    }
    SheetPage("Licences", close, "NOCTIS is built on open work. Thank you to the people who made it.") {
        LabeledSection("Typeface") { card("manrope", "Manrope", "For the offhours wordmark. The Manrope Project Authors. SIL Open Font License 1.1.", "OFL-Manrope.txt") }
        LabeledSection("Software") {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(padding = 0.dp) {
                    Software.forEachIndexed { i, p ->
                        if (i > 0) Hairline()
                        RowItem(null, p.name, "${p.by} · ${p.licence}")
                    }
                }
                card("apache", "Apache License 2.0", "The full text, for the software above.", "Apache-2.0.txt")
            }
        }
        LabeledSection("Weather") {
            Tile { Txt("Forecasts and place search: Open-Meteo.com, under the Creative Commons Attribution 4.0 licence. Place names come from GeoNames.", T.Small, P.secondary) }
        }
    }
}
