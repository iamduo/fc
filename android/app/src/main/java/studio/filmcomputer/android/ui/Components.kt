package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.LensFilter

@Composable
fun PanelHeading(
    title: String,
    caption: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = (-0.4).sp,
                color = FcColors.Ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    text = caption,
                    fontSize = 13.sp,
                    color = FcColors.Silver,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (trailing != null) trailing()
    }
}

@Composable
fun SectionCaption(title: String, modifier: Modifier = Modifier) {
    Text(
        text = title.uppercase(),
        fontSize = 11.sp,
        fontWeight = FontWeight.Medium,
        fontFamily = FontFamily.Monospace,
        letterSpacing = 0.8.sp,
        color = FcColors.Silver,
        modifier = modifier,
    )
}

@Composable
fun PanelOption(
    title: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    detail: String? = null,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Box(
        modifier = modifier
            .height(if (detail == null) 42.dp else 54.dp)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            modifier = Modifier.padding(horizontal = 4.dp),
        ) {
            Text(
                text = title,
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    !enabled -> FcColors.SilverDim.copy(alpha = 0.45f)
                    selected -> FcColors.Ink
                    else -> FcColors.Silver
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (detail != null) {
                Spacer(Modifier.height(1.dp))
                Text(
                    text = detail,
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.SilverDim,
                    maxLines = 1,
                )
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .height(if (selected) 2.dp else 0.5.dp)
                .background(if (selected) FcColors.Marker else FcColors.Rule),
        )
    }
}

@Composable
fun HairlineDivider(modifier: Modifier = Modifier) {
    HorizontalDivider(modifier = modifier, thickness = 0.5.dp, color = FcColors.Rule)
}

@Composable
fun FilterRingIcon(
    filter: LensFilter,
    seated: Boolean,
    size: Dp = 44.dp,
    modifier: Modifier = Modifier,
) {
    val glassColor = Color(0xFF000000.toInt() or filter.rgbHex)
    Canvas(modifier = modifier.size(size)) {
        val side = this.size.minDimension
        val bezel = (side * 0.11f).coerceIn(3f, 8f)
        val radius = side / 2f
        val innerRadius = radius - bezel

        // Optical glass tint
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(glassColor.copy(alpha = 0.92f), glassColor.copy(alpha = 0.65f)),
                center = Offset(radius * 0.85f, radius * 0.85f),
                radius = innerRadius * 1.3f,
            ),
            radius = innerRadius,
        )

        // Subtle coating sheen
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color.White.copy(alpha = 0.25f), Color.Transparent),
                start = Offset(bezel, bezel),
                end = Offset(side * 0.6f, side * 0.6f),
            ),
            radius = innerRadius,
        )

        // Satin anodized aluminum barrel
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color(0xFF3A3A3E), Color(0xFF1C1C1F), Color(0xFF0F0F11)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = radius - bezel / 2f,
            style = Stroke(width = bezel),
        )

        // Seated indicator ring in Film Computer orange
        if (seated) {
            drawCircle(
                color = FcColors.Marker,
                radius = radius - 1f,
                style = Stroke(width = 2.2f),
            )
        }
    }
}

@Composable
fun SpectralCurveCanvas(
    curves: List<List<Double>>,
    colors: List<Color>,
    minY: Double,
    maxY: Double,
    modifier: Modifier = Modifier,
    highlightIndex: Int? = null,
    baselineCurves: List<List<Double>>? = null,
) {
    Canvas(
        modifier = modifier
            .background(Color(0xFF0D0D0F))
    ) {
        val w = size.width
        val h = size.height
        val pad = 8f
        val plotW = (w - pad * 2).coerceAtLeast(1f)
        val plotH = (h - pad * 2).coerceAtLeast(1f)

        // Hairline grid
        for (i in 0..4) {
            val y = pad + plotH * (i / 4f)
            drawLine(FcColors.Rule.copy(alpha = 0.35f), Offset(pad, y), Offset(w - pad, y), strokeWidth = 1f)
        }
        for (i in 0..6) {
            val x = pad + plotW * (i / 6f)
            drawLine(FcColors.Rule.copy(alpha = 0.25f), Offset(x, pad), Offset(x, h - pad), strokeWidth = 1f)
        }

        fun drawSeries(series: List<Double>, color: Color, stroke: Float, alpha: Float) {
            if (series.size < 2) return
            val path = Path()
            val span = (maxY - minY).coerceAtLeast(1e-6)
            for (i in series.indices) {
                val x = pad + plotW * (i.toFloat() / (series.size - 1))
                val normY = ((series[i] - minY) / span).coerceIn(0.0, 1.0)
                val y = pad + plotH * (1f - normY.toFloat())
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, color = color.copy(alpha = alpha), style = Stroke(width = stroke))
        }

        baselineCurves?.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { FcColors.Silver }, stroke = 1.5f, alpha = 0.28f)
        }
        curves.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { FcColors.CurveAmber }, stroke = 2.6f, alpha = 0.95f)
        }

        if (highlightIndex != null && curves.isNotEmpty() && curves[0].size > 1) {
            val n = curves[0].size
            val clamped = highlightIndex.coerceIn(0, n - 1)
            val x = pad + plotW * (clamped.toFloat() / (n - 1))
            drawLine(FcColors.Marker.copy(alpha = 0.7f), Offset(x, pad), Offset(x, h - pad), strokeWidth = 1.5f)
        }
    }
}
