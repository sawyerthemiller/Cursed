package com.leopard.cursed.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.ScrollableDefaults
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollDispatcher
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.Velocity
import kotlinx.coroutines.async
import androidx.compose.foundation.gestures.stopScroll
import kotlinx.coroutines.isActive

/**
 * Lets drags on a part of the page that doesn't scroll by itself (the collapsing header, or the
 * fixed switches under it) scroll the page anyway. A drag goes through the same steps as a drag
 * on the page: the header collapses or opens first, and the rest moves [contentScroll]. Once the
 * header is fully collapsed, dragging down does nothing, so the page can't be pulled back open
 * from here. Drags that a scrolling child already handles never reach this.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Modifier.dragScrollsPage(
    scrollBehavior: TopAppBarScrollBehavior,
    contentScroll: ScrollableState?,
    enabled: Boolean = true
): Modifier {
    // Drags here go up the same nested scroll chain a drag on the page does, so the header (and
    // anything else listening above, like the nav pills' blur) sees every step.
    val dispatcher = androidx.compose.runtime.remember { NestedScrollDispatcher() }
    val passThrough = androidx.compose.runtime.remember { object : NestedScrollConnection {} }
    val collapsed = { scrollBehavior.state.collapsedFraction >= 1f }
    val flingBehavior = ScrollableDefaults.flingBehavior()
    // The fling (and the header's settle after it) from the last drag, stopped when a new one starts.
    val lastFling = androidx.compose.runtime.remember { arrayOfNulls<kotlinx.coroutines.Job>(1) }
    val dragState = rememberDraggableState { dy ->
        if (dy > 0f && collapsed()) return@rememberDraggableState
        val source = NestedScrollSource.UserInput
        val byHeader = dispatcher.dispatchPreScroll(Offset(0f, dy), source).y
        var left = dy - byHeader
        // The page scrolls the other way to the finger: moving up advances it.
        val byPage = contentScroll?.let { -it.dispatchRawDelta(-left) } ?: 0f
        left -= byPage
        dispatcher.dispatchPostScroll(Offset(0f, byHeader + byPage), Offset(0f, left), source)
    }
    return nestedScroll(passThrough, dispatcher).draggable(
        state = dragState,
        orientation = Orientation.Vertical,
        enabled = enabled && contentScroll != null,
        onDragStarted = {
            // A new touch takes over: stop the last fling, including one the page itself started.
            lastFling[0]?.cancel()
            contentScroll?.stopScroll(androidx.compose.foundation.MutatePriority.UserInput)
        },
        onDragStopped = { velocity ->
            if (velocity > 0f && collapsed()) return@draggable
            lastFling[0] = kotlin.coroutines.coroutineContext[kotlinx.coroutines.Job]
            val byHeader = dispatcher.dispatchPreFling(Velocity(0f, velocity)).y
            var left = velocity - byHeader
            contentScroll?.let { page ->
                page.scroll {
                    val pageScope = this
                    // Each step of the fling goes through the header first, then the page, as a
                    // fling on the page itself does. Flinging the page alone left a half-collapsed
                    // header to snap on its own as the fling ran out, which looked like a stagger.
                    // Works in page units: positive advances the page, which collapses the header.
                    val throughHeader = object : androidx.compose.foundation.gestures.ScrollScope {
                        override fun scrollBy(pixels: Float): Float {
                            val source = NestedScrollSource.SideEffect
                            val byHeader = -dispatcher.dispatchPreScroll(Offset(0f, -pixels), source).y
                            val byPage = pageScope.scrollBy(pixels - byHeader)
                            dispatcher.dispatchPostScroll(
                                Offset(0f, -(byHeader + byPage)),
                                Offset(0f, -(pixels - byHeader - byPage)),
                                source
                            )
                            return byHeader + byPage
                        }
                    }
                    // performFling works in page units and returns what it didn't use.
                    left = -with(flingBehavior) { throughHeader.performFling(-left) }
                }
            }
            dispatcher.dispatchPostFling(Velocity(0f, velocity - left), Velocity(0f, left))
        }
    )
}

/**
 * The scroll behaviour for a [OneUiHeader] page: Material's exit-until-collapsed, except that a
 * new touch stops the header's snap animation. Material lets that snap keep running, so dragging
 * while the header was settling fought the finger and then jumped back to where it was heading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun rememberOneUiScrollBehavior(): TopAppBarScrollBehavior {
    val material = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    return androidx.compose.runtime.remember(material) { SettleYieldingScrollBehavior(material) }
}

@OptIn(ExperimentalMaterial3Api::class)
private class SettleYieldingScrollBehavior(
    private val material: TopAppBarScrollBehavior
) : TopAppBarScrollBehavior by material {
    private val inner = material.nestedScrollConnection
    private var settling: kotlinx.coroutines.Job? = null

    override val nestedScrollConnection = object : androidx.compose.ui.input.nestedscroll.NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (source == NestedScrollSource.UserInput) settling?.cancel()
            return inner.onPreScroll(available, source)
        }

        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
            inner.onPostScroll(consumed, available, source)

        override suspend fun onPreFling(available: Velocity): Velocity = inner.onPreFling(available)

        // The settle runs as its own job so a touch can cancel it; the header then stays
        // wherever the snap had got to and the new drag carries on from there.
        override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity =
            kotlinx.coroutines.coroutineScope {
                val job = async { inner.onPostFling(consumed, available) }
                settling = job
                try {
                    job.await()
                } catch (e: kotlinx.coroutines.CancellationException) {
                    if (!isActive) throw e
                    Velocity.Zero
                } finally {
                    if (settling === job) settling = null
                }
            }
    }
}

/**
 * The large title header that collapses as its page scrolls.
 *
 * Dragging on the header itself scrolls too, when [contentScroll] (the page's scroll state) is
 * given: the drag goes through the same steps as a drag on the page, so the header collapses or
 * opens first and the rest moves the page. Once fully collapsed, dragging down on it does
 * nothing, so the page can't be pulled back open from the header. [dragEnabled] switches this off.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OneUiHeader(
    title: String,
    scrollBehavior: TopAppBarScrollBehavior,
    modifier: Modifier = Modifier,
    contentScroll: ScrollableState? = null,
    dragEnabled: Boolean = true,
    navigationIcon: (@Composable RowScope.() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {}
) {
    val maxHeight = 250.dp
    val minHeight = 64.dp
    
    val density = LocalDensity.current
    val heightOffsetLimitPx = with(density) { (minHeight - maxHeight).toPx() }
    
    // Set the limit so the scroll behavior knows how far it can collapse
    if (scrollBehavior.state.heightOffsetLimit != heightOffsetLimitPx) {
        scrollBehavior.state.heightOffsetLimit = heightOffsetLimitPx
    }

    val fraction = scrollBehavior.state.collapsedFraction
    val currentHeight = maxHeight - (maxHeight - minHeight) * fraction

    // Only the bottom corners round off, so the collapsed bar reads as a panel hanging from
    // the top edge of the screen rather than a floating card.
    val cornerRadius = OneUiHeaderCorner * fraction

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .height(currentHeight)
            .dragScrollsPage(scrollBehavior, contentScroll, dragEnabled),
        shape = RoundedCornerShape(bottomStart = cornerRadius, bottomEnd = cornerRadius),
        color = lerp(
            MaterialTheme.colorScheme.background,
            MaterialTheme.colorScheme.surfaceVariant,
            fraction * 0.5f
        ),
        shadowElevation = 6.dp * fraction
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            // Collapsed, the lighter bar would start abruptly at the top of the screen; the
            // page's own background fades into it from the top instead.
            val background = MaterialTheme.colorScheme.background
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(COLLAPSED_TOP_FADE)
                    .graphicsLayer { alpha = fraction }
                    .background(
                        androidx.compose.ui.graphics.Brush.verticalGradient(
                            listOf(background, background.copy(alpha = 0f))
                        )
                    )
            )
            // Centered Title
            Text(
                text = title,
                style = MaterialTheme.typography.displaySmall,
                fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
                textAlign = TextAlign.Center,
                // A chat's name can take two lines, which the collapsed bar is only tall
                // enough for once they're scaled down.
                maxLines = 2,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 16.dp)
                    .wrapContentHeight(unbounded = true)
                    .graphicsLayer {
                        val scale = 1f - (0.4f * fraction)
                        scaleX = scale
                        scaleY = scale
                    }
            )

            // A way back (top left), on pages opened from another.
            if (navigationIcon != null) {
                Row(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .height(minHeight)
                        .padding(start = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    content = navigationIcon
                )
            }

            // Actions (Icons on top right)
            Row(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .height(minHeight)
                    .padding(end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                content = actions
            )
        }
    }
}

/** The radius of the collapsed header's bottom corners. */
val OneUiHeaderCorner = 28.dp

/**
 * For scrolling content that sits right under a [OneUiHeader]. Outside the curve of its rounded
 * bottom corners the collapsed header is see-through, so what scrolls up has to carry on behind
 * it there; stopping level with the header's bottom edge cut rows off in a straight line under
 * each corner. This stretches the content up behind the header by the corners' height. Give the
 * scrolling content [OneUiHeaderCorner] of top padding inside, so it rests where it did.
 *
 * Not for content with a fixed row between it and the header (a master switch): it would
 * scroll behind that row instead.
 */
fun Modifier.scrollsUnderOneUiHeader(): Modifier =
    layout { measurable, constraints ->
        val overlap = OneUiHeaderCorner.roundToPx()
        val placeable = measurable.measure(
            androidx.compose.ui.unit.Constraints(
                minWidth = constraints.minWidth,
                maxWidth = constraints.maxWidth,
                minHeight = constraints.minHeight + overlap,
                maxHeight = if (constraints.hasBoundedHeight) constraints.maxHeight + overlap else constraints.maxHeight
            )
        )
        layout(placeable.width, (placeable.height - overlap).coerceAtLeast(0)) {
            placeable.place(0, -overlap)
        }
    }

/** How far down the collapsed header the page's background fades into the bar. */
private val COLLAPSED_TOP_FADE = 40.dp
