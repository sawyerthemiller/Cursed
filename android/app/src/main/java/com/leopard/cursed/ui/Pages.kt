package com.leopard.cursed.ui

import android.text.format.DateUtils
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.leopard.cursed.Chat
import com.leopard.cursed.Link
import com.leopard.cursed.Mac
import com.leopard.cursed.main
import com.leopard.cursed.subagentsOf
import kotlinx.coroutines.delay

/** Claude's chats in Cursor, the latest first. */
@Composable
fun ChatsScreen(onOpen: (Chat) -> Unit, onSettings: () -> Unit) {
    val chats by Mac.chats.collectAsStateWithLifecycle()
    val link by Mac.link.collectAsStateWithLifecycle()
    val now by rememberNow()
    Page("Chats") {
        LinkNote(link, quiet = chats.isNotEmpty(), onSettings)
        if (chats.isEmpty() && link == Link.On) {
            ScreenTip("Ask one of Cursed's models something in Cursor, and Claude's reply shows up here as it's written.", icon = Icons.Filled.Info)
        }
        chats.main().forEachIndexed { at, chat ->
            if (at > 0) HorizontalDivider(modifier = Modifier.fullBleed())
            ChatRow(chat, live = link == Link.On, now, subagents = chats.subagentsOf(chat.id).size) { onOpen(chat) }
        }
    }
}

/** A chat, or a subagent, to open. */
@Composable
fun ChatRow(chat: Chat, live: Boolean, now: Long, subagents: Int = 0, onClick: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(chat.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val state = when {
                chat.busy && live -> "answering now"
                chat.problem != null -> "stopped"
                now - chat.at < DateUtils.MINUTE_IN_MILLIS -> "just now"
                else -> DateUtils.getRelativeTimeSpanString(chat.at.coerceAtMost(now), now, DateUtils.MINUTE_IN_MILLIS).toString()
            }
            val helpers = if (subagents == 0) "" else if (subagents == 1) "1 subagent · " else "$subagents subagents · "
            Text("${chat.model} · $helpers$state", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (chat.busy && live) {
            Spacer(modifier = Modifier.width(16.dp))
            Dot(good = true)
        }
    }
}

/** How much of the Claude plan is used. */
@Composable
fun UsageScreen(onSettings: () -> Unit) {
    val usage by Mac.usage.collectAsStateWithLifecycle()
    val link by Mac.link.collectAsStateWithLifecycle()
    val now by rememberNow()
    val context = LocalContext.current
    Page("Usage") {
        LinkNote(link, quiet = usage != null, onSettings)
        val known = usage
        if (known == null) {
            if (link == Link.On) ScreenTip("Asking Claude for the numbers…", icon = Icons.Filled.Sync)
            return@Page
        }
        SectionHeader("CLAUDE ${known.plan.uppercase()}".trim() + " PLAN")
        Spacer(modifier = Modifier.height(12.dp))
        LeopardTable(
            head = listOf("LIMIT", "USED", "RESETS IN").map(::AnnotatedString),
            rows = known.limits.map { limit ->
                listOf(limit.name, "${limit.percent}%", limit.resets?.let { wait(it - now) } ?: "—").map(::AnnotatedString)
            },
            valuesAtEnd = true
        )
        val asOf = "As of ${DateUtils.formatDateTime(context, known.at, DateUtils.FORMAT_SHOW_TIME)}."
        Note(listOfNotNull(asOf, known.credits?.let { "Usage credits are $it." }).joinToString(" "))
    }
}

/** 53m, 4h 10m, 3d 14h. */
private fun wait(ms: Long): String {
    val minutes = (ms / 60_000).coerceAtLeast(0)
    val hours = minutes / 60
    return if (hours >= 24) "${hours / 24}d ${hours % 24}h" else if (hours > 0) "${hours}h ${minutes % 60}m" else "${minutes}m"
}

/** Which Mac to read from. */
@Composable
fun SettingsScreen() {
    val link by Mac.link.collectAsStateWithLifecycle()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var typed by rememberSaveable { mutableStateOf(Mac.address) }
    val address = Mac.clean(typed)
    val connect = {
        if (address != null) {
            typed = address
            focus.clearFocus()
            keyboard?.hide()
            Mac.connect(address)
        }
    }
    Page("Settings") {
        SectionHeader("YOUR MAC")
        Spacer(modifier = Modifier.height(12.dp))
        OutlinedTextField(
            value = typed,
            onValueChange = { typed = it },
            label = { Text("IP address") },
            placeholder = { Text("192.168.1.20") },
            isError = typed.isNotBlank() && address == null,
            singleLine = true,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = { connect() }),
            modifier = Modifier.fillMaxWidth()
        )
        Row(
            modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = when (link) {
                    Link.None -> "Not set up"
                    Link.Connecting -> "Connecting…"
                    Link.Waiting -> "Waiting for your Mac"
                    Link.On -> "Connected"
                    Link.Refused, is Link.Lost -> "Not connected"
                },
                style = MaterialTheme.typography.bodyMedium
            )
            Spacer(modifier = Modifier.width(10.dp))
            Dot(good = link == Link.On)
            Spacer(modifier = Modifier.weight(1f))
            RowButton("Connect", Icons.Filled.Link, onClick = connect, enabled = address != null)
        }
        if (link != Link.None) LinkNote(link, quiet = true, onSettings = {})
        Note("Cursed on your Mac shows its address under Phone. Use the Tailscale one to read along away from home.")

        SectionDivider()

        ScreenTip(
            "This app only reads: Claude's replies and your plan's usage, straight from your Mac. The connection isn't encrypted, so use your own Wi-Fi or Tailscale.",
            icon = Icons.Filled.Info
        )
    }
}

/** What's in the way of hearing from the Mac, if anything. With something to show, [quiet] skips the passing ones. */
@Composable
fun LinkNote(link: Link, quiet: Boolean, onSettings: () -> Unit) {
    val card = Modifier.fillMaxWidth().padding(bottom = 8.dp)
    when (link) {
        Link.None -> WarningCard(
            "No Mac yet", "Enter the IP address of the Mac that Cursed is on to see Claude's replies here.", "Enter it", onSettings, card
        )
        Link.Connecting -> if (!quiet) ScreenTip("Connecting to your Mac…", icon = Icons.Filled.Sync)
        Link.Waiting -> ScreenTip("Your Mac is asking about this phone. Choose Allow there.", icon = Icons.Filled.Computer)
        Link.On -> Unit
        Link.Refused -> WarningCard(
            "Your Mac said no", "This phone wasn't allowed in. After a no, the Mac waits a minute before it asks again.", "Try again", Mac::retry, card
        )
        is Link.Lost -> WarningCard("Can't reach your Mac", link.why, "Try again", Mac::retry, card)
    }
}

/** A tab: the big collapsing title over one column, as on Blankie's settings pages. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Page(title: String, scroll: ScrollState = rememberScrollState(), content: @Composable ColumnScope.() -> Unit) {
    val scrollBehavior = rememberOneUiScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        topBar = { OneUiHeader(title = title, scrollBehavior = scrollBehavior, contentScroll = scroll) }
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize()
                .imePadding()
                .scrollsUnderOneUiHeader()
                .verticalScroll(scroll)
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp + OneUiHeaderCorner, bottom = NAV_BAR_ROOM),
            content = content
        )
    }
}

/** Blankie's section header: small bold capitals, lined up with the divider above it. */
@Composable
private fun SectionHeader(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = FontWeight.Bold,
        letterSpacing = 1.5.sp,
        color = MaterialTheme.colorScheme.onSurfaceVariant
    )
}

/** The small print under a section. */
@Composable
private fun Note(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 8.dp).padding(top = 8.dp)
    )
}

/** Blankie's status dot. */
@Composable
private fun Dot(good: Boolean) {
    Box(modifier = Modifier.size(11.dp).background(if (good) Color(0xFF30D158) else Color(0xFFE5484D), CircleShape))
}

/** The time, kept up to date while the page is in front. */
@Composable
fun rememberNow(): androidx.compose.runtime.State<Long> {
    val owner = LocalLifecycleOwner.current
    val now = remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                now.longValue = System.currentTimeMillis()
                delay(15_000)
            }
        }
    }
    return now
}

/** Room under a page for the floating nav pills. */
private val NAV_BAR_ROOM = 120.dp
