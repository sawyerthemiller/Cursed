package com.leopard.cursed.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

val PillShape = RoundedCornerShape(percent = 50)

/**
 * The base tint over a blurred backdrop. With the row's own tint on top, about 60% of what's
 * behind is covered, so the blur shows; without blur it's 0.72, covering about 84%.
 */
private const val BLURRED_TINT_ALPHA = 0.31f

/**
 * The floating translucent bar used for both navigation and contextual actions. Page content
 * stays visible through it: blurred when a [LocalBackdrop] is provided (Android 12+), otherwise
 * just behind a heavier tint.
 */
@Composable
fun FrostedPill(
    modifier: Modifier = Modifier,
    horizontalArrangement: Arrangement.Horizontal = Arrangement.spacedBy(6.dp),
    contentPadding: PaddingValues = PaddingValues(horizontal = 10.dp, vertical = 7.dp),
    content: @Composable RowScope.() -> Unit
) {
    FrostedGlass(PillShape, modifier) { face ->
        Row(
            modifier = face.padding(contentPadding),
            horizontalArrangement = horizontalArrangement,
            verticalAlignment = Alignment.CenterVertically,
            content = content
        )
    }
}

val PanelShape = RoundedCornerShape(24.dp)

/** The pill's glass as a rounded panel, for a popup that floats over the page the same way. */
@Composable
fun FrostedPanel(
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(horizontal = 20.dp, vertical = 16.dp),
    content: @Composable ColumnScope.() -> Unit
) {
    FrostedGlass(PanelShape, modifier) { face ->
        // Text on the glass reads as it would on the app's own surface, light or dark.
        CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurface) {
            Column(modifier = face.padding(contentPadding), content = content)
        }
    }
}

/**
 * The frosted look in [shape]: the blurred backdrop and a tint behind, and [face], the
 * modifier for the content's own layer, carrying the sheen and the fine edge.
 */
@Composable
private fun FrostedGlass(shape: Shape, modifier: Modifier, content: @Composable (face: Modifier) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val backdrop = LocalBackdrop.current
    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        if (backdrop != null) {
            BackdropBlur(backdrop, shape, base = scheme.background, modifier = Modifier.matchParentSize())
        }
        Box(
            modifier = Modifier
                .matchParentSize()
                .background(
                    scheme.surface.copy(alpha = if (backdrop != null) BLURRED_TINT_ALPHA else 0.72f),
                    shape
                )
        )
        content(
            Modifier
                .clip(shape)
                .background(scheme.surface.copy(alpha = 0.42f), shape)
                .background(
                    brush = Brush.verticalGradient(
                        listOf(Color.White.copy(alpha = 0.16f), Color.Transparent)
                    ),
                    shape = shape
                )
                .border(1.dp, scheme.onSurface.copy(alpha = 0.10f), shape)
        )
    }
}

/** A text action sized to match the icon slots in the navigation pill. */
@Composable
fun PillAction(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    color: Color = MaterialTheme.colorScheme.onSurface
) {
    Box(
        modifier = modifier
            .clip(PillShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClick
            )
            .padding(horizontal = 26.dp, vertical = 14.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = color
        )
    }
}
