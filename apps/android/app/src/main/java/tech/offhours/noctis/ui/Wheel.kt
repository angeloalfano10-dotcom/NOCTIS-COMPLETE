package tech.offhours.noctis.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.abs

private val ItemH = 40.dp
private const val ROWS = 5

/** One wheel of the iPhone's time picker: the numbers roll past a band in the middle and settle on one, ticking as they go.
 *  The rows away from the middle fade and shrink, as if on a drum. */
@Composable
fun Wheel(count: Int, selected: Int, onSelect: (Int) -> Unit, label: (Int) -> String, width: Dp, name: String, loop: Boolean = true,
          align: TextAlign = TextAlign.Center) {
    val laps = if (loop) 400 else 1
    val start = if (loop) count * (laps / 2) + selected else selected
    val state = rememberLazyListState(start)
    val fling = rememberSnapFlingBehavior(state)
    val haptic = Haptic()
    val scope = rememberCoroutineScope()
    val px = with(LocalDensity.current) { ItemH.toPx() }
    val pick by rememberUpdatedState(onSelect)
    var shown by remember { mutableIntStateOf(selected) }
    LaunchedEffect(state) {
        snapshotFlow { state.firstVisibleItemIndex + if (state.firstVisibleItemScrollOffset > px / 2) 1 else 0 }.collect { i ->
            val v = i % count
            if (v != shown) { shown = v; haptic(HapticFeedbackType.SegmentFrequentTick) }
        }
    }
    LaunchedEffect(state) {
        snapshotFlow { state.isScrollInProgress }.collect { moving -> if (!moving) pick(shown) }
    }
    fun step(by: Int) = scope.launch { state.animateScrollToItem((state.firstVisibleItemIndex + by).coerceIn(0, count * laps - 1)) }
    LazyColumn(Modifier.width(width).height(ItemH * ROWS).clearAndSetSemantics {
        contentDescription = name
        stateDescription = label(shown)
        customActions = listOf(CustomAccessibilityAction("Next") { step(1); true }, CustomAccessibilityAction("Previous") { step(-1); true })
    }, state = state, flingBehavior = fling, contentPadding = PaddingValues(vertical = ItemH * (ROWS / 2))) {
        items(count * laps) { i ->
            Box(Modifier.fillMaxWidth().height(ItemH).graphicsLayer {
                val info = state.layoutInfo.visibleItemsInfo.firstOrNull { it.index == i }
                val center = state.layoutInfo.viewportStartOffset + (state.layoutInfo.viewportEndOffset - state.layoutInfo.viewportStartOffset) / 2f
                val d = if (info == null) 2f else abs((info.offset + info.size / 2f) - center) / px
                alpha = (1f - 0.32f * d).coerceIn(0.12f, 1f)
                val k = (1f - 0.07f * d).coerceIn(0.75f, 1f)
                scaleX = k; scaleY = k
                rotationX = (if (info != null && info.offset + info.size / 2f < center) 1f else -1f) * (d * 18f).coerceAtMost(60f)
            }, contentAlignment = Alignment.Center) {
                Txt(label(i % count), T.Title.copy(fontSize = 23.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Normal), P.primary, align = align,
                    modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

/** The iPhone's wheel time picker: hours, minutes, and AM/PM when the phone uses a 12-hour clock, over one grey band. */
@Composable
fun WheelTimePicker(hour: Int, minute: Int, is24: Boolean, onChange: (Int, Int) -> Unit) {
    var h by remember { mutableIntStateOf(hour) }
    var mm by remember { mutableIntStateOf(minute) }
    fun send() = onChange(h, mm)
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxWidth().height(ItemH).clip(RoundedCornerShape(10.dp)).background(P.fill))
        Row(horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            if (is24) {
                Wheel(24, h, { h = it; send() }, { "%02d".format(it) }, 72.dp, "Hour")
            } else {
                val h12 = if (h % 12 == 0) 12 else h % 12
                Wheel(12, h12 - 1, { v -> val hh = (v + 1) % 12; h = if (h >= 12) hh + 12 else hh; send() }, { "${it + 1}" }, 64.dp, "Hour", align = TextAlign.End)
            }
            Txt(":", T.Title.copy(fontSize = 23.sp), P.primary)
            Wheel(60, mm, { mm = it; send() }, { "%02d".format(it) }, 72.dp, "Minute", align = if (is24) TextAlign.Center else TextAlign.Start)
            if (!is24) Wheel(2, if (h >= 12) 1 else 0, { pm -> h = (h % 12) + if (pm == 1) 12 else 0; send() }, { if (it == 0) "AM" else "PM" }, 64.dp, "AM or PM", loop = false)
        }
    }
}
