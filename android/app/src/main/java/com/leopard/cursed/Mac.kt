package com.leopard.cursed

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.provider.Settings
import androidx.core.content.edit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.IOException
import java.net.ConnectException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.UnknownHostException
import java.security.SecureRandom

/** One of Claude's answers. [at] is unknown for those from before Cursed was listening. */
data class Reply(val text: String, val at: Long?)

data class Chat(
    val id: String,
    /** The chat this is a subagent of, if it is one. */
    val parent: String?,
    val title: String,
    val model: String,
    val busy: Boolean,
    /** Why the last reply stopped short, if it did. */
    val problem: String?,
    val at: Long,
    val replies: List<Reply>
)

/** The chats to list: subagents are found inside theirs, unless the Mac doesn't have it. */
fun List<Chat>.main(): List<Chat> {
    val ids = mapTo(HashSet()) { it.id }
    return filter { it.parent == null || it.parent !in ids }
}

fun List<Chat>.subagentsOf(id: String): List<Chat> = filter { it.parent == id }

data class Limit(val name: String, val percent: Int, val resets: Long?)

data class Usage(val plan: String, val limits: List<Limit>, val credits: String?, val at: Long)

/** How things stand with the Mac. */
sealed interface Link {
    /** No address has been entered. */
    data object None : Link
    data object Connecting : Link
    /** The Mac is asking its owner about this phone. */
    data object Waiting : Link
    data object On : Link
    data object Refused : Link
    data class Lost(val why: String) : Link
}

/**
 * The Mac this phone follows. Cursed there sends a line for everything that happens; this phone
 * only says who it is, once, and reads from then on (the Mac's half is Sources/Feed.swift).
 */
object Mac {
    private const val PORT = 47824
    private const val CONNECT_MS = 6_000
    /** The Mac sends something every ten seconds, so this long without means it's gone. */
    private const val SILENCE_MS = 25_000

    private class Refusal : IOException()

    private lateinit var prefs: SharedPreferences
    private var phone = ""
    private val key: String by lazy {
        prefs.getString("key", null) ?: ByteArray(32).also { SecureRandom().nextBytes(it) }
            .joinToString("") { "%02x".format(it) }
            .also { new -> prefs.edit { putString("key", new) } }
    }

    /** The address, and a count that goes up to try the same one again. */
    private val target = MutableStateFlow("" to 0)

    private val _link = MutableStateFlow<Link>(Link.None)
    private val _chats = MutableStateFlow<List<Chat>>(emptyList())
    private val _usage = MutableStateFlow<Usage?>(null)
    val link: StateFlow<Link> = _link
    /** The one that last had something happen first. */
    val chats: StateFlow<List<Chat>> = _chats
    val usage: StateFlow<Usage?> = _usage

    val address: String get() = target.value.first

    fun open(context: Context) {
        if (::prefs.isInitialized) return
        prefs = context.applicationContext.getSharedPreferences("mac", Context.MODE_PRIVATE)
        phone = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
        val saved = prefs.getString("address", "").orEmpty()
        target.value = saved to 0
        if (saved.isNotEmpty()) _link.value = Link.Connecting
    }

    /** What was typed, down to the bare address; null when it can't be one. */
    fun clean(typed: String): String? = typed.trim().removePrefix("http://").substringBefore('/')
        .takeIf { Regex("[A-Za-z0-9.-]+(:\\d{1,5})?").matches(it) }

    fun connect(to: String) {
        if (to != address) {
            prefs.edit { putString("address", to) }
            _chats.value = emptyList()
            _usage.value = null
        }
        target.update { to to it.second + 1 }
    }

    fun retry() = target.update { it.first to it.second + 1 }

    /** Follows the Mac for as long as this runs, coming back whenever it's lost. */
    suspend fun follow() = target.collectLatest { (address, _) ->
        if (address.isEmpty()) {
            _link.value = Link.None
            return@collectLatest
        }
        var wait = 1_000L
        _link.value = Link.Connecting
        while (true) {
            val why = try {
                read(address) { wait = 1_000L }
                "Your Mac stopped sharing."
            } catch (e: CancellationException) {
                throw e
            } catch (e: Refusal) {
                _link.value = Link.Refused
                return@collectLatest
            } catch (e: UnknownHostException) {
                "There's no Mac called $address on this network."
            } catch (e: ConnectException) {
                // A refusal comes from the Mac itself; anything else never got there.
                if (e.message.orEmpty().contains("ECONNREFUSED")) "Cursed isn't open on that Mac, or sharing is switched off in it."
                else unreachable(address)
            } catch (e: IOException) {
                if (_link.value == Link.On) "The connection to your Mac dropped." else unreachable(address)
            } catch (e: Exception) {
                "Your Mac sent something this app doesn't understand."
            }
            _link.value = Link.Lost(why)
            delay(wait)
            wait = (wait * 2).coerceAtMost(8_000)
        }
    }

    private fun unreachable(address: String) =
        "Nothing answered at $address. Check the address, and that this phone is on the Mac's network or Tailscale."

    private suspend fun read(address: String, onFirst: () -> Unit) = coroutineScope {
        val socket = Socket()
        // A blocked read doesn't notice being cancelled, but it does notice this.
        val closer = launch(Dispatchers.IO) {
            try { awaitCancellation() } finally { socket.close() }
        }
        try {
            withContext(Dispatchers.IO) {
                val host = address.substringBefore(':')
                val port = address.substringAfter(':', "").toIntOrNull()?.takeIf { it in 1..65535 } ?: PORT
                socket.connect(InetSocketAddress(host, port), CONNECT_MS)
                socket.soTimeout = SILENCE_MS
                val name = phone.filter { it.code in 32..126 }
                socket.getOutputStream().write(
                    "GET /feed HTTP/1.1\r\nHost: $address\r\nAuthorization: Bearer $key\r\nX-Phone: $name\r\n\r\n".toByteArray()
                )
                val lines = socket.getInputStream().bufferedReader()
                if (lines.readLine()?.split(' ')?.getOrNull(1) != "200") throw IOException("not Cursed")
                while (!lines.readLine().isNullOrEmpty()) Unit
                take(lines, onFirst)
            }
        } finally {
            closer.cancel()
        }
    }

    private fun take(lines: BufferedReader, onFirst: () -> Unit) {
        while (true) {
            val line = JSONObject(lines.readLine() ?: return)
            when (line.getString("type")) {
                "waiting" -> _link.value = Link.Waiting
                "refused" -> throw Refusal()
                "all" -> {
                    _chats.value = line.getJSONArray("chats").objects().map(::chat).sortedByDescending { it.at }
                    line.optJSONObject("usage")?.let { _usage.value = usage(it) }
                    _link.value = Link.On
                    onFirst()
                }
                "new" -> put(chat(line.getJSONObject("chat")))
                "chat" -> {
                    val new = chat(line.getJSONObject("chat"))
                    _chats.value.find { it.id == new.id }?.let { put(new.copy(replies = it.replies)) }
                }
                "reply" -> change(line.getString("id")) { it + Reply("", System.currentTimeMillis()) }
                "text" -> change(line.getString("id")) { replies ->
                    val last = replies.lastOrNull() ?: Reply("", System.currentTimeMillis())
                    replies.dropLast(1) + last.copy(text = last.text + line.getString("text"))
                }
                "gone" -> _chats.update { all -> all.filter { it.id != line.getString("id") } }
                "usage" -> _usage.value = usage(line.getJSONObject("usage"))
            }
        }
    }

    private fun put(chat: Chat) =
        _chats.update { all -> (all.filter { it.id != chat.id } + chat).sortedByDescending { it.at } }

    private fun change(id: String, replies: (List<Reply>) -> List<Reply>) =
        _chats.update { all -> all.map { if (it.id == id) it.copy(replies = replies(it.replies)) else it } }

    private fun chat(json: JSONObject) = Chat(
        id = json.getString("id"),
        parent = json.text("parent"),
        title = json.getString("title"),
        model = json.getString("model"),
        busy = json.getBoolean("busy"),
        problem = json.text("problem"),
        at = json.time("at") ?: 0,
        replies = json.optJSONArray("replies")?.objects().orEmpty().map { Reply(it.getString("text"), it.time("at")) }
    )

    private fun usage(json: JSONObject) = Usage(
        plan = json.getString("plan"),
        limits = json.getJSONArray("limits").objects().map { Limit(it.getString("name"), it.getInt("percent"), it.time("resets")) },
        credits = json.text("credits"),
        at = json.time("at") ?: 0
    )

    private fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }

    private fun JSONObject.text(name: String): String? = if (isNull(name)) null else getString(name)

    /** The Mac's times are in seconds. */
    private fun JSONObject.time(name: String): Long? = if (isNull(name)) null else (getDouble(name) * 1000).toLong()
}
