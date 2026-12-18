package com.leopard.cursed.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * The Leopard table, as in Bandit and Appdate, here with any number of columns: a 12dp rounded
 * outline, a small bold head, then the rows with a hairline between. With [valuesAtEnd], every
 * column but the first lines up on the right, as the two-column one does.
 */
@Composable
fun LeopardTable(
    head: List<AnnotatedString>,
    rows: List<List<AnnotatedString>>,
    modifier: Modifier = Modifier,
    valuesAtEnd: Boolean = false
) {
    Column(modifier = modifier.fillMaxWidth().border(1.dp, TableLine, RoundedCornerShape(12.dp))) {
        TableRow(head, head.size, head = true, valuesAtEnd)
        rows.forEach { row ->
            Box(modifier = Modifier.fillMaxWidth().height(1.dp).background(TableLine))
            TableRow(row, head.size, head = false, valuesAtEnd)
        }
    }
}

@Composable
private fun TableRow(cells: List<AnnotatedString>, columns: Int, head: Boolean, valuesAtEnd: Boolean) {
    // Three or more columns share the width of a phone, so their words are a little smaller.
    val size = if (head) 13.sp else if (columns > 2 && !valuesAtEnd) 14.sp else 16.sp
    val weight = if (head) FontWeight.Bold else FontWeight.Normal
    val color = LocalContentColor.current.copy(alpha = if (head) 0.7f else 1f)
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        repeat(columns) { at ->
            Text(
                text = cells.getOrElse(at) { AnnotatedString("") },
                fontSize = size,
                fontWeight = weight,
                color = color,
                textAlign = if (valuesAtEnd && at > 0) TextAlign.End else TextAlign.Start,
                modifier = Modifier.weight(if (valuesAtEnd && columns > 2 && at == 0) 1.6f else 1f)
            )
        }
    }
}

/** The outline and the lines between rows: a faint grey that sits on light and dark alike. */
private val TableLine = Color(0x33888888)
