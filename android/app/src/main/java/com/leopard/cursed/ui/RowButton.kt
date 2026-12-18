package com.leopard.cursed.ui

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp

/**
 * The phone app's inline row button (its Call button): a 36 dp pill with an 18 dp icon and the
 * word in sentence case, filled for the row's main action and tonal for another.
 */
@Composable
fun RowButton(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    filled: Boolean = true,
    enabled: Boolean = true
) {
    val padding = PaddingValues(start = 12.dp, end = 14.dp)
    val content: @Composable RowScope.() -> Unit = {
        Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text(label, style = MaterialTheme.typography.labelLarge)
    }
    if (filled) {
        Button(onClick = onClick, enabled = enabled, contentPadding = padding, modifier = modifier.height(36.dp), content = content)
    } else {
        FilledTonalButton(onClick = onClick, enabled = enabled, contentPadding = padding, modifier = modifier.height(36.dp), content = content)
    }
}
