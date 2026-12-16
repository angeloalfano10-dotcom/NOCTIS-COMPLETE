package tech.offhours.noctis.ui

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Thin line icons drawn for NOCTIS (24 grid, 1.7 stroke, round ends): the same drawings as the iPhone app. */
object Glyphs {
    private fun line(vararg d: String, stroke: Float = 1.7f): ImageVector =
        ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
            d.forEach {
                addPath(pathData = addPathNodes(it), stroke = SolidColor(Color.White), strokeLineWidth = stroke,
                    strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round)
            }
        }.build()

    private fun solid(vararg d: String, evenOdd: Boolean = false, strokes: List<String> = emptyList()): ImageVector =
        ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
            d.forEach {
                addPath(pathData = addPathNodes(it), fill = SolidColor(Color.White),
                    pathFillType = if (evenOdd) androidx.compose.ui.graphics.PathFillType.EvenOdd else androidx.compose.ui.graphics.PathFillType.NonZero)
            }
            strokes.forEach {
                addPath(pathData = addPathNodes(it), stroke = SolidColor(Color.White), strokeLineWidth = 1.8f,
                    strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round)
            }
        }.build()

    // The tab bar's filled marks, like the iPhone's moon.stars, bed.double and the device.
    val MoonStars = solid("M17.6 16.2A7.6 7.6 0 0 1 8 6.6a7.9 7.9 0 1 0 9.6 9.6z",
        "M16.6 2.6l.75 1.9 1.9.75-1.9.75-.75 1.9-.75-1.9-1.9-.75 1.9-.75z", "M20.4 8.4l.5 1.2 1.2.5-1.2.5-.5 1.2-.5-1.2-1.2-.5 1.2-.5z")
    val Bed = solid("M3.2 12.2h17.6a1.2 1.2 0 0 1 1.2 1.2v3.9H2v-3.9a1.2 1.2 0 0 1 1.2-1.2z", "M2 17.3h2.2v2.4H2zM19.8 17.3H22v2.4h-2.2z",
        "M6.4 8.6h3.8a1 1 0 0 1 1 1v2.6H5.4V9.6a1 1 0 0 1 1-1zM13.8 8.6h3.8a1 1 0 0 1 1 1v2.6h-5.8V9.6a1 1 0 0 1 1-1z",
        "M4 12.2V6.6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v5.6h-1.2V6.6a.8.8 0 0 0-.8-.8H6a.8.8 0 0 0-.8.8v5.6z")
    val DeviceSolid = solid("M6.3 3.5h11.4a2.8 2.8 0 0 1 2.8 2.8v11.4a2.8 2.8 0 0 1-2.8 2.8H6.3a2.8 2.8 0 0 1-2.8-2.8V6.3a2.8 2.8 0 0 1 2.8-2.8z" +
        "M7.2 6.2h9.6a1 1 0 0 1 1 1v9.6a1 1 0 0 1-1 1H7.2a1 1 0 0 1-1-1V7.2a1 1 0 0 1 1-1z" +
        "M9.6 10.4a1.15 1.5 0 1 0 0 3 1.15 1.5 0 1 0 0-3zM14.4 10.4a1.15 1.5 0 1 0 0 3 1.15 1.5 0 1 0 0-3z", evenOdd = true)
    val Crescent = solid("M20.6 14.9A8.4 8.4 0 0 1 9.1 3.4a8.9 8.9 0 1 0 11.5 11.5z")
    val PersonCircle = line("M12 21.2a9.2 9.2 0 1 0 0-18.4 9.2 9.2 0 0 0 0 18.4zM12 12.6a3.3 3.3 0 1 0 0-6.6 3.3 3.3 0 0 0 0 6.6zM5.9 18.4c1.4-2.3 3.5-3.4 6.1-3.4s4.7 1.1 6.1 3.4")
    val Alarm = line("M12 20.5a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM12 9.8v3.9l2.4 1.5M4.6 5.6l2.6-2.1M19.4 5.6l-2.6-2.1")

    val Back = line("M15 5l-7 7 7 7", stroke = 2.2f)
    val Chevron = line("M9.5 6l6 6-6 6", stroke = 2.2f)
    val ChevronDown = line("M6 9.5l6 6 6-6")
    val Close = line("M6.5 6.5l11 11M17.5 6.5l-11 11", stroke = 2.2f)
    val Plus = line("M12 5.5v13M5.5 12h13")
    val Check = line("M5.5 12.5l4.2 4.2L18.5 8")
    val Calendar = line("M5.5 5.5h13a1.5 1.5 0 0 1 1.5 1.5v11.5a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 4 18.5V7a1.5 1.5 0 0 1 1.5-1.5zM4 10h16M8.5 3.5v3.5M15.5 3.5v3.5")
    val Mail = line("M4.5 6h15A1.5 1.5 0 0 1 21 7.5v9a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 16.5v-9A1.5 1.5 0 0 1 4.5 6zM3.6 7l8.4 6.2L20.4 7")
    val Voice = line("M4 10.5v3M8 7.5v9M12 4.5v15M16 8v8M20 10.5v3")
    val Moon = line("M19.5 14.6A7.8 7.8 0 0 1 9.4 4.5a7.8 7.8 0 1 0 10.1 10.1z")
    val Device = line("M6 4.5h12A1.5 1.5 0 0 1 19.5 6v12a1.5 1.5 0 0 1-1.5 1.5H6A1.5 1.5 0 0 1 4.5 18V6A1.5 1.5 0 0 1 6 4.5zM8.6 12.6a1.4 1.4 0 0 1 2.8 0M12.6 12.6a1.4 1.4 0 0 1 2.8 0")
    val Person = line("M12 12a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6zM4.8 19.8c1.3-3.2 4-4.8 7.2-4.8s5.9 1.6 7.2 4.8")
    val People = line("M9 11.5a3.3 3.3 0 1 0 0-6.6 3.3 3.3 0 0 0 0 6.6zM3 19c1-2.8 3.2-4.3 6-4.3s5 1.5 6 4.3M15.5 5.2a3.2 3.2 0 0 1 0 6.1M17.5 14.9c1.6.6 2.8 2 3.5 4.1")
    val Sun = line("M12 15.8a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6zM12 2.8v1.8M12 19.4v1.8M5.5 5.5l1.3 1.3M17.2 17.2l1.3 1.3M2.8 12h1.8M19.4 12h1.8M5.5 18.5l1.3-1.3M17.2 6.8l1.3-1.3")
    val Pin = line("M12 20.8s6.8-6 6.8-11.6a6.8 6.8 0 1 0-13.6 0c0 5.6 6.8 11.6 6.8 11.6zM12 11.6a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8z")
    val Trash = line("M4.5 7h15M9.5 7V4.5h5V7M6.5 7l.9 12.5h9.2L17.5 7")
    val Eye = line("M2.5 12s3.4-6.5 9.5-6.5 9.5 6.5 9.5 6.5-3.4 6.5-9.5 6.5S2.5 12 2.5 12zM12 14.8a2.8 2.8 0 1 0 0-5.6 2.8 2.8 0 0 0 0 5.6z")
    val EyeOff = line("M3.5 3.5l17 17M10.4 5.6A9 9 0 0 1 12 5.5c6.1 0 9.5 6.5 9.5 6.5a16 16 0 0 1-3 3.9M6.6 6.9C4 8.6 2.5 12 2.5 12s3.4 6.5 9.5 6.5c1.7 0 3.2-.5 4.5-1.2M10 10a2.8 2.8 0 0 0 4 4")
    val Link = line("M10.2 13.8a4 4 0 0 0 5.6 0l2.9-2.9a4 4 0 0 0-5.6-5.6l-.9.9M13.8 10.2a4 4 0 0 0-5.6 0l-2.9 2.9a4 4 0 0 0 5.6 5.6l.9-.9")
    val Shield = line("M12 3.2l7 2.8v5.6c0 4.4-2.9 7.5-7 9.2-4.1-1.7-7-4.8-7-9.2V6z")
    val Info = line("M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v5.2M12 7.8v.1")
    val Refresh = line("M19.5 11.5a7.5 7.5 0 1 0-2.2 5.4M19.8 5.5v5.8H14")
    val SignOut = line("M14.5 4.5h3A1.5 1.5 0 0 1 19 6v12a1.5 1.5 0 0 1-1.5 1.5h-3M10 16.2L5.8 12 10 7.8M6 12h9.5")
    val Lock = line("M7 10.5V8a5 5 0 0 1 10 0v2.5M6.5 10.5h11A1.5 1.5 0 0 1 19 12v7a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 5 19v-7a1.5 1.5 0 0 1 1.5-1.5z")
    val Quote = line("M5 17.5c0-4 1.4-7.8 4.6-9.8M5 17.5a2.3 2.3 0 1 0 4.6 0 2.3 2.3 0 0 0-4.6 0zM13.6 17.5c0-4 1.4-7.8 4.6-9.8M13.6 17.5a2.3 2.3 0 1 0 4.6 0 2.3 2.3 0 0 0-4.6 0z")
    val Send = line("M20.5 3.5L10 14M20.5 3.5l-6.6 17-3.9-6.5-6.5-3.9z")
    val Wifi = line("M2.8 9.2a13.2 13.2 0 0 1 18.4 0M6 12.6a8.6 8.6 0 0 1 12 0M9.2 15.9a4 4 0 0 1 5.6 0M12 19.2v.1")
    val Speaker = line("M4.5 9.5h3.2l4.3-3.5v12l-4.3-3.5H4.5zM15.2 9.2a4 4 0 0 1 0 5.6M17.6 7a7.2 7.2 0 0 1 0 10")
}

@Composable
fun Glyph(icon: ImageVector, modifier: Modifier = Modifier, tint: Color = P.primary, size: Dp = 22.dp, label: String? = null) {
    Icon(imageVector = icon, contentDescription = label, tint = tint, modifier = modifier.size(size))
}
