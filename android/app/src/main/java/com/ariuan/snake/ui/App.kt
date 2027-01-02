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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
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
import com.ariuan.snake.ShownPath
import com.ariuan.snake.ComputerPlace
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.existsIn
import com.ariuan.snake.Snake
import com.ariuan.snake.SnakeVpnService
import com.ariuan.snake.profile
import com.ariuan.snake.shownProfile
import com.ariuan.snake.updatesWaiting
import com.ariuan.snake.tr
import com.ariuan.snake.mark
import kotlinx.coroutines.delay

enum class Tab(private val words: String, val icon: ImageVector) {
    Overview("Snake", Icons.Filled.Home),
    Policies(mark("Policies"), Icons.Filled.CheckCircle),
    // Named as before there were exits: the open tab is saved by its name,
    // also over an update of the app.
    Tunnels(mark("Exits"), Icons.Filled.Lock),
    Router(mark("Devices"), Icons.Filled.Share),
    Activity(mark("Activity"), Icons.AutoMirrored.Filled.List);

    val title: String get() = tr(words)
}

/**
 * For pictures of the demo build: an editor to open at the start.
 * policy with tab (a name of policyTabs), "settings", a folder's name
 * or "router" (the first saved one), a tunnel or an exit by its id, or "invite"
 * (a new tunnel from a snakey invite).
 */
data class Open(val policy: Int = 0, val tab: String = "", val screen: String = "", val folder: String = "", val exit: String = "", val tunnel: String = "", val rules: Boolean = false)

@Composable
fun SnakeApp(model: AppModel, startTab: Tab = Tab.Overview, open: Open? = null) {
    val status by model.status.collectAsStateWithLifecycle()
    val config by model.config.collectAsStateWithLifecycle()
    val message by model.message.collectAsStateWithLifecycle()
    val thereMessage by model.computers.message.collectAsStateWithLifecycle()
    val routing by Snake.routing.collectAsStateWithLifecycle()
    val starting by Snake.starting.collectAsStateWithLifecycle()
    val startError by Snake.startError.collectAsStateWithLifecycle()
    val alwaysOn by Snake.alwaysOn.collectAsStateWithLifecycle()
    val lockdown by Snake.lockdown.collectAsStateWithLifecycle()
    val restarting by model.restarting.collectAsStateWithLifecycle()
    val checking by model.checking.collectAsStateWithLifecycle()

    var tab by rememberSaveable { mutableStateOf(startTab) }
    // The open editor survives the activity being made again (rotation,
    // dark theme, font size, window size) and the system ending the
    // process; what was typed in it is kept in model.drafts.
    var editing by rememberSaveable(stateSaver = EditingSaver) { mutableStateOf<Editing?>(null) }

    var path by rememberSaveable(stateSaver = ShownPathSaver) { mutableStateOf<ShownPath?>(null) }

    var startPolicyTab by rememberSaveable { mutableStateOf(0) }

    /** Opens another editor (null: none), with nothing typed in it yet. A policy's starts at its first tab. */
    fun edit(e: Editing?) {
        if (e != editing) {
            model.drafts.clear()
            model.computers.show(emptyList())
            startPolicyTab = 0
        }
        editing = e
    }

    /** Opens a page of a router or a computer. */
    fun open(p: ComputerPlace) {
        edit(Editing.OfComputers)
        model.computers.show(listOf(p))
    }
    val loaded by model.loaded.collectAsStateWithLifecycle()
    var opened by remember { mutableStateOf(open == null) }
    // After the process was ended, the editor that comes back may name
    // something that is gone by the time the configuration is read.
    LaunchedEffect(loaded) {
        if (loaded && editing?.existsIn(model.config.value) == false) edit(null)
    }
    LaunchedEffect(loaded) {
        if (opened || !loaded || open == null) return@LaunchedEffect
        opened = true
        val config = model.config.value
        edit(when {
            open.policy != 0 -> Editing.OfPolicy(open.policy)
            open.folder.isNotEmpty() -> Editing.OfFolder(open.folder, false)
            open.screen.startsWith("computers-") -> Editing.OfComputers
            open.screen == "settings" -> Editing.OfSettings
            open.screen == "sync" -> Editing.OfSync
            open.screen == "sync-items" -> Editing.OfSyncItems
            open.screen == "path" -> {
                path = config.policies.firstOrNull()?.let { ShownPath.of(it) }
                null
            }
            open.screen == "router" -> config.routers.firstOrNull()?.let { Editing.OfRouter(it.key) }
            open.screen == "follow" -> config.routers.firstOrNull()?.let { Editing.OfFollow(it.key) }
            open.exit.isNotEmpty() -> Editing.OfExit(open.exit)
            open.screen == "invite" -> Editing.OfTunnel(null, from = "invite")
            open.screen == "pair" -> Editing.OfTunnel(null, from = "pair")
            open.screen == "pair-icons" -> Editing.OfTunnel(null, from = "pair", pairAtOnce = "192.168.50.1:7445")
            open.screen == "profiles" -> Editing.OfProfiles
            open.screen == "diagnostics" -> Editing.OfDiagnostics
            open.screen == "interception" -> Editing.OfSettings
            open.screen == "extensions" -> Editing.OfExtensions
            open.screen == "extension-allow" -> config.extensions.lastOrNull()?.let { Editing.OfExtensionYes(it.name) }
            open.screen == "extension" || open.screen == "extension-try" -> config.extensions.firstOrNull()?.let { Editing.OfExtension(it.name) }
            open.screen == "lists" -> Editing.OfLists
            open.screen == "list" -> config.ruleLists.firstOrNull()?.let { Editing.OfList(it.name) }
            open.screen == "mitm-update" -> config.updatesWaiting.firstOrNull()?.let { Editing.OfMitmUpdate(it) }
            open.screen == "profile" -> config.profiles.firstOrNull()?.let { Editing.OfProfile(it.id) }
            open.tunnel.isNotEmpty() -> Editing.OfTunnel(open.tunnel)
            else -> null
        })
        startPolicyTab = policyTabs.indexOfFirst { it.replace(' ', '-').equals(open.tab, ignoreCase = true) }.coerceAtLeast(0)
    }
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current
    path?.let { PathDialog(model, it) { path = null } }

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
    UpdateRounds()
    // Its settings are named anew then: a save made before the next round would be refused on a phone that syncs.
    LaunchedEffect(routing) { model.refresh() }
    val problem by model.problem.collectAsStateWithLifecycle()
    problem?.let { p ->
        val again = p.edit ?: Editing.OfComputers.takeIf { p.again != null && p.canAgain() }
        AlertDialog(
            onDismissRequest = { model.dismissProblem() },
            title = { Text(p.title) },
            text = { Text(p.text) },
            confirmButton = { TextButton(onClick = { model.dismissProblem() }) { Text(tr("OK")) } },
            dismissButton = if (again != null) {
                {
                    TextButton(onClick = {
                        model.dismissProblem()
                        edit(again)
                        if (p.edit != null) model.drafts.restore(p.typed)
                        p.again?.invoke()
                    }) { Text(tr("Edit again")) }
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

    LaunchedEffect(thereMessage) {
        thereMessage?.let {
            snackbar.showSnackbar(it)
            model.computers.message.value = null
        }
    }

    val connect = rememberConnect(model.demo)
    val toggle: () -> Unit = {
        if (routing || starting) SnakeVpnService.stop(context) else connect()
    }

    // Until the configuration is read (after the process was ended), the
    // editor would start from an empty one: the tabs show meanwhile.
    // Back drops an editor that waits for the configuration to load.
    BackHandler(enabled = editing != null && !loaded) { edit(null) }
    val e = editing?.takeIf { loaded }
    // Each tab keeps its scroll place and search while another tab, or an editor, shows.
    val tabs = rememberSaveableStateHolder()
    if (e == Editing.OfComputers) {
        Arriving(e) { ComputersPages(model, snackbar, sample = open?.screen?.takeIf { model.demo && it.startsWith("computers-") } ?: "", onDone = { edit(null) }) }
        return
    }
    if (e != null) {
        Arriving(e) { EditorOf(
            model, e, snackbar, open = ::edit, replace = ::edit,
            back = {
                edit(
                    when {
                        e is Editing.OfProfile -> Editing.OfProfiles
                        e is Editing.OfList || e is Editing.OfMitmList || e is Editing.OfMitmUpdate -> Editing.OfLists
                        e is Editing.OfExtension || e is Editing.OfExtensionYes -> Editing.OfExtensions
                        e is Editing.OfFolder && e.fromSettings || e == Editing.OfDnsLists || e == Editing.OfSync -> Editing.OfSettings
                        e == Editing.OfSyncItems -> Editing.OfSync
                        else -> null
                    },
                )
            },
            startTab = startPolicyTab,
            atInterception = open?.screen == "interception",
            // Demo pictures: rules with a mistake and a half-typed app; on the MITM tab, a content rule.
            sampleRules = model.demo && open?.rules == true && e == Editing.OfPolicy(open.policy),
            startTrying = model.demo && open?.screen == "extension-try",
        ) }
        return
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
                        Icon(Icons.Filled.Settings, contentDescription = tr("Default settings"))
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
                        label = { Text(if (t == Tab.Overview) tr("Overview") else t.title) },
                    )
                }
            }
        },
        floatingActionButton = {
            when (tab) {
                Tab.Policies -> ExtendedFloatingActionButton(
                    text = { Text(tr("New policy")) },
                    icon = { Icon(Icons.Filled.Add, contentDescription = null) },
                    onClick = { edit(Editing.OfPolicy(null)) },
                )

                Tab.Tunnels -> ExtendedFloatingActionButton(
                    text = { Text(tr("Add tunnel")) },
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
            Arriving(tab) { tabs.SaveableStateProvider(tab.name) { when (tab) {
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
                    checking = checking,
                    onCheck = { id, name -> model.checkTunnel(id, name) },
                    onPath = { id, name -> path = ShownPath.ofTunnel(id, name) },
                    onDiagnostics = { edit(Editing.OfDiagnostics) },
                    notice = { UpdateCard() },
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
                    onLists = { edit(Editing.OfLists) },
                    onExtensions = { edit(Editing.OfExtensions) },
                    onEdit = { edit(Editing.OfPolicy(it)) },
                    onYes = {
                        edit(Editing.OfPolicy(it))
                        startPolicyTab = MITM_TAB
                    },
                    onUpdate = { edit(Editing.OfMitmUpdate(it)) },
                    onFolder = { edit(Editing.OfFolder(it, false)) },
                    startOrdering = open?.screen == "reorder",
                    startTesting = open?.screen == "test",
                )

                Tab.Tunnels -> ExitsScreen(
                    config = config,
                    status = status,
                    model = model,
                    onExit = { edit(Editing.OfExit(it)) },
                    onEdit = { edit(Editing.OfTunnel(it)) },
                )

                Tab.Activity -> {
                    LaunchedEffect(owner) {
                        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                            while (true) {
                                model.readActivity()
                                delay(2000)
                            }
                        }
                    }
                    val records by model.records.collectAsStateWithLifecycle()
                    ActivityScreen(records = records, routing = routing, model = model, test = open?.screen.orEmpty()) { openWith(it, model.drafts) { e -> edit(e) } }
                }
                Tab.Router -> DevicesScreen(config = config, status = status, routing = routing, model = model, open = ::open)
            } } }
        }
    }
}

private fun subtitle(tab: Tab, status: com.ariuan.snake.Status, config: com.ariuan.snake.Config, routing: Boolean, demo: Boolean): String {
    val sample = if (demo) tr(" · sample data") else ""
    return when (tab) {
        Tab.Overview -> (if (!routing) tr("Off") else if (status.paused != null) tr("Paused") else tr("Routing this device")) + sample
        Tab.Policies -> config.shownProfile(status).let { shown -> tr("{0} of {1} on", config.policies.count { config.isOn(it, shown) }, config.policies.size) }
        Tab.Tunnels -> tr("{0} of {1} tunnels connected", status.tunnels.count { it.running }, config.tunnels.size)
        Tab.Activity -> tr("What went where")
        Tab.Router -> if (status.home.state == "home") tr("At a saved router") else tr("Routers and computers")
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
            Snake.startError.value = tr("Android did not allow Snake to be the VPN.")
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
            is Editing.OfExit -> listOfNotNull("exit", e.id)
            Editing.OfSettings -> listOf("settings")
            Editing.OfDnsLists -> listOf("dns-lists")
            Editing.OfSync -> listOf("sync")
            Editing.OfSyncItems -> listOf("sync-items")
            is Editing.OfFolder -> listOfNotNull("folder", e.fromSettings.toString(), e.name)
            is Editing.OfRouter -> listOf("router", e.key)
            is Editing.OfFollow -> listOf("follow", e.key)
            Editing.OfProfiles -> listOf("profiles")
            Editing.OfLists -> listOf("lists")
            Editing.OfExtensions -> listOf("extensions")
            is Editing.OfExtension -> listOfNotNull("extension", e.name)
            is Editing.OfExtensionYes -> listOf("extension-allow", e.name)
            Editing.OfDiagnostics -> listOf("diagnostics")
            is Editing.OfList -> listOfNotNull("list", e.name)
            is Editing.OfMitmList -> listOfNotNull("mitm-list", e.name)
            is Editing.OfMitmUpdate -> listOf("mitm-update", e.name)
            Editing.OfComputers -> listOf("computers")
            is Editing.OfProfile -> listOfNotNull("profile", e.id?.toString())
        }
    },
    restore = { l ->
        when (l.firstOrNull()) {
            "policy" -> Editing.OfPolicy(l.getOrNull(1)?.toIntOrNull())
            "tunnel" -> Editing.OfTunnel(l.getOrNull(2), from = l.getOrNull(1)?.takeIf { it == "pair" || it == "invite" } ?: "file")
            "exit" -> Editing.OfExit(l.getOrNull(1))
            "settings" -> Editing.OfSettings
            "dns-lists" -> Editing.OfDnsLists
            "sync" -> Editing.OfSync
            "sync-items" -> Editing.OfSyncItems
            "folder" -> Editing.OfFolder(l.getOrNull(2), fromSettings = l.getOrNull(1) == "true")
            "router" -> l.getOrNull(1)?.let { Editing.OfRouter(it) }
            "follow" -> l.getOrNull(1)?.let { Editing.OfFollow(it) }
            "profiles" -> Editing.OfProfiles
            "lists" -> Editing.OfLists
            "extensions" -> Editing.OfExtensions
            "extension" -> Editing.OfExtension(l.getOrNull(1))
            "extension-allow" -> l.getOrNull(1)?.let { Editing.OfExtensionYes(it) }
            "diagnostics" -> Editing.OfDiagnostics
            "list" -> Editing.OfList(l.getOrNull(1))
            "mitm-list" -> Editing.OfMitmList(l.getOrNull(1))
            "mitm-update" -> l.getOrNull(1)?.let { Editing.OfMitmUpdate(it) }
            "computers" -> Editing.OfComputers
            "profile" -> Editing.OfProfile(l.getOrNull(1)?.toIntOrNull())
            else -> null
        }
    },
)
