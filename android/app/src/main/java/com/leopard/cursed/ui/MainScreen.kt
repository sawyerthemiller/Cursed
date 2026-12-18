package com.leopard.cursed.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.zIndex
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.leopard.cursed.Chat
import com.leopard.cursed.Mac
import kotlinx.coroutines.delay

private val TabRoutes = listOf(BottomNavItem.Chats.route, BottomNavItem.Usage.route, BottomNavItem.Settings.route)

private const val FadeMillis = Motion.MOVE_MS

/**
 * Cursed's shell, laid out like Blankie's: every tab is kept alive and crossfades, the page
 * fills the window and the nav pills float over it, blurring what's behind them. An open chat
 * covers all of that.
 */
@Composable
fun MainScreen() {
    var tab by rememberSaveable {
        mutableStateOf(if (Mac.address.isEmpty()) BottomNavItem.Settings.route else BottomNavItem.Chats.route)
    }
    var reading by rememberSaveable { mutableStateOf<String?>(null) }
    // Kept while the chat fades away, so it has something to show on its way out.
    var lastRead by rememberSaveable { mutableStateOf<String?>(null) }
    if (reading != null) lastRead = reading

    BackHandler(enabled = reading == null && tab != BottomNavItem.Chats.route) { tab = BottomNavItem.Chats.route }
    // Keeps a chat's place while one of its subagents is open over it.
    val places = rememberSaveableStateHolder()
    // A subagent leads back to its chat, and a chat to the list.
    val leave = {
        val all = Mac.chats.value
        reading = all.find { it.id == reading }?.parent?.takeIf { parent -> all.any { it.id == parent } }
    }
    val open = { chat: Chat ->
        // Opened afresh, it starts at the latest reply.
        places.removeState(chat.id)
        reading = chat.id
    }
    BackHandler(enabled = reading != null) { leave() }

    val tabContent: @Composable (String) -> Unit = remember {
        { route ->
            val openSettings = { tab = BottomNavItem.Settings.route }
            when (route) {
                BottomNavItem.Chats.route -> ChatsScreen(onOpen = open, onSettings = openSettings)
                BottomNavItem.Usage.route -> UsageScreen(onSettings = openSettings)
                BottomNavItem.Settings.route -> SettingsScreen()
            }
        }
    }

    val backdrop = rememberBackdrop()
    Box(modifier = Modifier.fillMaxSize()) {
        Box(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.systemBars)) {
            // Everything the nav pills blur. The bar itself stays outside, so it never blurs itself.
            Box(modifier = Modifier.fillMaxSize().backdropSource(backdrop)) {
                // Under an open chat no tab is showing.
                KeptAliveTabs(activeRoute = tab.takeIf { reading == null }, content = tabContent)
            }

            val barAlpha by animateFloatAsState(
                targetValue = if (reading == null) 1f else 0f,
                animationSpec = tween(FadeMillis),
                label = "navBar"
            )
            if (barAlpha > 0f) {
                CompositionLocalProvider(LocalBackdrop provides backdrop) {
                    // The whole band from the pills' top to the screen's bottom, edge to edge,
                    // takes touches, so a tap that misses a pill never reaches a row underneath.
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .fillMaxWidth()
                            .graphicsLayer { alpha = barAlpha }
                            .pointerInput(Unit) {
                                awaitPointerEventScope { while (true) awaitPointerEvent() }
                            },
                        contentAlignment = Alignment.BottomCenter
                    ) {
                        BottomNavBar(currentRoute = tab, onPick = { tab = it })
                    }
                }
            }
        }

        AnimatedVisibility(
            visible = reading != null,
            enter = fadeIn(animationSpec = tween(FadeMillis)),
            exit = fadeOut(animationSpec = tween(FadeMillis))
        ) {
            Crossfade(targetState = lastRead, animationSpec = tween(FadeMillis), label = "chat") { id ->
                if (id != null) places.SaveableStateProvider(id) { ChatScreen(id = id, onOpen = open, onBack = leave) }
            }
        }
    }
}

/**
 * Keeps every visited tab composed and crossfades between them. Hidden tabs are not placed, so
 * they neither draw nor take touches, and their lifecycle is held at CREATED; switching back
 * resumes it, which fires the same ON_RESUME refresh a freshly built screen would get.
 */
@Composable
private fun KeptAliveTabs(activeRoute: String?, content: @Composable (String) -> Unit) {
    val composedTabs = remember { mutableStateListOf<String>() }
    if (activeRoute != null && activeRoute !in composedTabs) composedTabs.add(activeRoute)

    // Build the remaining tabs one at a time once launch has settled, so the first visit to
    // each is as quick as every later one.
    LaunchedEffect(Unit) {
        delay(1500)
        for (route in TabRoutes) {
            if (route in composedTabs) continue
            composedTabs.add(route)
            withFrameNanos { }
            delay(250)
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        TabRoutes.forEach { route ->
            if (route in composedTabs) {
                key(route) {
                    val active = route == activeRoute
                    val alpha = remember { Animatable(if (active) 1f else 0f) }
                    LaunchedEffect(active) {
                        alpha.animateTo(if (active) 1f else 0f, tween(FadeMillis))
                    }
                    val lifecycleOwner = rememberTabLifecycleOwner(active)
                    Box(
                        modifier = Modifier
                            .zIndex(if (active) 1f else 0f)
                            .layout { measurable, constraints ->
                                val placeable = measurable.measure(constraints)
                                layout(placeable.width, placeable.height) {
                                    if (alpha.value > 0f) placeable.place(0, 0)
                                }
                            }
                            .graphicsLayer { this.alpha = alpha.value }
                            .fillMaxSize()
                    ) {
                        CompositionLocalProvider(LocalLifecycleOwner provides lifecycleOwner) {
                            content(route)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun rememberTabLifecycleOwner(active: Boolean): LifecycleOwner {
    val parent = LocalLifecycleOwner.current.lifecycle
    val owner = remember(parent) { TabLifecycleOwner(parent) }
    DisposableEffect(owner) {
        owner.attach()
        onDispose { owner.detach() }
    }
    SideEffect { owner.maxState = if (active) Lifecycle.State.RESUMED else Lifecycle.State.CREATED }
    return owner
}

/** Follows the activity's lifecycle, but never goes above [maxState]. */
private class TabLifecycleOwner(private val parent: Lifecycle) : LifecycleOwner {
    private val registry = LifecycleRegistry(this)
    override val lifecycle: Lifecycle get() = registry

    var maxState: Lifecycle.State = Lifecycle.State.CREATED
        set(value) {
            field = value
            sync()
        }

    private val parentObserver = LifecycleEventObserver { _, _ -> sync() }

    fun attach() = parent.addObserver(parentObserver)

    fun detach() {
        parent.removeObserver(parentObserver)
        if (registry.currentState != Lifecycle.State.INITIALIZED) {
            registry.currentState = Lifecycle.State.DESTROYED
        }
    }

    private fun sync() {
        val target = minOf(parent.currentState, maxState)
        // LifecycleRegistry can't go from INITIALIZED straight to DESTROYED.
        if (target == Lifecycle.State.DESTROYED && registry.currentState == Lifecycle.State.INITIALIZED) return
        registry.currentState = target
    }
}
