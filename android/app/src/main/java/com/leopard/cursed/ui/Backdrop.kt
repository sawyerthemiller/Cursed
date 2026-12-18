package com.leopard.cursed.ui

import android.os.Build
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp

/**
 * The page content behind the frosted pills, for real backdrop blur. The content records its
 * drawing into [layer] once a frame (a list of draw commands, not pixels) and draws it as usual;
 * each pill then draws the same recording again, shifted to its own position, clipped to its
 * shape and blurred on the GPU. Only exists on Android 12+, where RenderEffect blur is available.
 *
 * A pill must never sit inside the content it blurs, or it would be drawing itself.
 */
@Stable
class Backdrop internal constructor(internal val layer: GraphicsLayer) {
    /** Where the recorded content sits in the window. */
    internal var origin by mutableStateOf(Offset.Zero)

    /**
     * Bumped on every scroll in the content. Scrolling only moves layers inside the recording,
     * which the screen picks up but a pill's blur doesn't: it kept showing the previous frame
     * now and then, a flicker most visible when scrolling slowly. Pills read this as they draw,
     * so each scroll step redraws their blur in the same frame.
     */
    internal var scrolls by mutableIntStateOf(0)

    internal val scrollWatcher = object : NestedScrollConnection {
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (consumed != Offset.Zero) scrolls++
            return Offset.Zero
        }
    }
}

/** The backdrop pills below this point blur, or null to keep their plain translucent look. */
val LocalBackdrop = staticCompositionLocalOf<Backdrop?> { null }

/** A backdrop to record content into, or null below Android 12. */
@Composable
fun rememberBackdrop(): Backdrop? {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
    val layer = rememberGraphicsLayer()
    return remember(layer) { Backdrop(layer) }
}

/** Records this content into [backdrop] while still drawing it normally. */
fun Modifier.backdropSource(backdrop: Backdrop?): Modifier =
    if (backdrop == null) {
        this
    } else {
        this
            .nestedScroll(backdrop.scrollWatcher)
            .onGloballyPositioned { backdrop.origin = it.positionInRoot() }
            .drawWithContent {
                backdrop.layer.record { this@drawWithContent.drawContent() }
                drawLayer(backdrop.layer)
            }
    }

/** How strongly frosted surfaces blur what's behind them. */
private val BLUR_RADIUS = 10.dp
/**
 * How far past the surface the blur reads, so its edges blend with the real content around it.
 * Twice the radius covers the blur's reach; more would only enlarge the offscreen it renders.
 */
private val BLUR_MARGIN = BLUR_RADIUS * 2
/**
 * The first, full-size softening pass, in pixels: the most Skia blurs without shrinking the
 * content (a sigma of 4, which is a radius of about 6).
 */
private const val PREFILTER_RADIUS_PX = 6f

/**
 * [backdrop]'s content as it sits behind this spot, blurred and clipped to [shape]: the glass
 * under a frosted surface. Draw the surface's own tint and content on top. [base] is the opaque
 * colour behind the recorded content (the page or panel background), since content without its
 * own background records as see-through and would let the sharp original show through.
 */
@Composable
fun BackdropBlur(backdrop: Backdrop, shape: Shape, base: Color, modifier: Modifier = Modifier) {
    // Where the blurred area sits, to line the recording up with what's really behind it.
    var origin by remember { mutableStateOf(Offset.Zero) }
    Box(modifier = modifier.clip(shape)) {
        Box(
            modifier = Modifier
                // Blur a margin past the surface so its edges sample the real content around
                // it; blurring only its own area smears the edge pixels outward, which flickers
                // as content scrolls past. Clipped back by the box above.
                .layout { measurable, constraints ->
                    val margin = BLUR_MARGIN.roundToPx()
                    val placeable = measurable.measure(
                        Constraints.fixed(constraints.maxWidth + 2 * margin, constraints.maxHeight + 2 * margin)
                    )
                    layout(constraints.maxWidth, constraints.maxHeight) { placeable.place(-margin, -margin) }
                }
                .onGloballyPositioned { origin = it.positionInRoot() }
                .graphicsLayer {
                    // Two passes. A big blur is rendered at a fraction of full size (Skia shrinks
                    // the content 4x for this one), so thin, sharp content like text and slider
                    // lines shimmers against that coarse grid as it scrolls a pixel at a time,
                    // most visibly when scrolling slowly. A small blur first, at full size,
                    // softens it so the shrunk copy has nothing sharp left to shimmer on. The
                    // look is the same: the small pass barely adds to the big one.
                    val big = android.graphics.RenderEffect.createBlurEffect(
                        BLUR_RADIUS.toPx(), BLUR_RADIUS.toPx(), android.graphics.Shader.TileMode.CLAMP
                    )
                    val prefilter = android.graphics.RenderEffect.createBlurEffect(
                        PREFILTER_RADIUS_PX, PREFILTER_RADIUS_PX, android.graphics.Shader.TileMode.CLAMP
                    )
                    renderEffect = android.graphics.RenderEffect.createChainEffect(big, prefilter)
                        .asComposeRenderEffect()
                }
                .drawBehind {
                    // Read so every scroll step redraws this blur (see Backdrop.scrolls).
                    backdrop.scrolls
                    drawRect(base)
                    val shift = backdrop.origin - origin
                    translate(shift.x, shift.y) { drawLayer(backdrop.layer) }
                }
        )
    }
}
