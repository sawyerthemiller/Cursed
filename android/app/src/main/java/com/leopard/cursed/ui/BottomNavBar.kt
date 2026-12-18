package com.leopard.cursed.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

sealed class BottomNavItem(
    val route: String,
    val title: String,
    /** Null for one drawn entirely by its animation. */
    val icon: ImageVector?,
    /** What the icon does as its tab is picked. */
    val animation: NavIconAnimation,
    /** Some icons fill more of their box than others; this evens them out. */
    val iconScale: Float = 1f
) {
    object Chats : BottomNavItem("chats", "Chats", Icons.Outlined.ChatBubbleOutline, NavIconAnimation.Typing)
    object Usage : BottomNavItem("usage", "Usage", null, NavIconAnimation.Sweep)
    object Settings : BottomNavItem("settings", "Settings", Icons.Default.Settings, NavIconAnimation.Crank)
}

/** Widest the main pill gets; past this its items scroll. */
private const val PILL_MAX_WIDTH_DP = 340
/** Room between the pills and the screen's edges once the bar scrolls. */
private val BAR_EDGE = 12.dp
/** Gap between the main pill and the side pill. */
private val PILL_GAP = 16.dp
/** Space between a pill's edge and its indicator, the same on every side of both pills. */
private val PILL_MARGIN = 7.dp
/** How far an indicator reaches past its item at each side. */
private val INDICATOR_OVERHANG = 4.dp
/** How long the indicator takes to fade between the two pills. */
private const val INDICATOR_FADE_MS = Motion.FADE_MS

/**
 * Blankie's bottom bar: two pills side by side, a wide one for the app's own tabs (here, the
 * chats and the usage) and a small one holding Settings. Within a pill the indicator glides from tab to tab
 * with a little tilt. Moving between the pills it doesn't travel across the gap: it fades out of
 * one and in on the other, and each pill keeps its indicator on the last tab picked there.
 */
@Composable
fun BottomNavBar(currentRoute: String?, onPick: (String) -> Unit, modifier: Modifier = Modifier) {
    val mainItems = remember { listOf(BottomNavItem.Chats, BottomNavItem.Usage) }
    val sideItems = remember { listOf<BottomNavItem>(BottomNavItem.Settings) }

    val inSidePill = sideItems.any { it.route == currentRoute }

    // Read only in draw, so the cross-fade never recomposes the bar.
    val mainIndicatorAlpha = animateFloatAsState(
        targetValue = if (inSidePill) 0f else 1f,
        animationSpec = tween(INDICATOR_FADE_MS),
        label = "mainIndicatorAlpha"
    )
    val sideIndicatorAlpha = animateFloatAsState(
        targetValue = if (inSidePill) 1f else 0f,
        animationSpec = tween(INDICATOR_FADE_MS),
        label = "sideIndicatorAlpha"
    )

    // On a screen too narrow for both pills the whole bar scrolls, rather than squeezing the side
    // pill. Centred while everything fits.
    BoxWithConstraints(modifier = modifier.fillMaxWidth()) {
        val barWidth = maxWidth
        Row(
            modifier = Modifier
                .horizontalScroll(rememberScrollState())
                .widthIn(min = barWidth)
                .padding(start = BAR_EDGE, end = BAR_EDGE, bottom = 22.dp),
            horizontalArrangement = Arrangement.spacedBy(PILL_GAP, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically
        ) {
            val scrollState = rememberScrollState()
            var pillViewport by remember { mutableStateOf(0) }
            FrostedPill(
                modifier = Modifier
                    .widthIn(max = PILL_MAX_WIDTH_DP.dp)
                    .onSizeChanged { pillViewport = it.width },
                contentPadding = PaddingValues(vertical = PILL_MARGIN),
                horizontalArrangement = Arrangement.spacedBy(0.dp)
            ) {
                // The indicator and items live inside the same scrollable container, so the
                // indicator scrolls with the items. The end spacers leave room for the indicator's
                // overhang plus the margin the pill has above and below.
                Box(modifier = Modifier.horizontalScroll(scrollState)) {
                    PillTabs(
                        items = mainItems,
                        currentRoute = currentRoute,
                        indicatorAlpha = mainIndicatorAlpha,
                        onPick = onPick,
                        endSpace = PILL_MARGIN + INDICATOR_OVERHANG,
                        onActiveMoved = { offset, width ->
                            // Keep the last tab picked in view inside the main pill.
                            val viewport = pillViewport.toFloat()
                            val centered = (offset + width / 2f - viewport / 2f).toInt().coerceAtLeast(0)
                            scrollState.animateScrollTo(centered)
                        }
                    )
                }
            }

            FrostedPill(
                // The side pill has no scrolling, so its end room is plain padding.
                contentPadding = PaddingValues(
                    horizontal = PILL_MARGIN + INDICATOR_OVERHANG,
                    vertical = PILL_MARGIN
                ),
                horizontalArrangement = Arrangement.spacedBy(0.dp)
            ) {
                PillTabs(
                    items = sideItems,
                    currentRoute = currentRoute,
                    indicatorAlpha = sideIndicatorAlpha,
                    onPick = onPick
                )
            }
        }
    }
}

/**
 * One pill's row of tabs with its indicator. The indicator sits on the last of [items] that was
 * picked, gliding (with a little tilt) when that changes, and is shown at [indicatorAlpha] so it
 * can fade while the other pill is in use. [onActiveMoved] gets that tab's offset and width.
 */
@Composable
private fun PillTabs(
    items: List<BottomNavItem>,
    currentRoute: String?,
    indicatorAlpha: State<Float>,
    onPick: (String) -> Unit,
    endSpace: Dp = 0.dp,
    onActiveMoved: suspend (offset: Float, width: Float) -> Unit = { _, _ -> }
) {
    val scheme = MaterialTheme.colorScheme
    // The tab this pill's indicator sits on; kept while the other pill is in use.
    var activeRoute by remember { mutableStateOf(items.first().route) }
    val inThisPill = currentRoute != null && items.any { it.route == currentRoute }
    if (inThisPill) activeRoute = currentRoute!!
    val activeIndex = items.indexOfFirst { it.route == activeRoute }.coerceAtLeast(0)

    // Coming back from the other pill, the indicator was hidden while its tab changed, so it
    // jumps there and only fades in rather than gliding across from the old tab.
    val wasInThisPill = remember { booleanArrayOf(inThisPill) }
    val arriving = inThisPill && !wasInThisPill[0]
    SideEffect { wasInThisPill[0] = inThisPill }

    // Position/size of each item within this row.
    val itemOffsets = remember { mutableStateMapOf<String, Float>() }
    val itemWidths = remember { mutableStateMapOf<String, Float>() }
    val itemHeights = remember { mutableStateMapOf<String, Float>() }
    val itemOffsetsY = remember { mutableStateMapOf<String, Float>() }

    // The tilt as the indicator glides between tabs.
    var previousIndex by remember { mutableStateOf(activeIndex) }
    val rotation = remember { Animatable(0f) }
    LaunchedEffect(activeIndex) {
        if (activeIndex != previousIndex) {
            val movingRight = activeIndex > previousIndex
            previousIndex = activeIndex
            if (arriving) return@LaunchedEffect
            rotation.animateTo(if (movingRight) -15f else 15f, tween(durationMillis = 100))
            rotation.animateTo(0f, tween(durationMillis = 200))
        }
    }

    Box {
        Row(horizontalArrangement = Arrangement.spacedBy(0.dp)) {
            if (endSpace > 0.dp) Spacer(modifier = Modifier.width(endSpace))
            items.forEach { item ->
                NavItem(
                    item = item,
                    selected = currentRoute == item.route,
                    onClick = { onPick(item.route) },
                    modifier = Modifier.onGloballyPositioned { coords ->
                        itemOffsets[item.route] = coords.positionInParent().x
                        itemOffsetsY[item.route] = coords.positionInParent().y
                        itemWidths[item.route] = coords.size.width.toFloat()
                        itemHeights[item.route] = coords.size.height.toFloat()
                    }
                )
            }
            if (endSpace > 0.dp) Spacer(modifier = Modifier.width(endSpace))
        }

        val hasLayout by remember { derivedStateOf { (itemWidths[activeRoute] ?: 0f) > 0f } }
        if (hasLayout) {
            val indX = remember { Animatable(0f) }
            val indW = remember { Animatable(0f) }
            val indH = remember { Animatable(0f) }
            val indY = remember { Animatable(0f) }
            val placed = remember { booleanArrayOf(false) }
            val targets = listOf(
                itemOffsets[activeRoute] ?: 0f,
                itemWidths[activeRoute] ?: 0f,
                itemHeights[activeRoute] ?: 0f,
                itemOffsetsY[activeRoute] ?: 0f
            )
            LaunchedEffect(targets) {
                val parts = listOf(indX, indW, indH, indY)
                if (!placed[0] || arriving) {
                    placed[0] = true
                    parts.zip(targets).forEach { (part, target) -> part.snapTo(target) }
                } else {
                    parts.zip(targets).forEach { (part, target) -> launch { part.animateTo(target, tween(300)) } }
                }
            }
            Box(
                modifier = Modifier
                    .offset {
                        IntOffset((indX.value - INDICATOR_OVERHANG.toPx()).roundToInt(), indY.value.roundToInt())
                    }
                    .layout { measurable, _ ->
                        val width = (indW.value + 2 * INDICATOR_OVERHANG.toPx()).roundToInt()
                        val height = indH.value.roundToInt()
                        val placeable = measurable.measure(Constraints.fixed(width, height))
                        // Takes no room of its own: it reaches past its tab on both sides, and
                        // in the one-tab Settings pill that widened the pill on the right.
                        layout(0, 0) { placeable.place(0, 0) }
                    }
                    .graphicsLayer {
                        rotationZ = rotation.value
                        alpha = indicatorAlpha.value
                    }
                    .background(color = scheme.primary.copy(alpha = 0.18f), shape = PillShape)
            )
        }
    }

    LaunchedEffect(activeRoute) {
        onActiveMoved(itemOffsets[activeRoute] ?: 0f, itemWidths[activeRoute] ?: 0f)
    }
}

/** One tab: its animated icon in a tappable, padded box. */
@Composable
private fun NavItem(
    item: BottomNavItem,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val scheme = MaterialTheme.colorScheme
    // Re-tapping the active tab leaves the indicator alone and just plays the icon again.
    var replays by remember { mutableStateOf(0) }
    Box(
        modifier = modifier
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null
            ) { if (selected) replays++ else onClick() }
            .padding(horizontal = 22.dp, vertical = 13.dp),
        contentAlignment = Alignment.Center
    ) {
        AnimatedNavIcon(
            icon = item.icon,
            animation = item.animation,
            selected = selected,
            iconScale = item.iconScale,
            replay = replays,
            tint = if (selected) scheme.primary else scheme.onSurfaceVariant,
            modifier = Modifier
                .size(23.dp)
                .semantics { contentDescription = item.title }
        )
    }
}

/** Blankie's shared timings: the same kind of move takes the same time everywhere. */
object Motion {
    /** Something small fading, either way. */
    const val QUICK_FADE_MS = 150

    /** A panel, backdrop or piece of content fading in. */
    const val FADE_MS = 200

    /** A panel sliding into place, or content moving, expanding or crossfading. */
    const val MOVE_MS = 300
}
