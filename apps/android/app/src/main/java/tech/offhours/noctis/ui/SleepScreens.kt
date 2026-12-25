package tech.offhours.noctis.ui

import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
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
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.SleepNight
import tech.offhours.noctis.data.RoomState
import tech.offhours.noctis.data.roomDuration
import tech.offhours.noctis.data.SleepTrend
import tech.offhours.noctis.data.sleepDuration
import tech.offhours.noctis.data.sleepDurationPadded
import java.time.LocalDate
import java.time.ZoneId

private val QuietColor = Color(0xFF879EFF)

/** 0 to 1 once, a moment after a chart first shows: bars grow in from nothing. Straight to 1 with reduced motion. */
@Composable
fun rememberGrow(delayMs: Long = 150): Float {
    val reduce = rememberReducedMotion()
    val a = remember { Animatable(if (reduce) 1f else 0f) }
    LaunchedEffect(Unit) { if (a.value < 1f) { delay(delayMs); a.animateTo(1f, spring(dampingRatio = 0.9f, stiffness = 90f)) } }
    return a.value
}

private fun is24(ctx: android.content.Context) = android.text.format.DateFormat.is24HourFormat(ctx)

@Composable
fun NightReport(night: SleepNight, m: AppModel, title: String = "Your room overnight") {
    val ctx = LocalContext.current
    val zone = m.clockNow().zone
    Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
        LabeledSection(title) { NightSummary(night, zone, is24(ctx)) }
        if (night.observedSeconds > 0) {
            LabeledSection("Room sound") { Tile { RoomActivity(night, zone, is24(ctx)) } }
        }
    }
}

/** Show what was observed, not an estimate of how long someone was asleep. */
@Composable
private fun NightSummary(night: SleepNight, zone: ZoneId, is24: Boolean) {
    Tile {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (night.hasReadings) {
                Txt(roomDuration(night.quietSeconds) + " quiet", T.Big)
                Txt("Longest quiet stretch: ${roomDuration(night.longestQuietSeconds)}", T.Small)
                Txt("Active room: ${roomDuration(night.activeSeconds)}", T.Small)
            } else {
                Txt("Not enough room readings", T.Headline)
                Txt("NOCTIS needs ten minutes of usable room readings to save a report.", T.Small, P.secondary)
            }
            Txt("Tracked ${Words.time(night.start, zone, is24)} to ${Words.time(night.end, zone, is24)} · ${roomDuration(night.trackedSeconds)}", T.Small, P.secondary)
            Txt("${night.coveragePercent}% coverage · ${roomDuration(night.observedSeconds)} measured", T.Small)
            if (night.missingSeconds > 0) {
                Txt("${roomDuration(night.missingSeconds)} without readings. Gaps don’t count as quiet.", T.Small, P.secondary)
            }
            if (night.hasReadings && !night.comparable) {
                Txt("Not included in weekly comparisons. Those need 30 minutes of readings and at least 80% coverage.", T.Footnote, P.secondary)
            }
            night.lightWake?.let { w ->
                Txt("Alarm signal at ${Words.time(w, zone, is24)}.", T.Small)
            }
            Txt("Room sound can’t tell who made a noise or whether you were asleep.", T.Footnote, P.secondary)
        }
    }
}

@Composable
private fun RoomActivity(night: SleepNight, zone: ZoneId, is24: Boolean) {
    val amber = P.accent
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.semantics(mergeDescendants = true) { }) {
        Txt(if (night.bursts == 1L) "1 short sound burst" else "${night.bursts} short sound bursts", T.Headline)
        val grow = rememberGrow(250)
        Canvas(Modifier.fillMaxWidth().height(90.dp).clearAndSetSemantics { }) {
            val span = (night.end - night.start).coerceAtLeast(1).toFloat()
            val peak = night.epochs.maxOfOrNull { it.level }?.coerceAtLeast(6.0) ?: 6.0
            night.epochs.forEach { e ->
                val x = (e.start - night.start) / span * size.width
                val width = minOf(size.width - x, size.width * 30_000f / span)
                val h = (maxOf(0.7, e.level) / peak * size.height).toFloat().coerceAtMost(size.height) * grow
                drawRect(if (e.quiet) QuietColor else amber, Offset(x, size.height - h), Size(width, h))
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Txt(Words.time(night.start, zone, is24), T.Footnote, P.secondary)
            Txt(Words.time(night.end, zone, is24), T.Footnote, P.secondary)
        }
        Txt("Taller bars mean louder sound. Amber marks activity, blue marks quiet. Gaps mean no reading.", T.Small, P.secondary)
    }
}

/** Preserve missing intervals instead of drawing through them. */
@Composable
fun RoomStrip(night: SleepNight, modifier: Modifier = Modifier) {
    val amber = P.accent
    Canvas(modifier.clearAndSetSemantics { }) {
        val span = (night.end - night.start).coerceAtLeast(1).toFloat()
        night.runs.forEach { r ->
            if (r.state == RoomState.Missing) return@forEach
            val active = r.state == RoomState.Active
            val h = size.height * (if (active) 0.95f else 0.36f)
            val x = (r.start - night.start) / span * size.width
            val width = (r.end - r.start) / span * size.width
            drawRect(if (active) amber else QuietColor, Offset(x, size.height - h), Size(width, h))
        }
    }
}

/** Observed quiet time only. A dot is a measured zero; an empty slot has no comparable data. */
@Composable
private fun WeekChart(week: List<Pair<LocalDate, SleepNight?>>) {
    val measurer = rememberTextMeasurer()
    val label = T.Footnote.copy(color = P.secondary)
    val small = T.Caption.copy(color = P.secondary, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
    val hair = P.hair
    val ink = P.secondary
    val grow = rememberGrow(200)
    val real = week.mapNotNull { it.second?.takeIf { n -> n.comparable } }
    val avg = SleepTrend.averageQuiet(real)
    val top = ((real.maxOfOrNull { it.quietSeconds } ?: 0L).coerceAtLeast(8 * 3600L) / 3600f).let { kotlin.math.ceil(it / 2f) * 2f } * 3600f
    val desc = week.joinToString(". ") { (d, n) -> d.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale.getDefault()) + ": " + (n?.takeIf { it.comparable }?.let { roomDuration(it.quietSeconds) + " quiet" } ?: "no comparable readings") }
    Canvas(Modifier.fillMaxWidth().height(170.dp).clearAndSetSemantics { contentDescription = desc }) {
        val axis = 34.dp.toPx()
        val plotW = size.width - axis
        val slot = plotW / 7
        val plot = size.height - 24.dp.toPx()
        val y = { secs: Float -> plot - secs / top * (plot - 8.dp.toPx()) }
        // the hours at the side: 0 h, the middle, the top
        listOf(0f, top / 2, top).forEach { v ->
            val yy = y(v)
            drawLine(hair, Offset(0f, yy), Offset(plotW, yy), 1f, pathEffect = if (v == 0f) null else androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())))
            val t = measurer.measure("${(v / 3600).toInt()} h", small)
            drawText(t, topLeft = Offset(plotW + 6.dp.toPx(), yy - t.size.height / 2))
        }
        week.forEachIndexed { i, (d, n) ->
            val x = i * slot + slot * 0.22f
            val bw = slot * 0.56f
            val night = n?.takeIf { it.comparable }
            if (night != null) {
                val local = ((grow * 1.3f - i * 0.05f) / 1f).coerceIn(0f, 1f)
                val hh = night.quietSeconds / top * (plot - 8.dp.toPx()) * local
                if (night.quietSeconds == 0L) {
                    drawCircle(QuietColor, radius = 3.dp.toPx(), center = Offset(x + bw / 2, plot))
                } else if (hh > 0f) {
                    drawRoundRect(QuietColor, Offset(x, plot - hh), Size(bw, hh), CornerRadius(minOf(5.dp.toPx(), hh / 2)))
                }
            }
            val day = measurer.measure(d.dayOfWeek.getDisplayName(java.time.format.TextStyle.SHORT, java.util.Locale.getDefault()).take(1), label)
            drawText(day, topLeft = Offset(i * slot + (slot - day.size.width) / 2, plot + 6.dp.toPx()))
        }
        if (avg != null) {
            val yy = y(avg.toFloat())
            drawLine(ink.copy(alpha = 0.7f * grow), Offset(0f, yy), Offset(plotW, yy), 1.5f, pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx())))
            val t = measurer.measure("Average ${sleepDurationPadded(avg)}", small.copy(color = ink))
            drawText(t, topLeft = Offset(plotW - t.size.width, yy - t.size.height - 3.dp.toPx()), alpha = grow)
        }
    }
}

// ---------------------------------------------------------------- the Sleep tab

@Composable
fun SleepTab(ui: Ui, m: AppModel, avatar: @Composable () -> Unit, onLeavePreview: () -> Unit) {
    val actions = LocalActions.current
    val ctx = LocalContext.current
    val now = m.clockNow()
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    val openNight = ui.nights.firstOrNull { it.id == open }
    BackHandler(openNight != null) { open = null }

    if (openNight != null) { NightPage(openNight, m, onBack = { open = null }); return }

    TabPage("Sleep", avatar, banner = if (ui.preview) ({ PreviewNote(onLeavePreview) }) else null) {
        val last = ui.latestNight
        if (last != null) {
            Box(Modifier.rise()) { NightReport(last, m, last.title(now)) }
            val week = (6 downTo 0).map { back ->
                val d = now.toLocalDate().minusDays(back.toLong())
                d to ui.nights.firstOrNull { it.wakeDay(now.zone) == d }
            }
            val real = week.mapNotNull { it.second?.takeIf { n -> n.comparable } }
            val avg = SleepTrend.averageQuiet(real)
            val summary = if (avg == null) "No comparable nights yet."
                else "Average quiet time: ${sleepDurationPadded(avg)} across ${real.size} of the last 7 nights."
            LabeledSection("Quiet time this week", "$summary Only nights with 30 minutes of readings and at least 80% coverage count. A dot means no quiet time; a blank day has no comparable data.") {
                Tile { WeekChart(week) }
            }
            if (ui.nights.size > 1) LabeledSection("Earlier nights") {
                Tile(padding = 0.dp) {
                    ui.nights.drop(1).take(30).forEachIndexed { i, n ->
                        if (i > 0) Hairline()
                        Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).pressable({ open = n.id }, label = "Open the night", scale = 1f, dim = 0.55f)
                            .padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            Column(Modifier.weight(1f)) {
                                Txt(n.title(now), T.Label)
                                Txt(if (n.hasReadings) roomDuration(n.quietSeconds) + " quiet · ${n.coveragePercent}% coverage" else "Not enough room readings", T.Small, P.secondary)
                            }
                            RoomStrip(n, Modifier.width(84.dp).height(22.dp))
                            Chevron()
                        }
                    }
                }
            }
        } else {
            NightWindow(hour = now.hour + now.minute / 60f) {
                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    NoctisDevice(Modifier.width(120.dp).align(Alignment.CenterHorizontally), mood = Mood.Sleep, bloom = 0.35f)
                    Txt("Your first night shows here", T.Hero, Night.Text)
                    Txt("Start sleep on NOCTIS tonight to see when your room was quiet or active.", T.Body, Night.Muted)
                    PillButton("Go to Tonight", { actions.tab(MainTab.Tonight) }, onNight = true)
                }
            }
        }
        HowItWorks()
    }
}

/** "Preview, sample data" in a capsule under the title, with a way out, as on the iPhone. */
@Composable
fun PreviewNote(onLeave: () -> Unit) {
    Row(Modifier.rise().fillMaxWidth().heightIn(min = 46.dp).clip(PillShape).background(P.card).border(0.5.dp, P.hair, PillShape)
        .padding(start = 18.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(P.accent))
        Txt("Preview, sample data", T.Small, P.primary, Modifier.weight(1f))
        Box(Modifier.heightIn(min = 44.dp).clip(PillShape).pressable(onLeave, label = "Leave preview").padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
            Txt("Leave", T.Eyebrow, P.accent)
        }
    }
}

@Composable
private fun HowItWorks() {
    var open by remember { mutableStateOf(false) }
    Tile(padding = 0.dp) {
        DropdownRow("How it works", Glyphs.Info, open, { open = !open }) {
            Column {
                Hairline(RowInset)
                RowItem(Glyphs.Moon, "NOCTIS measures room sound", "A 30-second reading counts as quiet if it’s less than 10 dB above the room baseline and has no short bursts. Other people and pets can affect it.")
                Hairline(RowInset)
                RowItem(Glyphs.Shield, "No audio saved for this report", "Every 30 seconds NOCTIS keeps a sound level and a count of bursts. Your phone gets those numbers in the morning.")
                Hairline(RowInset)
                RowItem(Glyphs.Device, "NOCTIS wakes you gently", "A wake window lets NOCTIS ring early when it hears stirring.")
                Hairline(RowInset)
                RowItem(Glyphs.Info, "About your report", "NOCTIS is not a medical device and doesn’t diagnose or treat any sleep condition.")
            }
        }
    }
}

@Composable
private fun NightPage(night: SleepNight, m: AppModel, onBack: () -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    SubPage(night.title(m.clockNow()), onBack, "Sleep") {
        NightReport(night, m)
        PillButton("Delete this night", { confirm = true }, kind = Kind.Destructive)
        Footnote("It’s removed from this phone. NOCTIS holds the last readings until it restarts or another night begins.")
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, containerColor = P.card,
        title = { Txt("Delete this night?", T.Headline) }, text = { Txt("It’s removed from this phone.", T.Body, P.secondary) },
        confirmButton = { TextButton({ confirm = false; m.deleteNight(night.id); onBack() }) { Txt("Delete", T.Button, P.error) } },
        dismissButton = { TextButton({ confirm = false }) { Txt("Cancel", T.Button, P.secondary) } })
}

// ---------------------------------------------------------------- the night, and the morning

/** Shown while NOCTIS is tracking: the phone is out of the way, and this is how to end the night. */
@Composable
fun SleepModeScreen(ui: Ui, m: AppModel) = ForceDark {
    val s = ui.sleep
    var confirmEnd by remember(s.started, s.syncing) { mutableStateOf(false) }
    val ctx = LocalContext.current
    val zone = m.clockNow().zone
    val is24 = is24(ctx)
    val elapsed by produceState(0L, s.started) { while (true) { value = ((System.currentTimeMillis() - (s.started ?: System.currentTimeMillis())) / 1000).coerceAtLeast(0); delay(30_000) } }
    val scope = rememberCoroutineScope()
    val next = ui.nextAlarm(m.clockNow())

    // The screen fades to almost nothing after a little while, so it doesn't light the room. A touch brings it back.
    var awake by remember { mutableStateOf(true) }
    var touches by remember { mutableIntStateOf(0) }
    LaunchedEffect(touches) { awake = true; delay(10_000); awake = false }
    val dim by androidx.compose.animation.core.animateFloatAsState(if (awake) 1f else 0.18f,
        if (awake) Pace.page() else tween(2400), label = "dim")
    val now = rememberClock(m)
    Box(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { awaitEachGesture { awaitFirstDown(requireUnconsumed = false); touches++ } }) {
        NightSky(Modifier.matchParentSize(), now.hour + now.minute / 60f, strength = 1.2f)
        Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.35f)))
        BoxWithConstraints(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().graphicsLayer { alpha = dim }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(bottom = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.padding(top = 12.dp).clip(PillShape).background(Color.White.copy(alpha = 0.08f)).padding(horizontal = 14.dp, vertical = 8.dp)
                    .semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    PulseDot()
                    Txt(if (elapsed >= 16 * 3600) "16 hours reached · Collect report" else "On NOCTIS · ${sleepDuration(elapsed)}", T.Small, Color.White)
                }
            }
            Column(Modifier.padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Txt(Words.clock(now.hour, now.minute, is24), TextStyle(fontFamily = Rounded, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, fontSize = 84.sp,
                    lineHeight = 92.sp, fontFeatureSettings = "tnum", letterSpacing = (-0.01).em), Color.White.copy(alpha = 0.92f), align = TextAlign.Center)
                Txt(now.format(java.time.format.DateTimeFormatter.ofPattern("EEEE d MMMM", androidx.compose.ui.platform.LocalConfiguration.current.locales[0])), T.Body, Color.White.copy(alpha = 0.72f))
                NoctisDevice(Modifier.padding(top = 28.dp).width(150.dp), mood = Mood.Sleep, bloom = 0.25f, interactive = false)
                s.syncError?.let {
                    Txt(it, T.Small, Color.White, Modifier.padding(16.dp), align = TextAlign.Center)
                    PillButton("Leave without report", { m.leaveReport() }, kind = Kind.Quiet, onNight = true, modifier = Modifier.padding(horizontal = 32.dp))
                    Txt("NOCTIS stops automatically after 16 hours.", T.Footnote, Color.White.copy(alpha = 0.72f))
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.padding(horizontal = 32.dp).padding(bottom = 20.dp).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (next != null) Glyph(Glyphs.Alarm, tint = Night.Lamp, size = 20.dp)
                    Txt(when {
                        next == null -> "Check NOCTIS for your next alarm."
                        next.first.window > 0 -> "NOCTIS may wake you between ${Words.time(next.second.minusMinutes(next.first.window.toLong()).toInstant().toEpochMilli(), zone, is24)} and ${Words.time(next.second.toInstant().toEpochMilli(), zone, is24)}."
                        else -> "NOCTIS rings at ${Words.time(next.second.toInstant().toEpochMilli(), zone, is24)}."
                    }, T.Small, if (next == null) Color.White.copy(alpha = 0.72f) else Color.White)
                }
                Box(Modifier.padding(horizontal = 32.dp).padding(bottom = 12.dp)) {
                    if (s.syncing) Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        EyesLoader(width = 46.dp, color = Night.Lamp); Spacer(Modifier.width(12.dp)); Txt("Bringing your night home", T.Body, Color.White.copy(alpha = 0.72f))
                    } else HoldButton(
                        if (s.syncError == null) "I’m up · Tap or hold" else "Retry · Tap or hold",
                        "End the night and collect the report",
                        onDone = { scope.launch { m.wakeUp() } },
                        onTap = { confirmEnd = true }
                    )
                }
                Txt("You can lock your phone. NOCTIS keeps the numbers for up to 16 hours.", T.Footnote, Color.White.copy(alpha = 0.72f),
                    Modifier.padding(horizontal = 40.dp), align = TextAlign.Center)
            }
        }
        }
    }
    if (confirmEnd) AlertDialog(
        onDismissRequest = { confirmEnd = false },
        containerColor = P.card,
        title = { Txt(if (s.syncError == null) "End the night on NOCTIS?" else "Try to finish and collect the report again?", T.Headline) },
        confirmButton = { TextButton({
            confirmEnd = false
            scope.launch { m.wakeUp() }
        }) { Txt(if (s.syncError == null) "End the night" else "Retry", T.Button, P.accent) } },
        dismissButton = { TextButton({ confirmEnd = false }) { Txt("Cancel", T.Button, P.secondary) } }
    )
}

/** A soft amber dot with a ring that keeps spreading out from it, while NOCTIS listens. */
@Composable
private fun PulseDot() {
    val reduce = rememberReducedMotion()
    val t = if (reduce) 0f else androidx.compose.animation.core.rememberInfiniteTransition(label = "pulse").animateFloat(0f, 1f,
        androidx.compose.animation.core.infiniteRepeatable(tween<Float>(1800)), label = "p").value
    Canvas(Modifier.size(8.dp)) {
        drawCircle(Night.Lamp.copy(alpha = 0.35f * (1f - t)), radius = size.minDimension / 2 * (1f + 1.4f * t))
        drawCircle(Night.Lamp)
    }
}

/** The morning: dawn, a greeting, and the night read back. */
@Composable
fun MorningScreen(ui: Ui, m: AppModel) {
    val night = ui.sleep.finished
    var hop by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { delay(500); hop++ }
    Column(Modifier.fillMaxSize().background(P.page).verticalScroll(rememberScrollState()).statusBarsPadding().navigationBarsPadding()
        .padding(horizontal = Margin).padding(top = 12.dp, bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
        val rise = remember { Animatable(0f) }
        LaunchedEffect(Unit) { rise.animateTo(1f, tween(1800)) }
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(30.dp)).background(Brush.verticalGradient(listOf(Color(0xFF10122A), Color(0xFF3B2A4A), Color(0xFFC8794A), Color(0xFFFFC27A))))) {
            Canvas(Modifier.matchParentSize()) {
                val r = size.width * (0.35f + 0.5f * rise.value)
                drawCircle(Brush.radialGradient(listOf(Color(0xFFFFE2B0).copy(alpha = 0.75f), Color.Transparent), center = Offset(size.width / 2, size.height), radius = r), r, Offset(size.width / 2, size.height))
            }
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Txt(if (ui.name.isEmpty()) "Good morning." else "Good morning, ${ui.name}.", T.Hero, Night.Text, Modifier.fillMaxWidth().semantics { heading() })
                NoctisDevice(Modifier.width(120.dp), hopSignal = hop, bloom = 0.6f)
            }
        }
        if (night != null) NightReport(night, m)
        PillButton("Done", { m.closeMorning() })
    }
}

