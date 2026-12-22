@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ShortNavigationBar
import androidx.compose.material3.ShortNavigationBarItem
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Snake
import com.ariuan.snake.SnakeVpnService
import com.ariuan.snake.profile
import com.ariuan.snake.shownProfile
import kotlinx.coroutines.delay

enum class Tab(val title: String, val icon: ImageVector) {
    Overview("Snake", Icons.Filled.Home),
    Policies("Policies", Icons.Filled.CheckCircle),
    Tunnels("Tunnels", Icons.Filled.Lock),
    Activity("Activity", Icons.AutoMirrored.Filled.List),
    Router("Router", Icons.Filled.Share),
}

/** A full-screen editor over the tabs. */
/**
 * For pictures of the demo build: an editor to open at the start.
 * policy with tab (a name of policyTabs), "settings", a folder's name
 * or "router" (the first saved one), a tunnel by its id, or "invite"
 * (a new tunnel from a snakey invite).
 */
data class Open(val policy: Int = 0, val tab: String = "", val screen: String = "", val folder: String = "", val router: String = "", val tunnel: String = "", val rules: Boolean = false)

private sealed interface Editing {
    /** id null: a new policy. */
    data class OfPolicy(val id: Int?) : Editing

    /** id null: a new tunnel; from: "file", "pair" (pairAtOnce: connect at once) or "invite". */
    data class OfTunnel(val id: String?, val from: String = "file", val pairAtOnce: String? = null) : Editing

    /** The global settings and the list of folders. */
    data object OfSettings : Editing

    /** name null: a new folder. */
    data class OfFolder(val name: String?, val fromSettings: Boolean) : Editing

    /** A saved router, by its key. */
    data class OfRouter(val key: String) : Editing

    /** The list of profiles. */
    data object OfProfiles : Editing

    /** id null: a new profile. */
    data class OfProfile(val id: Int?) : Editing

    /** Other computers with Snake (which page: ComputersModel.pages). */
    data object OfComputers : Editing
}

@Composable
fun SnakeApp(model: AppModel, startTab: Tab = Tab.Overview, open: Open? = null) {
    val status by model.status.collectAsStateWithLifecycle()
    val config by model.config.collectAsStateWithLifecycle()
    val records by model.records.collectAsStateWithLifecycle()
    val message by model.message.collectAsStateWithLifecycle()
    val routing by Snake.routing.collectAsStateWithLifecycle()
    val starting by Snake.starting.collectAsStateWithLifecycle()
    val startError by Snake.startError.collectAsStateWithLifecycle()
    val alwaysOn by Snake.alwaysOn.collectAsStateWithLifecycle()
    val lockdown by Snake.lockdown.collectAsStateWithLifecycle()
    val restarting by model.restarting.collectAsStateWithLifecycle()

    var tab by rememberSaveable { mutableStateOf(startTab) }
    // The open editor survives the activity being made again (rotation,
    // dark theme, font size, window size) and the system ending the
    // process; what was typed in it is kept in model.drafts.
    var editing by rememberSaveable(stateSaver = EditingSaver) { mutableStateOf<Editing?>(null) }

    /** Opens another editor (null: none), with nothing typed in it yet. */
    fun edit(e: Editing?) {
        if (e != editing) {
            model.drafts.clear()
            model.computers.show(emptyList())
        }
        editing = e
    }
    val loaded by model.loaded.collectAsStateWithLifecycle()
    var opened by remember { mutableStateOf(open == null) }
    var startPolicyTab by rememberSaveable { mutableStateOf(0) }
    // After the process was ended, the editor that comes back may name
    // something that is gone by the time the configuration is read.
    LaunchedEffect(loaded) {
        if (loaded && editing?.existsIn(model.refused.value ?: model.config.value) == false) edit(null)
    }
    LaunchedEffect(loaded) {
        if (opened || !loaded || open == null) return@LaunchedEffect
        opened = true
        val config = model.config.value
        startPolicyTab = policyTabs.indexOfFirst { it.replace(' ', '-').equals(open.tab, ignoreCase = true) }.coerceAtLeast(0)
        edit(when {
            open.policy != 0 -> Editing.OfPolicy(open.policy)
            open.folder.isNotEmpty() -> Editing.OfFolder(open.folder, false)
            open.screen.startsWith("computers") -> Editing.OfComputers
            open.screen == "settings" -> Editing.OfSettings
            open.screen == "router" -> config.routers.firstOrNull()?.let { Editing.OfRouter(it.key) }
            open.screen == "invite" -> Editing.OfTunnel(null, from = "invite")
            open.screen == "pair" -> Editing.OfTunnel(null, from = "pair")
            open.screen == "pair-icons" -> Editing.OfTunnel(null, from = "pair", pairAtOnce = "192.168.50.1:7445")
            open.screen == "profiles" -> Editing.OfProfiles
            open.screen == "profile" -> config.profiles.firstOrNull()?.let { Editing.OfProfile(it.id) }
            open.tunnel.isNotEmpty() -> Editing.OfTunnel(open.tunnel)
            else -> null
        })
    }
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current

    // The state is read again every two seconds while the app is on
    // screen, and not at all while it is not.
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                model.refresh()
                delay(2000)
            }
        }
    }
    // A refused editor's typed configuration, shown again by "Edit again" until that editor closes.
    val draft by model.refused.collectAsStateWithLifecycle()
    LaunchedEffect(editing) { if (editing == null) model.refused.value = null }
    val problem by model.problem.collectAsStateWithLifecycle()
    problem?.let { p ->
        val again = p.draft?.let { d -> p.edit?.let { editorFor(it, d) } } ?: p.again?.let { Editing.OfComputers }
        AlertDialog(
            onDismissRequest = { model.dismissProblem() },
            title = { Text(p.title) },
            text = { Text(p.text) },
            confirmButton = { TextButton(onClick = { model.dismissProblem() }) { Text("OK") } },
            dismissButton = if (again != null) {
                {
                    TextButton(onClick = {
                        model.dismissProblem()
                        model.refused.value = p.draft
                        edit(again)
                        p.again?.invoke()
                    }) { Text("Edit again") }
                }
            } else null,
        )
    }
    LaunchedEffect(message) {
        message?.let {
            snackbar.showSnackbar(it)
            model.message.value = null
        }
    }

    val connect = rememberConnect(model.demo)
    val toggle: () -> Unit = {
        if (routing || starting) SnakeVpnService.stop(context) else connect()
    }

    // Editors show the refused draft after "Edit again", else the model's configuration.
    val ec = draft ?: config
    // Until the configuration is read (after the process was ended), the
    // editor would start from an empty one: the tabs show meanwhile.
    // Back drops an editor that waits for the configuration to load.
    BackHandler(enabled = editing != null && !loaded) { edit(null) }
    // Each editor is keyed by what it edits: switching between two of the
    // same kind starts the new one fresh (its drafts were just emptied).
    when (val e = editing?.takeIf { loaded }) {
        is Editing.OfPolicy -> {
            BackHandler { edit(null) }
            key(e) { PolicyEditor(
                model = model,
                config = ec,
                status = status,
                original = e.id?.let { id -> ec.policies.firstOrNull { it.id == id } },
                snackbar = snackbar,
                startTab = startPolicyTab,
                startRouter = open?.router ?: "",
                // Demo pictures: rules with a mistake and a half-typed app.
                sampleRules = model.demo && open?.rules == true && e.id == open.policy,
                onDone = {
                    startPolicyTab = 0
                    edit(null)
                },
            ) }
            return
        }

        Editing.OfProfiles -> {
            ProfilesPage(model, ec, status, snackbar, onProfile = { edit(Editing.OfProfile(it)) }, onDone = { edit(null) })
            return
        }

        is Editing.OfProfile -> {
            key(e) { ProfileEditor(model, ec, e.id, snackbar, onDone = { edit(Editing.OfProfiles) }) }
            return
        }

        Editing.OfComputers -> {
            ComputersPages(model, ec, snackbar, sample = open?.screen?.takeIf { model.demo } ?: "", onDone = { edit(null) })
            return
        }

        Editing.OfSettings -> {
            SettingsEditor(model, ec, snackbar, onFolder = { edit(Editing.OfFolder(it, true)) }, onDone = { edit(null) })
            return
        }

        is Editing.OfFolder -> {
            val back = { edit(if (e.fromSettings) Editing.OfSettings else null) }
            BackHandler { back() }
            key(e) { FolderEditor(model, ec, e.name, snackbar, onDone = back) }
            return
        }

        is Editing.OfRouter -> {
            BackHandler { edit(null) }
            key(e) { RouterEditor(model, ec, status, e.key, snackbar, onDone = { edit(null) }) }
            return
        }

        is Editing.OfTunnel -> {
            BackHandler { edit(null) }
            // A fresh editor for each tunnel: after an invite, the new tunnel's page opens.
            key(e.id) {
                TunnelEditor(
                    model = model,
                    config = ec,
                    status = status,
                    // The shown config can be a frame behind the model's right after a save.
                    original = e.id?.let { ec.tunnel(it) ?: model.config.value.tunnel(it) },
                    snackbar = snackbar,
                    onDone = { edit(null) },
                    onOpen = { edit(Editing.OfTunnel(it)) },
                    startFrom = e.from,
                    pairAtOnce = e.pairAtOnce,
                )
            }
            return
        }

        null -> {}
    }

    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior(rememberTopAppBarState())
    Scaffold(
        modifier = Modifier.nestedScroll(scroll.nestedScrollConnection),
        topBar = {
            LargeFlexibleTopAppBar(
                title = { Text(tab.title) },
                subtitle = { Text(subtitle(tab, status, config, routing, model.demo)) },
                // Settings for every policy have a page of their own.
                actions = {
                    ProfileSwitcher(model, config, status) { edit(Editing.OfProfiles) }
                    IconButton(onClick = { edit(Editing.OfSettings) }) {
                        Icon(Icons.Filled.Settings, contentDescription = "Default settings")
                    }
                },
                scrollBehavior = scroll,
            )
        },
        bottomBar = {
            ShortNavigationBar {
                Tab.entries.forEach { t ->
                    ShortNavigationBarItem(
                        selected = tab == t,
                        onClick = { tab = t },
                        icon = { Icon(t.icon, contentDescription = null) },
                        label = { Text(if (t == Tab.Overview) "Overview" else t.title) },
                    )
                }
            }
        },
        floatingActionButton = {
            when (tab) {
                Tab.Policies -> ExtendedFloatingActionButton(
                    text = { Text("New policy") },
                    icon = { Icon(Icons.Filled.Add, contentDescription = null) },
                    onClick = { edit(Editing.OfPolicy(null)) },
                )

                Tab.Tunnels -> ExtendedFloatingActionButton(
                    text = { Text("Add tunnel") },
                    icon = { Icon(Icons.Filled.Add, contentDescription = null) },
                    onClick = { edit(Editing.OfTunnel(null)) },
                )

                else -> {}
            }
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Box(
            Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            when (tab) {
                Tab.Overview -> OverviewScreen(
                    status = status,
                    config = config,
                    routing = routing,
                    starting = starting,
                    startError = startError,
                    alwaysOn = alwaysOn,
                    lockdown = lockdown,
                    demo = model.demo,
                    onToggle = toggle,
                    onPause = { model.pause(it) },
                    onResume = { model.resume() },
                    restarting = restarting,
                    onRestart = { id, name -> model.restartTunnel(id, name) },
                    onVpnSettings = {
                        // The system's VPN page, where always-on and
                        // "Block connections without VPN" are.
                        context.startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
                    },
                )

                Tab.Policies -> PoliciesScreen(
                    config = config,
                    status = status,
                    model = model,
                    onProfiles = { edit(Editing.OfProfiles) },
                    onEdit = { edit(Editing.OfPolicy(it)) },
                    onFolder = { edit(Editing.OfFolder(it, false)) },
                    startOrdering = open?.screen == "reorder",
                )

                Tab.Tunnels -> TunnelsScreen(
                    config = config,
                    status = status,
                    model = model,
                    onEdit = { edit(Editing.OfTunnel(it)) },
                )

                Tab.Activity -> ActivityScreen(records = records, routing = routing, model = model)
                Tab.Router -> RouterScreen(config = config, status = status, routing = routing, model = model, onRouter = { edit(Editing.OfRouter(it)) }, onComputers = { edit(Editing.OfComputers) })
            }
        }
    }
}

private fun subtitle(tab: Tab, status: com.ariuan.snake.Status, config: com.ariuan.snake.Config, routing: Boolean, demo: Boolean): String {
    val sample = if (demo) " · sample data" else ""
    return when (tab) {
        Tab.Overview -> (if (routing) "Routing this device" else "Off") + sample
        Tab.Policies -> config.shownProfile(status).let { shown -> "${config.policies.count { config.isOn(it, shown) }} of ${config.policies.size} on" }
        Tab.Tunnels -> "${status.tunnels.count { it.running }} of ${config.tunnels.size} connected"
        Tab.Activity -> "What went where"
        Tab.Router -> if (config.mode == com.ariuan.snake.MODE_CONNECTED) "Working with a snake router" else "Working alone"
    }
}

/**
 * Switching on: Android asks the person once whether Snake may be the
 * VPN (VpnService.prepare gives the system's question to show), and on
 * Android 13 and later whether it may show its notification.
 */
@Composable
private fun rememberConnect(demo: Boolean): () -> Unit {
    val context = LocalContext.current
    val askVpn = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            SnakeVpnService.start(context)
        } else {
            Snake.startError.value = "Android did not allow Snake to be the VPN."
        }
    }
    val start: () -> Unit = {
        val question = if (demo) null else VpnService.prepare(context)
        if (question != null) askVpn.launch(question) else SnakeVpnService.start(context)
    }
    // Routing starts whatever the answer: the notification is only
    // hidden when the person says no.
    val askNotify = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { start() }
    return {
        Snake.startError.value = null
        val needsAsk = !demo && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        if (needsAsk) askNotify.launch(Manifest.permission.POST_NOTIFICATIONS) else start()
    }
}

/** Editing for rememberSaveable: a few strings, the kind first (a null id is left out). */
private val EditingSaver = listSaver<Editing?, String>(
    save = { e ->
        when (e) {
            null -> emptyList()
            is Editing.OfPolicy -> listOfNotNull("policy", e.id?.toString())
            // pairAtOnce (CI pictures) is left out: a restored editor never connects by itself.
            is Editing.OfTunnel -> listOfNotNull("tunnel", e.from, e.id)
            Editing.OfSettings -> listOf("settings")
            is Editing.OfFolder -> listOfNotNull("folder", e.fromSettings.toString(), e.name)
            is Editing.OfRouter -> listOf("router", e.key)
            Editing.OfProfiles -> listOf("profiles")
            Editing.OfComputers -> listOf("computers")
            is Editing.OfProfile -> listOfNotNull("profile", e.id?.toString())
        }
    },
    restore = { l ->
        when (l.firstOrNull()) {
            "policy" -> Editing.OfPolicy(l.getOrNull(1)?.toIntOrNull())
            "tunnel" -> Editing.OfTunnel(l.getOrNull(2), from = l.getOrNull(1)?.takeIf { it == "pair" || it == "invite" } ?: "file")
            "settings" -> Editing.OfSettings
            "folder" -> Editing.OfFolder(l.getOrNull(2), fromSettings = l.getOrNull(1) == "true")
            "router" -> l.getOrNull(1)?.let { Editing.OfRouter(it) }
            "profiles" -> Editing.OfProfiles
            "computers" -> Editing.OfComputers
            "profile" -> Editing.OfProfile(l.getOrNull(1)?.toIntOrNull())
            else -> null
        }
    },
)

/** What this editor shows is still in config (a new one always is). */
private fun Editing.existsIn(config: Config): Boolean = when (this) {
    is Editing.OfPolicy -> id == null || config.policies.any { it.id == id }
    is Editing.OfTunnel -> id == null || config.tunnel(id) != null
    Editing.OfSettings, Editing.OfProfiles, Editing.OfComputers -> true
    is Editing.OfFolder -> name == null || config.folder(name) != null
    is Editing.OfRouter -> config.savedRouter(key) != null
    is Editing.OfProfile -> id == null || config.profile(id) != null
}

/** The editor a refused save came from ("policy:3", "tunnel:tokyo", "profile:2", "router:<key>", "folder:<name>"). */
private fun editorFor(edit: String, draft: Config): Editing? {
    val kind = edit.substringBefore(':')
    val id = edit.substringAfter(':', "")
    return when (kind) {
        "policy" -> id.toIntOrNull()?.takeIf { n -> draft.policies.any { it.id == n } }?.let { Editing.OfPolicy(it) }
        "tunnel" -> id.takeIf { draft.tunnel(it) != null }?.let { Editing.OfTunnel(it) }
        "profile" -> id.toIntOrNull()?.let { Editing.OfProfile(it) }
        "router" -> id.takeIf { draft.savedRouter(it) != null }?.let { Editing.OfRouter(it) }
        "folder" -> id.takeIf { draft.folder(it) != null }?.let { Editing.OfFolder(it, false) }
        else -> null
    }
}
