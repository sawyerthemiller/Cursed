package com.leopard.cursed.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.dp

/**
 * Stretches a divider across the whole screen from inside a centred (evenly padded) settings
 * column, so it runs edge to edge while the content beside it stays where it is.
 */
@Composable
fun Modifier.fullBleed(): Modifier {
    val screenWidth = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp.dp
    return layout { measurable, constraints ->
        val full = screenWidth.roundToPx()
        val placeable = measurable.measure(constraints.copy(minWidth = full, maxWidth = full))
        layout(constraints.maxWidth, placeable.height) {
            // The column is centred, so the screen's left edge is half the spare width away.
            placeable.place(-(full - constraints.maxWidth) / 2, 0)
        }
    }
}

/** A full-bleed divider between sections of a settings page, with a little room either side. */
@Composable
fun SectionDivider() {
    Spacer(modifier = Modifier.height(SECTION_DIVIDER_GAP))
    HorizontalDivider(modifier = Modifier.fullBleed())
    Spacer(modifier = Modifier.height(SECTION_DIVIDER_GAP))
}

private val SECTION_DIVIDER_GAP = 8.dp
