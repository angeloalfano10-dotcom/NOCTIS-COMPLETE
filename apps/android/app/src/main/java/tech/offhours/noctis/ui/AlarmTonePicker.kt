package tech.offhours.noctis.ui

import android.media.MediaPlayer
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import tech.offhours.noctis.R
import tech.offhours.noctis.data.DeviceAlarm

/** A missing tone means the clock owns that choice. Never invent a Chimes selection. */
@Composable
internal fun AlarmTonePicker(tone: Int?, canKeepClockTone: Boolean, select: (Int?) -> Unit) {
    val selected = tone?.takeIf { it in DeviceAlarm.TONES.indices }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (selected == null) {
            var choose by remember { mutableStateOf(false) }
            Footnote("Sound set on NOCTIS. Changing the time keeps that sound.")
            androidx.compose.foundation.layout.Box {
                SmallPill("Choose a different sound", { choose = true })
                DropdownMenu(expanded = choose, onDismissRequest = { choose = false }) {
                    DeviceAlarm.TONES.forEachIndexed { index, name ->
                        DropdownMenuItem(text = { Txt(name, T.Label) }, onClick = { choose = false; select(index) })
                    }
                }
            }
        } else {
            Segmented(DeviceAlarm.TONES, selected, { select(it) }, "Alarm sound")
            key(selected) { LocalTonePreview(selected) }
            if (canKeepClockTone) SmallPill("Keep NOCTIS sound", { select(null) })
        }
    }
}

private val samples = listOf(R.raw.tone0, R.raw.tone1, R.raw.tone2, R.raw.tone3)

/** Short local previews only: no connection, alarm command or volume changes. */
@Composable
private fun LocalTonePreview(tone: Int) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var failed by remember { mutableStateOf(false) }

    fun stop() {
        val previous = player
        player = null
        previous?.release()
    }

    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_PAUSE) stop() }
        owner.lifecycle.addObserver(observer)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            stop()
        }
    }

    SmallPill(if (player == null) "Preview ${DeviceAlarm.TONES[tone]} on phone" else "Stop preview", {
        if (player != null) {
            stop()
        } else {
            failed = false
            try {
                val sound = MediaPlayer.create(context, samples[tone])
                if (sound == null) failed = true
                else {
                    player = sound
                    sound.setOnCompletionListener { if (player === it) stop() }
                    sound.setOnErrorListener { current, _, _ ->
                        if (player === current) { failed = true; stop() }
                        true
                    }
                    sound.start()
                }
            } catch (_: RuntimeException) {
                stop()
                failed = true
            }
        }
    })
    if (failed) Footnote("Preview unavailable. You can still save this alarm.")
}
