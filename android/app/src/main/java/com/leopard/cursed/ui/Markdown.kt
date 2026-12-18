package com.leopard.cursed.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

/** The parts of Markdown that Claude writes with. */
sealed interface Block {
    data class Words(val text: String) : Block
    data class Heading(val level: Int, val text: String) : Block
    data class Item(val mark: String, val depth: Int, val text: String) : Block
    data class Quote(val text: String) : Block
    data class Code(val text: String) : Block
    data class Table(val head: List<String>, val rows: List<List<String>>) : Block
    data object Rule : Block
}

private val HEADING = Regex("^ {0,3}(#{1,6})\\s+(.+?)\\s*#*$")
private val ITEM = Regex("^(\\s*)([-*+]|\\d{1,3}[.)])\\s+(.*)$")
private val FENCE = Regex("^\\s*(`{3,}|~{3,}).*$")
private val RULE = Regex("^ {0,3}([-*_])(\\s*\\1){2,}\\s*$")
private val TABLE_RULE = Regex("^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?\\s*$")
private val PIPE = Regex("(?<!\\\\)\\|")

/** Cuts a reply into blocks. A reply still being written may stop anywhere, mid-table included. */
fun blocks(text: String): List<Block> {
    val out = mutableListOf<Block>()
    val words = mutableListOf<String>()
    fun flush() {
        if (words.isNotEmpty()) out += Block.Words(words.joinToString("\n"))
        words.clear()
    }
    fun cells(line: String) = line.trim().removePrefix("|").removeSuffix("|").split(PIPE).map { it.trim().replace("\\|", "|") }

    val lines = text.lines()
    var at = 0
    while (at < lines.size) {
        val line = lines[at++]
        val fence = FENCE.find(line)
        val heading = HEADING.find(line)
        val item = ITEM.find(line)
        when {
            fence != null -> {
                flush()
                val mark = fence.groupValues[1]
                val indent = line.length - line.trimStart().length
                val code = mutableListOf<String>()
                while (at < lines.size) {
                    val next = lines[at++]
                    if (next.trim().startsWith(mark) && next.trim().all { it == mark[0] }) break
                    code += if (next.take(indent).isBlank()) next.drop(indent) else next
                }
                out += Block.Code(code.joinToString("\n"))
            }
            line.isBlank() -> flush()
            RULE.matches(line) -> { flush(); out += Block.Rule }
            heading != null -> { flush(); out += Block.Heading(heading.groupValues[1].length, heading.groupValues[2]) }
            '|' in line && at < lines.size && '|' in lines[at] && TABLE_RULE.matches(lines[at]) -> {
                flush()
                at++
                val rows = mutableListOf<List<String>>()
                while (at < lines.size && '|' in lines[at]) rows += cells(lines[at++])
                out += Block.Table(cells(line), rows)
            }
            item != null -> {
                flush()
                val (indent, mark, body) = item.destructured
                out += Block.Item(if (mark[0].isDigit()) mark else "•", (indent.replace("\t", "    ").length / 2).coerceAtMost(4), body)
            }
            line.trimStart().startsWith(">") -> {
                flush()
                val quoted = line.trimStart().removePrefix(">").trim()
                val last = out.lastOrNull()
                val joins = last is Block.Quote && lines.getOrNull(at - 2)?.trimStart()?.startsWith(">") == true
                if (joins) out[out.size - 1] = Block.Quote((last as Block.Quote).text + "\n" + quoted) else out += Block.Quote(quoted)
            }
            // An indented line right under a list item belongs to it.
            words.isEmpty() && line.startsWith("  ") && out.lastOrNull() is Block.Item && lines.getOrNull(at - 2)?.isBlank() == false -> {
                val last = out.last() as Block.Item
                out[out.size - 1] = last.copy(text = last.text + "\n" + line.trim())
            }
            else -> words += line.trimEnd()
        }
    }
    flush()
    return out
}

private val INLINE = Regex(
    "(`+)(.+?)\\1|\\*\\*(.+?)\\*\\*|(?<!\\w)__(.+?)__(?!\\w)|~~(.+?)~~|\\*(?=\\S)(.+?)(?<=\\S)\\*|(?<!\\w)_(?=\\S)(.+?)(?<=\\S)_(?!\\w)|\\[([^\\]]+)]\\(([^)\\s]+)\\)",
    RegexOption.DOT_MATCHES_ALL
)

/** Bold, italics, code and links within a line. */
private fun inline(text: String, code: SpanStyle, link: SpanStyle): AnnotatedString = buildAnnotatedString {
    var from = 0
    for (match in INLINE.findAll(text)) {
        append(text.substring(from, match.range.first))
        from = match.range.last + 1
        val g = match.groups
        fun inner(at: Int) = g[at]?.value
        when {
            inner(2) != null -> withStyle(code) { append(inner(2)!!) }
            inner(3) != null || inner(4) != null ->
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(inline(inner(3) ?: inner(4)!!, code, link)) }
            inner(5) != null -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { append(inline(inner(5)!!, code, link)) }
            inner(6) != null || inner(7) != null ->
                withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(inline(inner(6) ?: inner(7)!!, code, link)) }
            else -> {
                val name = inner(8)!!
                val url = inner(9)!!
                // Links to files on the Mac lead nowhere from here, so those are only words.
                if (url.startsWith("https://") || url.startsWith("http://")) {
                    withLink(LinkAnnotation.Url(url)) { withStyle(link) { append(name) } }
                } else {
                    withStyle(code) { append(name.trim('`')) }
                }
            }
        }
    }
    append(text.substring(from))
}

@Composable
private fun rememberInline(text: String): AnnotatedString {
    val (code, link) = inlineStyles()
    return remember(text, code, link) { inline(text, code, link) }
}

@Composable
private fun inlineStyles(): Pair<SpanStyle, SpanStyle> {
    val scheme = MaterialTheme.colorScheme
    return SpanStyle(fontFamily = FontFamily.Monospace, background = scheme.surfaceVariant) to
        SpanStyle(color = scheme.primary, textDecoration = TextDecoration.Underline)
}

@Composable
fun BlockView(block: Block, modifier: Modifier = Modifier) {
    val type = MaterialTheme.typography
    val scheme = MaterialTheme.colorScheme
    when (block) {
        is Block.Words -> Text(rememberInline(block.text), style = type.bodyLarge, modifier = modifier.padding(vertical = 6.dp))
        is Block.Heading -> Text(
            text = rememberInline(block.text),
            style = when (block.level) { 1 -> type.headlineSmall; 2 -> type.titleLarge; else -> type.titleMedium },
            fontWeight = FontWeight.Bold,
            modifier = modifier.padding(top = 14.dp, bottom = 4.dp)
        )
        is Block.Item -> Row(modifier = modifier.padding(start = (4 + 16 * block.depth).dp, top = 3.dp, bottom = 3.dp)) {
            Text(block.mark, style = type.bodyLarge, color = scheme.primary, modifier = Modifier.widthIn(min = 22.dp).padding(end = 6.dp))
            Text(rememberInline(block.text), style = type.bodyLarge, modifier = Modifier.weight(1f))
        }
        is Block.Quote -> Text(
            text = rememberInline(block.text),
            style = type.bodyLarge,
            fontStyle = FontStyle.Italic,
            color = scheme.onSurfaceVariant,
            modifier = modifier.padding(start = 16.dp, top = 6.dp, bottom = 6.dp)
        )
        is Block.Code -> Text(
            text = block.text,
            style = type.bodySmall,
            fontFamily = FontFamily.Monospace,
            color = scheme.onSurfaceVariant,
            softWrap = false,
            modifier = modifier
                .padding(vertical = 8.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(scheme.surfaceVariant.copy(alpha = 0.5f))
                .horizontalScroll(rememberScrollState())
                .padding(14.dp)
        )
        is Block.Table -> {
            val (code, link) = inlineStyles()
            val head = remember(block, code, link) { block.head.map { inline(it, code, link) } }
            val rows = remember(block, code, link) { block.rows.map { row -> row.map { inline(it, code, link) } } }
            LeopardTable(head, rows, modifier.padding(vertical = 8.dp))
        }
        Block.Rule -> HorizontalDivider(modifier = modifier.padding(vertical = 12.dp), color = Color(0x33888888))
    }
}
