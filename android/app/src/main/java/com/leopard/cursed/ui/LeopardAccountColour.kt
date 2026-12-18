package com.leopard.cursed.ui

import android.accounts.AccountManager
import android.content.Context
import androidx.compose.material3.ColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlin.math.atan2
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/*
 * The Leopard account's interface colour (set on leopardindustries.net), for when Blankie has no
 * interface colour of its own. Paid Leopard apps (LeopardDRM) keep it on the phone's Leopard
 * account each time they check their licence; this app reads it from there. Android lets it, with
 * no permission and no internet, because every Leopard app is signed with the same key. Null when
 * no Leopard account is on the phone, or it has no colour.
 */
private const val LEOPARD_ACCOUNT = "net.leopardindustries.account"

private fun readAccountColour(context: Context): Color? = runCatching {
    val am = AccountManager.get(context)
    val account = am.getAccountsByType(LEOPARD_ACCOUNT).firstOrNull() ?: return null
    val hex = am.getUserData(account, "color")?.takeIf { it.length == 6 || it.length == 8 } ?: return null
    Color(android.graphics.Color.parseColor("#$hex"))
}.getOrNull()

/**
 * The account's interface colour, read again each time the app comes back to the front: the
 * account has no change notice to follow, so a colour that arrives later (you sign in to Leopard
 * in another app, or a paid app brings in a new one) shows the next time you open this one.
 */
@Composable
fun rememberAccountColour(): Color? {
    val context = LocalContext.current
    var colour by remember(context) { mutableStateOf(readAccountColour(context)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { colour = readAccountColour(context) }
    return colour
}

/**
 * [this] with the account's interface colour grown through it, the way Blankie and the paid
 * Leopard apps do; unchanged when there's none. Put Blankie's shades on top, so Blankie wins.
 */
fun ColorScheme.withAccountColour(accent: Color?, dark: Boolean): ColorScheme =
    if (accent == null) this else LeopardAccountScheme.scheme(this, accent, dark)

/**
 * A whole scheme grown from an interface colour (a copy of LeopardDRM's, itself Blankie's
 * schemeFromColour): palettes sharing the colour's hue in CIELAB, read at Material's standard tones.
 */
private object LeopardAccountScheme {
    fun scheme(base: ColorScheme, accent: Color, dark: Boolean): ColorScheme {
        val lab = colorToLab(accent.toArgb())
        val hue = atan2(lab[2], lab[1])
        val chroma = hypot(lab[1], lab[2])
        fun palette(maxChroma: Double, turn: Double = 0.0): (Int) -> Color {
            val c = minOf(chroma, maxChroma)
            val h = hue + turn
            return { tone -> Color(labToColor(tone.toDouble(), c * cos(h), c * sin(h))) }
        }
        val p = palette(48.0)
        val s = palette(16.0)
        val t = palette(24.0, turn = Math.PI / 3)
        val n = palette(4.0)
        val nv = palette(8.0)
        val onAccent = if (accent.luminance() > 0.5f) Color.Black else Color.White
        return if (dark) {
            base.copy(
                primary = accent, onPrimary = onAccent,
                primaryContainer = p(30), onPrimaryContainer = p(90), inversePrimary = p(40),
                secondary = s(80), onSecondary = s(20), secondaryContainer = s(30), onSecondaryContainer = s(90),
                tertiary = t(80), onTertiary = t(20), tertiaryContainer = t(30), onTertiaryContainer = t(90),
                background = n(6), onBackground = n(90), surface = n(6), onSurface = n(90),
                surfaceVariant = nv(30), onSurfaceVariant = nv(80), surfaceTint = accent,
                inverseSurface = n(90), inverseOnSurface = n(20), outline = nv(60), outlineVariant = nv(30),
                surfaceBright = n(24), surfaceDim = n(6),
                surfaceContainerLowest = n(4), surfaceContainerLow = n(10), surfaceContainer = n(12),
                surfaceContainerHigh = n(17), surfaceContainerHighest = n(22),
            )
        } else {
            base.copy(
                primary = accent, onPrimary = onAccent,
                primaryContainer = p(90), onPrimaryContainer = p(10), inversePrimary = p(80),
                secondary = s(40), onSecondary = s(100), secondaryContainer = s(90), onSecondaryContainer = s(10),
                tertiary = t(40), onTertiary = t(100), tertiaryContainer = t(90), onTertiaryContainer = t(10),
                background = n(98), onBackground = n(10), surface = n(98), onSurface = n(10),
                surfaceVariant = nv(90), onSurfaceVariant = nv(30), surfaceTint = accent,
                inverseSurface = n(20), inverseOnSurface = n(95), outline = nv(50), outlineVariant = nv(80),
                surfaceBright = n(98), surfaceDim = n(87),
                surfaceContainerLowest = n(100), surfaceContainerLow = n(96), surfaceContainer = n(94),
                surfaceContainerHigh = n(92), surfaceContainerHighest = n(90),
            )
        }
    }

    // CIELAB (D65) conversions, the same maths as androidx.core's ColorUtils
    private const val XN = 95.047
    private const val YN = 100.0
    private const val ZN = 108.883

    private fun colorToLab(argb: Int): DoubleArray {
        fun lin(c: Int): Double = (c / 255.0).let { if (it <= 0.04045) it / 12.92 else ((it + 0.055) / 1.055).pow(2.4) } * 100
        val r = lin(argb shr 16 and 0xFF)
        val g = lin(argb shr 8 and 0xFF)
        val b = lin(argb and 0xFF)
        val x = (r * 0.4124 + g * 0.3576 + b * 0.1805) / XN
        val y = (r * 0.2126 + g * 0.7152 + b * 0.0722) / YN
        val z = (r * 0.0193 + g * 0.1192 + b * 0.9505) / ZN
        fun f(t: Double) = if (t > 0.008856) cbrt(t) else (903.3 * t + 16) / 116
        val fx = f(x)
        val fy = f(y)
        val fz = f(z)
        return doubleArrayOf(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    private fun labToColor(l: Double, a: Double, b: Double): Int {
        val fy = (l + 16) / 116
        val fx = a / 500 + fy
        val fz = fy - b / 200
        val xr = fx.pow(3).let { if (it > 0.008856) it else (116 * fx - 16) / 903.3 }
        val yr = if (l > 7.9996) fy.pow(3) else l / 903.3
        val zr = fz.pow(3).let { if (it > 0.008856) it else (116 * fz - 16) / 903.3 }
        val x = xr * XN
        val y = yr * YN
        val z = zr * ZN
        fun gamma(c: Double): Int {
            val v = c / 100
            val s = if (v > 0.0031308) 1.055 * v.pow(1 / 2.4) - 0.055 else 12.92 * v
            return (s.coerceIn(0.0, 1.0) * 255).roundToInt()
        }
        val r = gamma(x * 3.2406 + y * -1.5372 + z * -0.4986)
        val g = gamma(x * -0.9689 + y * 1.8758 + z * 0.0415)
        val bl = gamma(x * 0.0557 + y * -0.2040 + z * 1.0570)
        return (0xFF shl 24) or (r shl 16) or (g shl 8) or bl
    }
}
