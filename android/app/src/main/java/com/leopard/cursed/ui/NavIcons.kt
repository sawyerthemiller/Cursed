package com.leopard.cursed.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.VectorPainter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import kotlinx.coroutines.launch

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.sin

/**
 * How a tab's icon reacts when its tab is picked, as in Blankie's bar: each tab has its own
 * short move, played once.
 */
enum class NavIconAnimation(val durationMs: Int) {
    /** Chats: the three dots in the bubble hop one after another, as while someone's typing. */
    Typing(TYPING_MS),

    /** Usage: the gauge's needle drops to empty, runs up to full and settles back. */
    Sweep(SWEEP_MS),

    /** Settings: the cog cranks round half a turn. */
    Crank(CRANK_MS)
}

@Composable
fun AnimatedNavIcon(
    icon: ImageVector?,
    animation: NavIconAnimation,
    selected: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    /** Draws the icon smaller (or larger) within its slot, for icons that read too big. */
    iconScale: Float = 1f,
    /** Bumped to play the animation again without a tab change, as when the active tab is re-tapped. */
    replay: Int = 0
) {
    val painter = icon?.let { rememberVectorPainter(it) }
    // Elapsed milliseconds of the current run. Resting at the end means "not animating", so the
    // first frame and every frame after a run finishes draw the icon as normal.
    val clock = remember { Animatable(animation.durationMs.toFloat()) }
    var wasSelected by remember { mutableStateOf(selected) }

    // The run lives in this scope rather than in the effect below: the effect restarts whenever
    // the tab changes, which would cancel a run halfway and leave the icon frozen mid-move.
    // Here it always plays to its resting end.
    val runScope = rememberCoroutineScope()
    val play = {
        runScope.launch {
            clock.snapTo(0f)
            clock.animateTo(
                animation.durationMs.toFloat(),
                tween(animation.durationMs, easing = LinearEasing)
            )
        }
    }
    LaunchedEffect(selected) {
        // Only switching to the tab plays it, not the bar first appearing with it selected.
        val justPicked = selected && !wasSelected
        wasSelected = selected
        if (justPicked) play()
    }
    // A replay restarts from the beginning, even mid-run.
    LaunchedEffect(replay) {
        if (replay > 0) play()
    }

    val drawModifier = if (iconScale == 1f) modifier else modifier.graphicsLayer {
        scaleX = iconScale
        scaleY = iconScale
    }
    Canvas(drawModifier) {
        val t = clock.value
        val unit = size.width / VIEWPORT
        val filter = ColorFilter.tint(tint)
        when (animation) {
            NavIconAnimation.Typing -> {
                painter?.let { drawIcon(it, filter) }
                repeat(3) { dot ->
                    val hop = sin(progress(t, dot * DOT_GAP_MS, DOT_HOP_MS) * PI.toFloat()) * DOT_HOP
                    drawCircle(tint, radius = 1.25f * unit, center = Offset((8f + 4f * dot) * unit, (10.2f - hop) * unit))
                }
            }

            NavIconAnimation.Sweep -> {
                val centre = Offset(12f * unit, 13.5f * unit)
                val line = Stroke(width = 2f * unit, cap = StrokeCap.Round)
                val reach = 8.5f * unit
                drawArc(
                    color = tint,
                    startAngle = GAUGE_EMPTY,
                    sweepAngle = GAUGE_FULL - GAUGE_EMPTY,
                    useCenter = false,
                    topLeft = Offset(centre.x - reach, centre.y - reach),
                    size = Size(reach * 2, reach * 2),
                    style = line
                )
                rotate(needle(t), pivot = centre) {
                    drawLine(tint, centre, Offset(centre.x + 5.2f * unit, centre.y), strokeWidth = 2f * unit, cap = StrokeCap.Round)
                }
                drawCircle(tint, radius = 1.9f * unit, center = centre)
            }

            NavIconAnimation.Crank -> {
                val turn = FastOutSlowInEasing.transform(progress(t, 0f, CRANK_MS.toFloat()))
                rotate(CRANK_DEG * turn) { painter?.let { drawIcon(it, filter) } }
            }
        }
    }
}

/** Where the gauge's needle points [t] milliseconds in: to empty, up to full, then back to rest. */
private fun needle(t: Float): Float {
    val down = FastOutSlowInEasing.transform(progress(t, 0f, 220f))
    val up = FastOutSlowInEasing.transform(progress(t, 220f, 420f))
    val back = FastOutSlowInEasing.transform(progress(t, 640f, 260f))
    return GAUGE_REST + (GAUGE_EMPTY - GAUGE_REST) * down + (GAUGE_FULL - GAUGE_EMPTY) * up + (GAUGE_REST - GAUGE_FULL) * back
}

private fun DrawScope.drawIcon(painter: VectorPainter, filter: ColorFilter, alpha: Float = 1f) {
    with(painter) { draw(size, alpha = alpha, colorFilter = filter) }
}

/** 0 → 1 over [durationMs] starting at [startMs], clamped either side. */
private fun progress(t: Float, startMs: Float, durationMs: Float): Float =
    ((t - startMs) / durationMs).coerceIn(0f, 1f)

private const val VIEWPORT = 24f

/** Material's outlined chat bubble facing the other way, with round inside corners and a solid tail. */
val ChatBubbleIcon: ImageVector by lazy {
    ImageVector.Builder("ChatBubble", 24.dp, 24.dp, VIEWPORT, VIEWPORT).addPath(
        pathData = addPathNodes(
            "M4,2H20C21.1,2 22,2.9 22,4V22L18,18H4C2.9,18 2,17.1 2,16V4C2,2.9 2.9,2 4,2Z" +
                "M6,4C4.9,4 4,4.9 4,6V14C4,15.1 4.9,16 6,16H18C19.1,16 20,15.1 20,14V6C20,4.9 19.1,4 18,4Z"
        ),
        pathFillType = PathFillType.EvenOdd,
        fill = SolidColor(Color.Black)
    ).build()
}

private const val DOT_GAP_MS = 130f
private const val DOT_HOP_MS = 340f
private const val DOT_HOP = 2.6f
private const val TYPING_MS = 600

/** Degrees clockwise from pointing right. */
private const val GAUGE_EMPTY = 150f
private const val GAUGE_FULL = 390f
private const val GAUGE_REST = 310f
private const val SWEEP_MS = 900

private const val CRANK_MS = 600
/** A multiple of the angle between the cog's teeth, so it ends looking as it began. */
private const val CRANK_DEG = 180f
