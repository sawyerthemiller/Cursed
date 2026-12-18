package com.leopard.cursed.ui

import android.text.format.DateUtils
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leopard.cursed.Chat
import com.leopard.cursed.Link
import com.leopard.cursed.Mac
import com.leopard.cursed.Reply
import com.leopard.cursed.subagentsOf

private enum class Tab { Replies, Subagents }

/** A line of the list: a piece of a reply, or the gap before one. */
private sealed interface Entry {
    val key: String
    data class Start(override val key: String, val at: Long?, val first: Boolean) : Entry
    data class Piece(override val key: String, val block: Block) : Entry
}

/** Cuts replies into list entries, only redoing the ones whose words have changed. */
private class Cutter {
    private val done = HashMap<Int, Pair<String, List<Entry>>>()
    fun entries(replies: List<Reply>): List<Entry> = replies.flatMapIndexed { at, reply ->
        val known = done[at]
        if (known != null && known.first == reply.text) known.second else {
            val made = if (reply.text.isBlank()) emptyList() else
                listOf(Entry.Start("$at", reply.at, at == 0)) + blocks(reply.text).mapIndexed { n, block -> Entry.Piece("$at-$n", block) }
            done[at] = reply.text to made
            made
        }
    }
}

/**
 * One chat's replies. It opens on the latest, and keeps up with Claude while it's at the end;
 * scrolling back stops that until the end is in view again. Its subagents have a tab of their own,
 * once there are any.
 */
@Composable
fun ChatScreen(id: String, onOpen: (Chat) -> Unit, onBack: () -> Unit) {
    val chats by Mac.chats.collectAsStateWithLifecycle()
    val link by Mac.link.collectAsStateWithLifecycle()
    val found = chats.find { it.id == id }
    // The Mac only keeps the latest chats, and forgets them all when Cursed closes.
    var shown by remember { mutableStateOf(found) }
    if (found != null) shown = found
    val chat = shown
    if (chat == null) LaunchedEffect(Unit) { onBack() } else Reading(chat, chats.subagentsOf(id), link, onOpen, onBack)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Reading(chat: Chat, subagents: List<Chat>, link: Link, onOpen: (Chat) -> Unit, onBack: () -> Unit) {
    var picked by rememberSaveable { mutableStateOf(Tab.Replies) }
    val tab = if (subagents.isEmpty()) Tab.Replies else picked
    val helpers = rememberLazyListState()
    val cutter = remember { Cutter() }
    val entries = remember(chat.replies) { cutter.entries(chat.replies) }
    val writing = chat.busy && link == Link.On

    // The model comes first in the list, so every entry is one further down.
    val opening = remember { entries.indexOfLast { it is Entry.Start } + 1 }
    val list = rememberLazyListState(initialFirstVisibleItemIndex = if (opening > 1) opening else 0)
    val scrollBehavior = rememberOneUiScrollBehavior()
    val density = LocalDensity.current
    remember {
        // Opening partway down, the header starts out as it would be there.
        if (opening > 1 || writing) {
            scrollBehavior.state.heightOffsetLimit = with(density) { (64.dp - 250.dp).toPx() }
            scrollBehavior.state.heightOffset = scrollBehavior.state.heightOffsetLimit
        }
    }

    var following by remember { mutableStateOf(writing) }
    LaunchedEffect(list) {
        list.interactionSource.interactions.collect { if (it is DragInteraction.Start) following = false }
    }
    LaunchedEffect(list) {
        snapshotFlow { !list.canScrollForward && !list.isScrollInProgress }.collect { if (it) following = true }
    }
    LaunchedEffect(chat.replies, writing, tab) {
        if (following && tab == Tab.Replies) list.scrollToItem(entries.size + 1, Int.MAX_VALUE / 2)
    }

    // Nothing needs touching while reading along, so the screen would otherwise go off.
    val view = LocalView.current
    DisposableEffect(writing) {
        view.keepScreenOn = writing
        onDispose { view.keepScreenOn = false }
    }

    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Scaffold(
            modifier = Modifier.windowInsetsPadding(WindowInsets.systemBars).nestedScroll(scrollBehavior.nestedScrollConnection),
            contentWindowInsets = WindowInsets(0, 0, 0, 0),
            topBar = {
                Column {
                    OneUiHeader(
                        title = chat.title,
                        scrollBehavior = scrollBehavior,
                        contentScroll = if (tab == Tab.Replies) list else helpers,
                        navigationIcon = {
                            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                        }
                    )
                    if (subagents.isNotEmpty()) {
                        PillSelector(
                            options = Tab.entries,
                            selected = tab,
                            label = { if (it == Tab.Replies) "Replies" else "Subagents (${subagents.size})" },
                            onSelect = { picked = it },
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)
                        )
                    }
                }
            }
        ) { padding ->
            // With the tabs between it and the header, the page stops at them instead.
            val page = Modifier.padding(padding).fillMaxSize().let { if (subagents.isEmpty()) it.scrollsUnderOneUiHeader() else it }
            val room = PaddingValues(
                start = 16.dp, end = 16.dp, bottom = 32.dp,
                top = if (subagents.isEmpty()) 8.dp + OneUiHeaderCorner else 4.dp
            )
            if (tab == Tab.Subagents) {
                val now by rememberNow()
                LazyColumn(state = helpers, modifier = page, contentPadding = room) {
                    itemsIndexed(subagents, key = { _, it -> it.id }) { at, subagent ->
                        Column {
                            if (at > 0) HorizontalDivider(modifier = Modifier.fullBleed())
                            ChatRow(subagent, live = link == Link.On, now) { onOpen(subagent) }
                        }
                    }
                }
                return@Scaffold
            }
            LazyColumn(
                state = list,
                modifier = page,
                contentPadding = room
            ) {
                item(key = "model") {
                    Text(chat.model, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                items(entries, key = { it.key }, contentType = { if (it is Entry.Piece) it.block::class else Entry.Start::class }) { entry ->
                    when (entry) {
                        is Entry.Start -> ReplyStart(entry)
                        is Entry.Piece -> BlockView(entry.block)
                    }
                }
                item(key = "end") { Ending(chat, link, writing) }
            }
        }
    }
}

@Composable
private fun ReplyStart(entry: Entry.Start) {
    val context = LocalContext.current
    Column {
        HorizontalDivider(modifier = Modifier.padding(top = if (entry.first) 12.dp else 20.dp, bottom = 8.dp).fullBleed())
        if (entry.at != null) {
            Text(
                text = DateUtils.formatDateTime(context, entry.at, DateUtils.FORMAT_SHOW_TIME),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

/** Whether there's more to come. */
@Composable
private fun Ending(chat: Chat, link: Link, writing: Boolean) {
    when {
        writing -> Row(modifier = Modifier.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
            Spacer(modifier = Modifier.width(12.dp))
            Text("Claude is working…", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        link != Link.On && link != Link.Connecting ->
            ScreenTip("Your Mac isn't connected, so there may be more.", icon = Icons.Filled.Warning)
        chat.problem != null -> ScreenTip(chat.problem, icon = Icons.Filled.Warning)
        else -> Spacer(modifier = Modifier.size(1.dp))
    }
}
