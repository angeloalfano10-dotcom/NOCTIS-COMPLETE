package tech.offhours.noctis.ui

import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Reach
import tech.offhours.noctis.Say
import tech.offhours.noctis.Ui
import tech.offhours.noctis.WeatherState
import tech.offhours.noctis.data.Conn
import tech.offhours.noctis.data.roomDuration
import java.time.ZonedDateTime

/** The pages that open inside the NOCTIS tab. */
enum class DevicePage { Talk, Connections }

private val Tabs = listOf(MainTab.Tonight, MainTab.Sleep, MainTab.Device)
private val TabMarks = listOf(TabMark("Tonight", Glyphs.MoonStars), TabMark("Sleep", Glyphs.Bed), TabMark("NOCTIS", Glyphs.DeviceSolid))

/** The three tabs: Tonight, Sleep, NOCTIS, under a tab bar that floats over the page. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun MainScreen(ui: Ui, m: AppModel, tab: MainTab, onTab: (MainTab) -> Unit, page: DevicePage?, onPage: (DevicePage?) -> Unit,
               onLeavePreview: () -> Unit) {
    val actions = LocalActions.current
    val name = ui.person?.let { it.name.ifEmpty { it.email } } ?: ""
    val avatar: @Composable () -> Unit = { Avatar(name, actions.openProfile) }
    BackHandler(tab == MainTab.Device && page != null) { onPage(null) }
    BackHandler(tab != MainTab.Tonight && page == null) { onTab(MainTab.Tonight) }

    Box(Modifier.fillMaxSize().background(P.page)) {
        AnimatedContent(targetState = tab, transitionSpec = {
            (fadeIn(tween(220, delayMillis = 60)) + scaleIn(tween(260, delayMillis = 60), initialScale = 0.985f)) togetherWith fadeOut(tween(120))
        }, label = "tab") { t ->
            when (t) {
                MainTab.Tonight -> TonightTab(ui, m, avatar, onLeavePreview)
                MainTab.Sleep -> SleepTab(ui, m, avatar, onLeavePreview)
                MainTab.Device -> AnimatedContent(targetState = page, transitionSpec = {
                    val forward = targetState != null
                    (slideInHorizontally(Pace.page()) { if (forward) it / 3 else -it / 3 } + fadeIn(tween(200))) togetherWith
                        (slideOutHorizontally(Pace.page()) { if (forward) -it / 4 else it / 3 } + fadeOut(tween(160)))
                }, label = "page") { p -> DeviceTab(ui, m, p, onPage, avatar, onLeavePreview) }
            }
        }
        // The page fades out under the bar, so words never collide with it.
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(110.dp).navigationBarsPadding()
            .background(Brush.verticalGradient(listOf(P.page.copy(alpha = 0f), P.page.copy(alpha = 0.82f)))))
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(P.page.copy(alpha = 0.82f)).navigationBarsPadding())
        // Out of the way while typing, so it never sits on the field.
        if (!WindowInsets.isImeVisible) FloatingTabBar(TabMarks, Tabs.indexOf(tab), { i ->
            val t = Tabs[i]
            if (t == tab && t == MainTab.Device) onPage(null) else onTab(t)
        }, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 10.dp))
    }
}

// ---------------------------------------------------------------- a ticking clock, and the status line

@Composable
fun rememberClock(m: AppModel): ZonedDateTime {
    val now by produceState(m.clockNow()) { while (true) { delay(20_000); value = m.clockNow() } }
    return now
}

@Composable
private fun StatusDot(color: Color, pulse: Boolean = false) {
    Box(Modifier.size(9.dp).clip(CircleShape).background(color))
}

/** How NOCTIS is right now, in a dot and a few words. "Checking" shows only once a check has taken a second. */
@Composable
fun StatusLine(ui: Ui, centered: Boolean = false, onNight: Boolean = false) {
    var shown by remember { mutableStateOf<Reach?>(null) }
    LaunchedEffect(ui.reach) {
        if (ui.reach != Reach.Checking) shown = ui.reach else { delay(1000); shown = Reach.Checking }
    }
    val reach = if (ui.reach == Reach.Checking) shown else ui.reach
    val resting = ui.remote?.assistant == false
    val silent = ui.clockSilent
    val text = if (silent) "NOCTIS isn’t answering" else when (reach ?: Reach.Checking) {
        Reach.Online -> if (resting) "Online, assistant resting" else "Online"
        Reach.Checking -> "Checking"
        Reach.Offline -> "Not reachable"
        Reach.Unlinked -> "Not linked"
    }
    val dot = if (silent) (if (onNight) Night.Muted else P.tertiary) else when (reach ?: Reach.Checking) {
        Reach.Online -> if (resting) (if (onNight) Night.Lamp else P.accent) else (if (onNight) Color(0xFF7DDC9A) else P.ok)
        Reach.Checking -> if (onNight) Night.Lamp else P.accent
        else -> if (onNight) Night.Muted else P.tertiary
    }
    val lit = reach == Reach.Online && !silent
    Row(Modifier.then(if (centered) Modifier.fillMaxWidth() else Modifier).semantics(mergeDescendants = true) { contentDescription = "NOCTIS: $text" },
        horizontalArrangement = if (centered) Arrangement.Center else Arrangement.Start, verticalAlignment = Alignment.CenterVertically) {
        StatusDot(dot)
        Spacer(Modifier.width(8.dp))
        Txt(text, T.Small, if (onNight) (if (lit) Night.Text else Night.Muted) else (if (lit) P.primary else P.secondary),
            Modifier.then(if (reach == null) Modifier.height(0.dp) else Modifier))
    }
}

@Composable
fun PendingNote() {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        StatusDot(P.accent)
        Txt("Saved on this phone. It reaches NOCTIS when it’s back online.", T.Small, P.secondary)
    }
}

// ---------------------------------------------------------------- Tonight

@Composable
fun TonightTab(ui: Ui, m: AppModel, avatar: @Composable () -> Unit, onLeavePreview: () -> Unit) {
    val actions = LocalActions.current
    val now = rememberClock(m)
    val is24 = android.text.format.DateFormat.is24HourFormat(LocalContext.current)
    TabPage("Tonight", avatar, banner = if (ui.preview) ({ PreviewNote(onLeavePreview) }) else null) {
        TonightHero(ui, now, is24)
        LabeledSection("Bedtime") { Bedtime(ui, m, now, is24) }
        ui.latestNight?.let { LastNight(it, now) }
        LabeledSection("Tomorrow morning") { MorningCard(ui, m, now, is24) }
        Checklist(ui)
        LabeledSection("Try saying") {
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TrySaying.all.take(5).forEach { QuoteCard(it) }
            }
        }
    }
}

@Composable
private fun TonightHero(ui: Ui, now: ZonedDateTime, is24: Boolean) {
    val hour = now.hour + now.minute / 60f
    val greeting = Words.greeting(now).let { if (ui.name.isEmpty()) "$it." else "$it, ${ui.name}." }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        NightWindow(hour = hour) {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    EyeDots(Color.White, 6.dp)
                    Txt(Words.clock(now.hour, now.minute, is24), T.Small, Night.Muted)
                }
                NoctisDevice(Modifier.width(176.dp).align(Alignment.CenterHorizontally).padding(vertical = 14.dp),
                    mood = if (ui.eyesAsleep) Mood.Sleep else Mood.Rest, bloom = 0.5f)
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Txt(greeting, T.Hero, Night.Text)
                    StatusLine(ui, onNight = true)
                }
            }
        }
        if (ui.hasPendingChanges) Box(Modifier.padding(horizontal = 4.dp)) { PendingNote() }
    }
}

private val BedtimeSteps = listOf(
    "Tap Start sleep, or swipe down on NOCTIS.",
    "Leave your phone outside the bedroom.",
    "Open the app in the morning to sync.",
)

@Composable
private fun Bedtime(ui: Ui, m: AppModel, now: ZonedDateTime, is24: Boolean) {
    val actions = LocalActions.current
    val scope = rememberCoroutineScope()
    val haptic = Haptic()
    val next = ui.nextAlarm(now)
    val title = when {
        next != null -> {
            val at = Words.clock(next.second.hour, next.second.minute, is24)
            if (next.first.window > 0) "NOCTIS wakes you by $at" else "NOCTIS rings at $at"
        }
        !ui.linked -> "Track the room tonight"
        ui.alarms == null && ui.clockSilent -> "NOCTIS isn’t answering"
        ui.alarms == null -> "Alarms haven’t synced"
        else -> "No alarm on NOCTIS"
    }
    val detail = when {
        ui.remote?.boardOffline == true -> Say.NO_ANSWER
        next != null -> if (next.first.window > 0) {
            val from = next.second.minusMinutes(next.first.window.toLong())
            "From ${Words.clock(from.hour, from.minute, is24)} if NOCTIS hears you stir during a tracked night."
        } else "Add a wake window to the alarm and NOCTIS can wake you when you stir."
        !ui.linked -> "NOCTIS tracks room sound. This phone shows your nights."
        ui.alarms == null -> "Swipe up on its face, or say “wake me at 6:30”."
        else -> "Set one in the NOCTIS tab, or say “wake me at 6:30”."
    }
    Tile {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Glyph(Glyphs.Moon, tint = P.accent, size = 28.dp, modifier = Modifier.padding(top = 2.dp))
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Txt(title, T.Headline)
                    Txt(detail, T.Small, P.secondary)
                }
            }
            if (next != null) WakeWindow(next.second, next.first.window, is24)
            val confirmed = ui.alarmsConfirmedAt
            if (confirmed != null && ui.remote?.bedside == true) {
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(onClickLabel = "Check the alarms on NOCTIS again") { m.refresh(force = true) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Glyph(if (ui.reach == Reach.Offline || ui.clockSilent) Glyphs.Wifi else Glyphs.Check, tint = P.secondary, size = 18.dp)
                    Txt("Last confirmed " + Words.ago(confirmed, m.clockNow().toInstant().toEpochMilli(), is24, now.zone), T.Small, P.secondary, Modifier.weight(1f))
                    Glyph(Glyphs.Refresh, tint = P.secondary, size = 18.dp)
                }
            }
            ui.sleep.syncError?.let { Notice(it, NoticeKind.Error) }
            when {
                ui.linked && ui.canStartSleep -> {
                    PillButton("Start sleep on NOCTIS", { scope.launch { m.startSleep(); haptic(HapticFeedbackType.Confirm) } },
                        icon = Glyphs.Moon, busy = ui.sleep.syncing)
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.semantics(mergeDescendants = true) {}) {
                        BedtimeSteps.forEachIndexed { i, s -> Txt("${i + 1}. $s", T.Footnote, P.secondary) }
                    }
                }
                ui.linked -> {
                    SmallPill("Refresh NOCTIS", { m.refresh(force = true) })
                    Footnote("Swipe down on NOCTIS to start sleep offline. Come back here to sync the report.")
                }
                else -> SmallPill("Link NOCTIS", { actions.tab(MainTab.Device) })
            }
        }
    }
}

/** The earliest and the latest moment NOCTIS may wake you, as one interval. */
@Composable
private fun WakeWindow(at: ZonedDateTime, minutes: Int, is24: Boolean) {
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val day = at.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, locale)
    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Txt("$day ${at.dayOfMonth} ${at.month.getDisplayName(java.time.format.TextStyle.SHORT, locale)}", T.Small, P.secondary, Modifier.weight(1f))
            Txt(if (minutes == 0) "Exact" else "$minutes min window", T.Small, P.secondary)
        }
        Box(Modifier.fillMaxWidth().height(14.dp)) {
            Box(Modifier.align(Alignment.Center).fillMaxWidth().height(5.dp).clip(PillShape)
                .background(Brush.horizontalGradient(listOf(Color(0xFF6F8CFF), Color(0xFF9FB1FF), Color(0xFFFFD2A2), Color(0xFFFF9D48)))))
            Box(Modifier.align(Alignment.CenterEnd).size(14.dp).clip(CircleShape).background(Night.Lamp))
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            if (minutes > 0) {
                val from = at.minusMinutes(minutes.toLong())
                Txt(Words.clock(from.hour, from.minute, is24), T.Headline, P.secondary)
            }
            Spacer(Modifier.weight(1f))
            Txt(Words.clock(at.hour, at.minute, is24), T.Title, P.primary)
        }
    }
}

@Composable
private fun LastNight(night: tech.offhours.noctis.data.SleepNight, now: ZonedDateTime) {
    val actions = LocalActions.current
    LabeledSection(night.title(now)) {
        Tile(onClick = { actions.tab(MainTab.Sleep) }) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(Modifier.weight(1f)) {
                    Txt(if (night.hasReadings) roomDuration(night.quietSeconds) + " quiet" else "Too few readings", T.Title)
                    Txt("Room sound · ${night.coveragePercent}% coverage", T.Small, P.secondary)
                }
                RoomStrip(night, Modifier.width(96.dp).height(34.dp))
                Chevron()
            }
        }
    }
}

@Composable
private fun MorningCard(ui: Ui, m: AppModel, now: ZonedDateTime, is24: Boolean) {
    val actions = LocalActions.current
    Tile {
        Column {
            val morning = ui.morning
            when {
                morning != null && ui.weather == WeatherState.Ready ->
                    MorningRow(Glyphs.Sun, "${morning.tempAt7}° at 7:00 · ${morning.words}", Words.weatherDetail(morning) + " · " + morning.place)
                ui.weather == WeatherState.NoPlace -> Box(Modifier.clickable(onClick = actions.place)) {
                    MorningRow(Glyphs.Sun, "Forecast", "Choose a place for the forecast.")
                }
                ui.weather == WeatherState.Unavailable -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.weight(1f)) { MorningRow(Glyphs.Sun, "Forecast", "Not available right now.") }
                    SmallPill("Try again", { m.refresh(force = true) })
                }
                else -> Row(Modifier.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    EyesLoader(width = 40.dp, color = P.secondary)
                    Txt("Checking the forecast", T.Label, P.secondary)
                }
            }
            Box(Modifier.padding(vertical = 14.dp)) { Hairline(36.dp) }
            val events = ui.events
            when {
                ui.remote?.calendar?.linked != true -> Box(Modifier.clickable { actions.device(DevicePage.Connections) }) {
                    MorningRow(Glyphs.Calendar, "Your first plan", "Connect Google Calendar and NOCTIS tells you what’s first.")
                }
                events != null -> {
                    val first = Words.firstEvent(Words.tomorrowKey(now), events)
                    if (first != null) MorningRow(Glyphs.Calendar, "${first.time} · ${first.title}", "First on your calendar")
                    else MorningRow(Glyphs.Calendar, "A free morning", "Nothing on your calendar tomorrow.")
                }
                ui.reach == Reach.Offline -> MorningRow(Glyphs.Calendar, "Your first plan", "NOCTIS can’t be reached right now.")
                else -> Row(Modifier.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    EyesLoader(width = 40.dp, color = P.secondary)
                    Txt("Looking at your calendar", T.Label, P.secondary)
                }
            }
            Txt("NOCTIS reads you this when you wake up.", T.Footnote, P.secondary, Modifier.padding(top = 14.dp))
        }
    }
}

@Composable
private fun MorningRow(glyph: ImageVector, title: String, detail: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Glyph(glyph, tint = P.accent, size = 22.dp, modifier = Modifier.padding(top = 1.dp))
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Txt(title, T.Headline)
            Txt(detail, T.Small, P.secondary)
        }
    }
}

private class SetupItem(val title: String, val glyph: ImageVector, val done: Boolean, val go: () -> Unit)

@Composable
private fun Checklist(ui: Ui) {
    val actions = LocalActions.current
    val items = listOf(
        SetupItem("Link your NOCTIS", Glyphs.Device, ui.linked) { actions.tab(MainTab.Device) },
        SetupItem("Connect Google Calendar", Glyphs.Calendar, ui.remote?.calendar?.linked == true) { actions.device(DevicePage.Connections) },
        SetupItem("Connect Gmail for notes", Glyphs.Mail, ui.remote?.gmail?.linked == true) { actions.device(DevicePage.Connections) },
        SetupItem("Add people NOCTIS can email", Glyphs.People, ui.local.contacts.isNotEmpty()) { actions.device(DevicePage.Connections) },
        SetupItem("Tell NOCTIS about you", Glyphs.Person, ui.local.ai.about.isNotBlank()) { actions.device(DevicePage.Talk) },
    )
    val left = items.filter { !it.done }
    if (left.isEmpty()) return
    LabeledSection("Make NOCTIS yours", trailing = "${items.size - left.size} of ${items.size}") {
        Tile(padding = 0.dp) {
            left.take(3).forEachIndexed { i, item ->
                if (i > 0) Hairline(RowInset)
                RowItem(item.glyph, item.title, onClick = item.go, trailing = { Chevron() })
            }
        }
    }
}

/** Something to say to NOCTIS, on a card. */
@Composable
fun QuoteCard(text: String) {
    Column(Modifier.width(236.dp).heightIn(min = 136.dp).clip(CardShape).background(P.card).padding(18.dp)
        .semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Glyph(Glyphs.Quote, tint = P.accent, size = 18.dp)
        Txt(text, T.Label)
    }
}

// ---------------------------------------------------------------- the NOCTIS tab

@Composable
fun DeviceTab(ui: Ui, m: AppModel, page: DevicePage?, onPage: (DevicePage?) -> Unit, avatar: @Composable () -> Unit, onLeavePreview: () -> Unit) {
    when (page) {
        DevicePage.Talk -> AssistantPage(ui, m) { onPage(null) }
        DevicePage.Connections -> ConnectionsPage(ui, m) { onPage(null) }
        null -> DeviceHome(ui, m, onPage, avatar, onLeavePreview)
    }
}

private val Promises = listOf(
    "Your phone stays quiet" to "NOCTIS measures room sound during a tracked night. Only numbers leave the device for your sleep report.",
    "Shared only when you agree" to "What you set up here goes to NOCTIS’s online services after you say yes. You can take that back in your profile.",
    "Nothing to scroll" to "No feeds, no social apps and no notifications.",
    "Room sound, not sleep stages" to "Quiet and active periods reflect the whole room. Missing readings stay blank.",
    "Not a medical device" to "NOCTIS doesn’t diagnose or treat any sleep condition.",
)

@Composable
private fun DeviceHome(ui: Ui, m: AppModel, onPage: (DevicePage?) -> Unit, avatar: @Composable () -> Unit, onLeavePreview: () -> Unit) {
    val actions = LocalActions.current
    val scope = rememberCoroutineScope()
    val is24 = android.text.format.DateFormat.is24HourFormat(LocalContext.current)
    var hop by remember { mutableIntStateOf(0) }
    var confirmUnlink by remember { mutableStateOf(false) }
    var promisesOpen by remember { mutableStateOf(false) }
    LaunchedEffect(ui.linked) { if (ui.linked) hop++ }
    val linked = ui.linked
    val now = rememberClock(m)

    TabPage(if (linked) "My NOCTIS" else "Link NOCTIS", avatar, banner = if (ui.preview) ({ PreviewNote(onLeavePreview) }) else null) {
        NightWindow(hour = now.hour + now.minute / 60f) {
            Column(Modifier.fillMaxWidth().padding(vertical = if (linked) 24.dp else 12.dp, horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                NoctisDevice(Modifier.width(if (linked) 250.dp else 132.dp), mood = if (ui.eyesAsleep) Mood.Sleep else Mood.Rest, hopSignal = hop, bloom = 0.55f)
                if (linked) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        if (ui.boardName != "NOCTIS") Txt(ui.boardName, T.Hero, Night.Text, align = TextAlign.Center)
                        StatusLine(ui, centered = true, onNight = true)
                    }
                }
            }
        }
        if (!linked) {
            Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
                ui.reachNote?.let { Notice(it, NoticeKind.Info) }
                LinkPanel(ui, m, onLinked = {}, showsHeading = false)
            }
            LabeledSection("Make it yours") {
                Tile(padding = 0.dp) {
                    RowItem(Glyphs.Voice, "How it talks", talkLine(ui), onClick = { onPage(DevicePage.Talk) }, trailing = { Chevron() })
                    Hairline(RowInset)
                    RowItem(Glyphs.Calendar, "Calendar, email and weather", connectionsLine(ui), onClick = { onPage(DevicePage.Connections) }, trailing = { Chevron() })
                }
            }
        } else {
            LabeledSection("Now", "How NOCTIS is right now.") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Tile(padding = 0.dp) {
                        RowItem(Glyphs.Voice, "Assistant", when { ui.remote == null -> "Unknown"; ui.remote.assistant -> "Ready to talk"; else -> "Resting. It wakes when NOCTIS is online." })
                        Hairline(RowInset)
                        RowItem(Glyphs.Link, "Linked to this phone", ui.link?.let { linkedOn(it.linkedAt, now.zone) } ?: "")
                    }
                    if (ui.reach == Reach.Offline || ui.clockSilent) Notice(Say.NO_ANSWER, NoticeKind.Info)
                    if (ui.hasPendingChanges) PendingNote()
                    SmallPill("Check again", { m.refresh(force = true) }, Modifier.align(Alignment.CenterHorizontally),
                        busy = ui.reach == Reach.Checking && ui.refreshing)
                }
            }

            AlarmsSection(ui, m)

            NightDisplaySection(ui, m)

            val nothing = ui.remote?.calendar?.linked != true && ui.remote?.gmail?.linked != true
            LabeledSection("Calendar and email", "What’s first tomorrow, and notes NOCTIS sends for you.") {
                Tile(padding = 0.dp) {
                    if (nothing) {
                        RowItem(Glyphs.Calendar, "No calendar yet", "Connect it to see what’s first.")
                        Hairline(RowInset)
                    } else {
                        RowItem(Glyphs.Calendar, "Google Calendar", connLine(ui.remote?.calendar))
                        Hairline(RowInset)
                        RowItem(Glyphs.Mail, "Gmail", connLine(ui.remote?.gmail))
                        Hairline(RowInset)
                    }
                    RowItem(Glyphs.Link, if (nothing) "Connect" else "Calendar, email and weather", connectionsLine(ui),
                        onClick = { onPage(DevicePage.Connections) }, trailing = { Chevron() })
                }
            }

            LabeledSection("Voice", "How NOCTIS talks to you, and how to start a conversation.") {
                Tile(padding = 0.dp) {
                    RowItem(Glyphs.Voice, "How it talks", talkLine(ui), onClick = { onPage(DevicePage.Talk) }, trailing = { Chevron() })
                    Hairline(RowInset)
                    RowItem(Glyphs.Quote, "Talk to it", "Hold its face and ask. Let go when you’re done.")
                }
            }

            LabeledSection("Privacy", "What NOCTIS keeps, who receives it, and how to stop it.") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Tile(padding = 0.dp) {
                        PrivacyNoticeRow()
                        Hairline(RowInset)
                        RowItem(Glyphs.Lock, "Sharing", if (ui.sharingAllowed) "On" else "Off", onClick = actions.sharing, trailing = { Chevron() })
                    }
                    Tile(padding = 0.dp) {
                        DropdownRow("What NOCTIS promises", Glyphs.Shield, promisesOpen, { promisesOpen = !promisesOpen }) {
                            Column(Modifier.padding(horizontal = 18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Promises.forEach { (t, d) ->
                                    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Txt(t, T.Label); Txt(d, T.Small, P.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            LabeledSection("About", "Things you do on NOCTIS itself.") {
                Tile(padding = 0.dp) {
                    RowItem(Glyphs.Wifi, "Wi-Fi", "Swipe up on its face, then tap Wi-Fi. 2.4 GHz networks only.")
                    Hairline(RowInset)
                    RowItem(Glyphs.Moon, "Start sleep", "Swipe down on its face. Leave your phone outside the bedroom.")
                }
            }

            Box(Modifier.padding(top = 12.dp)) {
                LabeledSection("Unlink", "This phone stops changing NOCTIS. NOCTIS keeps working.") {
                    PillButton("Unlink NOCTIS", { confirmUnlink = true }, kind = Kind.Destructive, busy = ui.unlinking)
                }
            }
        }
    }

    if (confirmUnlink) AlertDialog(onDismissRequest = { confirmUnlink = false }, containerColor = P.card,
        title = { Txt("Unlink NOCTIS?", T.Headline) },
        text = { Txt("This phone stops changing NOCTIS’s settings. NOCTIS keeps working and keeps what you told it. To have it forget that too, turn off sharing under Privacy. You can link again with a new code.", T.Body, P.secondary) },
        confirmButton = { TextButton({ confirmUnlink = false; scope.launch { m.unlink() } }) { Txt("Unlink", T.Button, P.error) } },
        dismissButton = { TextButton({ confirmUnlink = false }) { Txt("Cancel", T.Button, P.secondary) } })
}

private fun linkedOn(ms: Long, zone: java.time.ZoneId): String {
    val d = java.time.Instant.ofEpochMilli(ms).atZone(zone)
    return "${d.dayOfMonth} ${d.month.getDisplayName(java.time.format.TextStyle.SHORT, java.util.Locale.getDefault())} ${d.year}"
}

private fun talkLine(ui: Ui) = "${ui.local.ai.personality}, ${if (isFemale(ui.local.ai.voice)) "female" else "male"} voice"

private fun connectionsLine(ui: Ui): String {
    val parts = buildList {
        if (ui.remote?.calendar?.linked == true) add("Calendar")
        if (ui.remote?.gmail?.linked == true) add("Gmail")
        ui.local.place?.let { add(it.name) }
    }
    return if (parts.isEmpty()) "Nothing connected yet" else parts.joinToString(", ")
}

private fun connLine(c: Conn?): String = when {
    c == null -> "Unknown"
    c.linked -> c.account.ifEmpty { "Connected" }
    else -> "Not connected"
}
