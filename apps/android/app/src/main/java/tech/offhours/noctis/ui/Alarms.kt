@file:OptIn(ExperimentalMaterial3Api::class)

package tech.offhours.noctis.ui

import androidx.compose.animation.animateContentSize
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerDefaults
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.Say
import tech.offhours.noctis.Ui
import tech.offhours.noctis.data.DeviceAlarm

private fun alarmTime(a: DeviceAlarm, is24: Boolean) = Words.clock(a.hour, a.minute, is24)

/** NOCTIS keeps a one-time alarm's day as "20261228": shown as "Monday 28 December". */
private fun plainDate(yyyymmdd: String): String = runCatching {
    java.time.LocalDate.parse(yyyymmdd, java.time.format.DateTimeFormatter.BASIC_ISO_DATE)
        .format(java.time.format.DateTimeFormatter.ofPattern("EEEE d MMMM", java.util.Locale.getDefault()))
}.getOrDefault(yyyymmdd)

/** The alarms on NOCTIS. NOCTIS keeps and rings them; the app sets them. */
@Composable
fun AlarmsSection(ui: Ui, m: AppModel) {
    val actions = LocalActions.current
    val is24 = android.text.format.DateFormat.is24HourFormat(LocalContext.current)
    val now = rememberClock(m)
    val scope = rememberCoroutineScope()
    val haptic = Haptic()
    var draft by remember { mutableStateOf<List<DeviceAlarm>?>(null) }
    var saveJob by remember { mutableStateOf<Job?>(null) }
    var failedList by remember { mutableStateOf<List<DeviceAlarm>?>(null) }
    var saveError by remember { mutableStateOf<String?>(null) }
    val alarms = ui.alarms
    val list = draft ?: alarms.orEmpty()

    suspend fun send(next: List<DeviceAlarm>): Boolean {
        draft = next
        saveError = null
        failedList = null
        val ok = m.saveAlarms(next)
        if (draft == next) draft = null
        if (!ok) {
            failedList = next
            saveError = "Save wasn’t confirmed on NOCTIS. Check that it’s online and try again."
        }
        haptic(if (ok) HapticFeedbackType.Confirm else HapticFeedbackType.Reject)
        return ok
    }

    LabeledSection("Alarms", "Set on NOCTIS. Rings even if your phone is off.") {
        if (alarms == null) {
            Tile(padding = 0.dp) {
                if (ui.remote?.boardOffline == true) RowItem(Glyphs.Moon, "Alarms aren’t loaded", Say.NO_ANSWER)
                else RowItem(Glyphs.Moon, "Alarms aren’t loaded yet", "Check again, or swipe up on NOCTIS’s face to set one there.")
            }
            SmallPill("Refresh alarms", { m.refresh(force = true) })
        } else {
            Column(Modifier.animateContentSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                saveError?.let { msg ->
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Notice(msg, NoticeKind.Error)
                        failedList?.let { retry ->
                            SmallPill("Try again", { scope.launch { send(retry) } })
                        }
                    }
                }
                if (list.isEmpty()) Tile(padding = 0.dp) { RowItem(Glyphs.Moon, "No alarms yet", "Add one and NOCTIS wakes you gently, with sound and vibration. Your phone can stay on silent.") }
                else Tile(padding = 0.dp) {
                    list.forEachIndexed { i, a ->
                        if (i > 0) Hairline()
                        val skipped = a.isSkipped(now)
                        val skipKey = a.nextOccurrenceDateKey(now)
                        val canShowSkip = skipKey != null && (skipped || a.canSkip(list, now))
                        val skipDay = if (skipKey != null) DeviceAlarm.friendlyDateKey(skipKey, now, a.resolvedZone(now.zone)) else null
                        val skipLabelDay = if (skipDay == "Today" || skipDay == "Tomorrow") skipDay.lowercase() else skipDay
                        val skipTitle = if (canShowSkip && skipLabelDay != null) {
                            if (skipped) "Undo skip" else "Skip $skipLabelDay"
                        } else null
                        val skippedText = if (skipped && skipDay != null) "Skipped $skipDay" else null
                        AlarmRow(
                            a = a,
                            is24 = is24,
                            skippedText = skippedText,
                            skipTitle = skipTitle,
                            onSkip = if (canShowSkip && skipKey != null) {
                                {
                                    saveJob?.cancel()
                                    val next = list.map { if (it.id == a.id) it.copy(omit = if (skipped) null else skipKey) else it }
                                    scope.launch { send(next) }
                                }
                            } else null,
                            onEdit = { actions.editAlarm(a) },
                            onToggle = { on ->
                                val next = list.map { if (it.id == a.id) it.copy(on = on).movedOn(m.clockNow()) else it }
                                // The switch moves at once. The save waits for the owner to stop flipping.
                                draft = next
                                saveJob?.cancel()
                                saveJob = scope.launch { delay(600); send(next) }
                            },
                        )
                    }
                }
                if (list.size < DeviceAlarm.LIMIT) SmallPill(if (list.isEmpty()) "Add an alarm" else "Add another", { actions.editAlarm(null) }, icon = Glyphs.Plus)
                if (ui.savingAlarms) Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    EyesLoader(width = 34.dp); Txt("Saving on NOCTIS", T.Small, P.secondary)
                } else SmallPill("Refresh alarms", { m.refresh(force = true) })
                Footnote("Times follow the clock on NOCTIS.")
            }
        }
    }
}

@Composable
private fun AlarmRow(
    a: DeviceAlarm,
    is24: Boolean,
    skippedText: String? = null,
    skipTitle: String? = null,
    onSkip: (() -> Unit)? = null,
    onEdit: () -> Unit,
    onToggle: (Boolean) -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).clickable(role = Role.Button, onClickLabel = "Edit alarm", onClick = onEdit).padding(horizontal = 18.dp, vertical = 12.dp)
                .semantics(mergeDescendants = true) {
                    val base = "${alarmTime(a, is24)}, ${a.daysText}. ${a.windowText}"
                    contentDescription = skippedText?.let { "$base. $it" } ?: base
                },
                verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Txt(alarmTime(a, is24), T.Big.copy(fontSize = androidx.compose.ui.unit.TextUnit(34f, androidx.compose.ui.unit.TextUnitType.Sp)), if (a.on) P.primary else P.secondary)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Glyph(Glyphs.Speaker, tint = P.secondary, size = 16.dp)
                    Txt(a.tone?.let { DeviceAlarm.ALL_TONES.getOrNull(it) } ?: "Sound set on NOCTIS", T.Small, P.secondary)
                }
                a.date?.takeIf { a.days.isEmpty() }?.let { Txt("On ${plainDate(it)}", T.Small, P.secondary) }
                if (skippedText != null) Txt(skippedText, T.Small, P.accent)
                else if (a.omit != null) Txt("Next occurrence skipped or already rung", T.Small, P.secondary)
                Txt(a.daysText + if (a.window > 0) ", wakes you up to ${a.window} min early" else "", T.Small, P.secondary)
            }
            NoctisSwitch(a.on, onToggle, "Alarm at ${alarmTime(a, is24)}")
        }
        if (skipTitle != null && onSkip != null) {
            Hairline(start = 18.dp)
            Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                SmallPill(skipTitle, onSkip)
            }
        }
    }
}

/** A new alarm, or one to change: the time, the days, the sound, the wake window. */
@Composable
fun AlarmSheet(m: AppModel, ui: Ui, alarm: DeviceAlarm?, onClose: () -> Unit) {
    val isNew = alarm == null
    val is24 = android.text.format.DateFormat.is24HourFormat(LocalContext.current)
    var a by remember { mutableStateOf(alarm ?: DeviceAlarm(tone = 0)) }
    var busy by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    suspend fun commit(next: List<DeviceAlarm>): Boolean {
        busy = true
        val ok = m.saveAlarms(next)
        busy = false
        failed = !ok
        if (ok) onClose()
        return ok
    }
    fun current(): List<DeviceAlarm> = ui.alarms.orEmpty()
    fun save() = scope.launch {
        val edited = a.movedOn(m.clockNow())
        val next = if (current().any { it.id == edited.id }) current().map { if (it.id == edited.id) edited else it } else current() + edited
        commit(next.sortedWith(compareBy({ it.hour }, { it.minute })))
    }

    SheetPage(if (isNew) "New alarm" else "Alarm", onClose, bar = {
        PillButton(if (isNew) "Set on NOCTIS" else "Save on NOCTIS", { save() }, busy = busy)
    }) {
        WheelTimePicker(a.hour, a.minute, is24) { hh, mm -> a = a.copy(hour = hh, minute = mm) }
        LabeledSection("Repeat", trailing = a.daysText) { DayPicker(a.days) { a = a.copy(days = it) } }
        LabeledSection("Sound on NOCTIS") {
            AlarmTonePicker(a.tone, alarm != null && alarm.tone == null) { a = a.copy(tone = it) }
        }
        LabeledSection("Wake window") {
            Segmented(DeviceAlarm.WINDOWS.map { if (it == 0) "Off" else "$it min" }, DeviceAlarm.WINDOWS.indexOf(a.window).coerceAtLeast(0),
                { a = a.copy(window = DeviceAlarm.WINDOWS[it]) }, "Wake window")
            Footnote(if (a.window == 0) "NOCTIS rings at the time exactly."
            else "During a tracked night, NOCTIS may wake you up to ${a.window} minutes early based on room sound. Otherwise it rings at the set time.")
        }
        if (failed) Notice("Save wasn’t confirmed. Close this sheet and refresh alarms before editing again.", NoticeKind.Error)
        if (!isNew) PillButton("Delete alarm", { confirmDelete = true }, kind = Kind.Destructive)
    }
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, containerColor = P.card,
        title = { Txt("Delete this alarm?", T.Headline) },
        text = { Txt("It stops ringing on NOCTIS.", T.Body, P.secondary) },
        confirmButton = { TextButton({ confirmDelete = false; scope.launch { commit(current().filter { it.id != a.id }) } }) { Txt("Delete", T.Button, P.error) } },
        dismissButton = { TextButton({ confirmDelete = false }) { Txt("Cancel", T.Button, P.secondary) } })
}

/** The seven days as round buttons, Monday first. None picked means once. */
@Composable
private fun DayPicker(days: List<Int>, onChange: (List<Int>) -> Unit) {
    val haptic = Haptic()
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (d in 1..7) {
            val on = d in days
            val bg by androidx.compose.animation.animateColorAsState(if (on) P.accent else P.fill, Pace.state(), label = "day")
            Box(Modifier.weight(1f).aspectRatio(1f).heightIn(min = 44.dp).pressable({
                    haptic(HapticFeedbackType.ContextClick)
                    onChange(if (on) days - d else (days + d).sorted())
                }, role = Role.Checkbox, scale = 0.88f, dim = 1f).clip(CircleShape).background(bg)
                .then(Modifier).semantics { contentDescription = DeviceAlarm.longDay(d); selected = on },
                contentAlignment = Alignment.Center) {
                Txt(DeviceAlarm.shortDay(d).take(1), T.Headline, if (on) P.onAccent else P.primary)
            }
        }
    }
}
