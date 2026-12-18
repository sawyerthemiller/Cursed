package com.leopard.cursed.ui

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** A [PillSelector]'s colours where the app's theme doesn't reach, as in the overlays. */
class PillColors(val track: Color, val trackText: Color, val thumb: Color, val thumbText: Color)

/**
 * A few choices in one rounded pill, side by side and equally wide. The chosen one sits in a
 * rounded thumb that slides across to whatever's tapped. Coloured like [ChipSelector]: the track
 * in the chips' unselected fill, the thumb in the accent colour, unless given [colors].
 */
@Composable
fun <T> PillSelector(
    options: List<T>,
    selected: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    colors: PillColors? = null
) {
    val scheme = MaterialTheme.colorScheme
    val track = colors?.track ?: scheme.outline
    val trackText = colors?.trackText ?: if (contrast(track, scheme.surface) >= contrast(track, scheme.onSurface)) scheme.surface else scheme.onSurface
    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(PILL_HEIGHT)
            .clip(CircleShape)
            .background(track)
            .padding(PILL_INSET)
    ) {
        val slot = maxWidth / options.size.coerceAtLeast(1)
        val thumbX by animateDpAsState(
            targetValue = slot * options.indexOf(selected).coerceAtLeast(0),
            animationSpec = tween(Motion.MOVE_MS),
            label = "pillThumb"
        )
        Box(
            modifier = Modifier
                .offset(x = thumbX)
                .width(slot)
                .fillMaxHeight()
                .clip(CircleShape)
                .background(colors?.thumb ?: scheme.primary)
        )
        Row(modifier = Modifier.fillMaxSize()) {
            options.forEach { option ->
                val chosen = option == selected
                Box(
                    modifier = Modifier
                        .width(slot)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .selectable(
                            selected = chosen,
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            role = Role.RadioButton,
                            onClick = { onSelect(option) }
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = label(option),
                        color = if (chosen) colors?.thumbText ?: scheme.onPrimary else trackText,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (chosen) FontWeight.Bold else FontWeight.Normal,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

private fun contrast(a: Color, b: Color): Float {
    val x = a.luminance() + 0.05f
    val y = b.luminance() + 0.05f
    return maxOf(x, y) / minOf(x, y)
}

private val PILL_HEIGHT = 36.dp
/** The track showing round the thumb. */
private val PILL_INSET = 3.dp
