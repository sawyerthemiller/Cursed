package com.leopard.cursed.ui

import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.compose.material3.ColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

/**
 * The interface colour scheme set in Blankie, shared by its theme provider (readable only by
 * Leopard Industries apps). Each role name is a ColorScheme property, with a light and a dark
 * shade. Empty when Blankie isn't installed or no interface colour is set there, meaning Cursed
 * keeps its own Material colours.
 */
private val BLANKIE_SCHEME_URI: Uri = Uri.parse("content://com.leopard.blankie.theme/scheme")

private typealias BlankieShades = Map<String, Pair<Color, Color>>

private fun readBlankieShades(context: Context): BlankieShades = runCatching {
    context.contentResolver.query(BLANKIE_SCHEME_URI, null, null, null, null)?.use { cursor ->
        val role = cursor.getColumnIndexOrThrow("role")
        val light = cursor.getColumnIndexOrThrow("light")
        val dark = cursor.getColumnIndexOrThrow("dark")
        buildMap {
            while (cursor.moveToNext()) {
                put(cursor.getString(role), Color(cursor.getInt(light)) to Color(cursor.getInt(dark)))
            }
        }
    }
}.getOrNull() ?: emptyMap()

/**
 * The surface colour of Blankie's darkness setting, which Blinds and everything Blankie floats
 * over apps uses. Null when Blankie isn't installed or is too old to share it.
 */
private val BLANKIE_SURFACE_URI: Uri = Uri.parse("content://com.leopard.blankie.theme/surface")

private fun readBlankieSurface(context: Context): Color? = runCatching {
    context.contentResolver.query(BLANKIE_SURFACE_URI, null, null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) Color(cursor.getInt(cursor.getColumnIndexOrThrow("color"))) else null
    }
}.getOrNull()

/** Blankie's own default darkness (0.8 of the way from #444444 to black). */
private val BLANKIE_DEFAULT_SURFACE = Color(0xFF0D0D0D)

/** Blankie's shades, kept up to date while the theme is on screen. */
@Composable
fun rememberBlankieShades(): BlankieShades = rememberFollowing(BLANKIE_SCHEME_URI) { readBlankieShades(it) }

/**
 * The main colour of Blankie's interface (its primary), in the shade Blankie uses on dark
 * screens, followed live. Null when Blankie isn't installed or has no interface colour set.
 */
@Composable
fun rememberBlankieAccent(): Color? = rememberBlankieShades()["primary"]?.second

/** Blankie's darkness surface, followed live; its default darkness when Blankie can't say. */
@Composable
fun rememberBlankieSurface(): Color =
    rememberFollowing(BLANKIE_SURFACE_URI) { readBlankieSurface(it) } ?: BLANKIE_DEFAULT_SURFACE

/** What [read] gets from Blankie, read again whenever [uri] changes while on screen. */
@Composable
private fun <T> rememberFollowing(uri: Uri, read: (Context) -> T): T {
    val context = LocalContext.current
    var value by remember { mutableStateOf(read(context)) }
    DisposableEffect(context) {
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                value = read(context)
            }
        }
        // Throws if Blankie isn't installed; then there's nothing to follow.
        val registered = runCatching {
            context.contentResolver.registerContentObserver(uri, false, observer)
        }.isSuccess
        onDispose { if (registered) context.contentResolver.unregisterContentObserver(observer) }
    }
    return value
}

/** [base] with every role Blankie shares replaced by its shade for [dark] or light mode. */
fun ColorScheme.withBlankieShades(shades: BlankieShades, dark: Boolean): ColorScheme {
    if (shades.isEmpty()) return this
    fun pick(role: String, fallback: Color) = shades[role]?.let { if (dark) it.second else it.first } ?: fallback
    return copy(
        primary = pick("primary", primary), onPrimary = pick("onPrimary", onPrimary),
        primaryContainer = pick("primaryContainer", primaryContainer),
        onPrimaryContainer = pick("onPrimaryContainer", onPrimaryContainer),
        inversePrimary = pick("inversePrimary", inversePrimary),
        secondary = pick("secondary", secondary), onSecondary = pick("onSecondary", onSecondary),
        secondaryContainer = pick("secondaryContainer", secondaryContainer),
        onSecondaryContainer = pick("onSecondaryContainer", onSecondaryContainer),
        tertiary = pick("tertiary", tertiary), onTertiary = pick("onTertiary", onTertiary),
        tertiaryContainer = pick("tertiaryContainer", tertiaryContainer),
        onTertiaryContainer = pick("onTertiaryContainer", onTertiaryContainer),
        background = pick("background", background), onBackground = pick("onBackground", onBackground),
        surface = pick("surface", surface), onSurface = pick("onSurface", onSurface),
        surfaceVariant = pick("surfaceVariant", surfaceVariant),
        onSurfaceVariant = pick("onSurfaceVariant", onSurfaceVariant),
        surfaceTint = pick("surfaceTint", surfaceTint),
        inverseSurface = pick("inverseSurface", inverseSurface),
        inverseOnSurface = pick("inverseOnSurface", inverseOnSurface),
        outline = pick("outline", outline), outlineVariant = pick("outlineVariant", outlineVariant),
        surfaceBright = pick("surfaceBright", surfaceBright), surfaceDim = pick("surfaceDim", surfaceDim),
        surfaceContainerLowest = pick("surfaceContainerLowest", surfaceContainerLowest),
        surfaceContainerLow = pick("surfaceContainerLow", surfaceContainerLow),
        surfaceContainer = pick("surfaceContainer", surfaceContainer),
        surfaceContainerHigh = pick("surfaceContainerHigh", surfaceContainerHigh),
        surfaceContainerHighest = pick("surfaceContainerHighest", surfaceContainerHighest)
    )
}
