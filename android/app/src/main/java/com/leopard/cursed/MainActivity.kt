package com.leopard.cursed

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.leopard.cursed.ui.MainScreen
import com.leopard.cursed.ui.rememberAccountColour
import com.leopard.cursed.ui.rememberBlankieShades
import com.leopard.cursed.ui.withAccountColour
import com.leopard.cursed.ui.withBlankieShades
import kotlinx.coroutines.launch

/** Claude's replies in Cursor, and how much of the plan is used, read from Cursed on a Mac. */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        Mac.open(this)
        // Only while it's on screen; coming back gets everything afresh.
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { Mac.follow() } }
        setContent {
            CursedTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) { MainScreen() }
            }
        }
    }
}

/** Material colours, or the interface colour set in Blankie or on the Leopard account. */
@Composable
private fun CursedTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val context = LocalContext.current
    val colors = (if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context))
        .withAccountColour(rememberAccountColour(), dark)
        .withBlankieShades(rememberBlankieShades(), dark)
    MaterialTheme(colorScheme = colors, content = content)
}
