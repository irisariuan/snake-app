@file:OptIn(ExperimentalMaterial3Api::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.ShownPath
import com.ariuan.snake.AppModel
import com.ariuan.snake.Computer
import com.ariuan.snake.ComputerModel
import com.ariuan.snake.ComputerPage
import com.ariuan.snake.ComputerPlace
import com.ariuan.snake.Editing
import com.ariuan.snake.ComputersModel
import com.ariuan.snake.PAUSE_CHOICES
import com.ariuan.snake.ServerSettings
import com.ariuan.snake.ServerVpn
import com.ariuan.snake.Status
import com.ariuan.snake.sentence
import com.ariuan.snake.healthText
import com.ariuan.snake.label
import com.ariuan.snake.tr
import kotlinx.coroutines.delay

// Other computers with Snake that this phone manages, on the same network,
// as the Computers page of the Mac app (mac/Sources/Snake/ComputersPage.swift).

/** Repeats work every two seconds while the page is on screen, and not at all while the app is not. */
@Composable
private fun Polling(vararg keys: Any?, work: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner, *keys) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                work()
                delay(2000)
            }
        }
    }
}

/** The list, or the page opened over it. sample: the page a picture of the demo build shows. */
@Composable
fun ComputersPages(model: AppModel, snackbar: SnackbarHostState, sample: String, onDone: () -> Unit) {
    val computers = model.computers
    val pages by computers.pages.collectAsStateWithLifecycle()
    val list by computers.list.collectAsStateWithLifecycle()
    val config by model.config.collectAsStateWithLifecycle()
    if (sample.isNotEmpty()) OpenSample(computers, sample)
    val back = { if (pages.isEmpty()) onDone() else computers.back() }
    Polling(pages.isEmpty()) { if (pages.isEmpty()) computers.refresh() }
    // Each page is keyed: the same kind of page of another computer starts afresh.
    key(pages.size, pages.lastOrNull()) {
        when (val p = pages.lastOrNull()) {
            null -> ComputersList(computers, snackbar, onDone)
            is ComputerPlace.Add -> EditorPage(tr("Add a computer"), snackbar, canSave = false, onSave = null, onBack = back) {
                SnakeyPairForm(
                    model, config, connectAtOnce = p.atOnce,
                    // Back on the list, with its page opened over it.
                    onAdded = { computers.show(listOf(ComputerPlace.Of(it))) },
                    toManage = true,
                )
            }
            is ComputerPlace.Edit -> ComputerEditor(model, p.computer, snackbar, back)
            is ComputerPlace.Of -> There(computers, p.id, list) { OverviewThere(computers, it, snackbar, back) }
            is ComputerPlace.Server -> There(computers, p.id, list) { ServerPage(computers, it, snackbar, back) }
            is ComputerPlace.Settings -> There(computers, p.id, list) { ServerSettingsPage(model, it, p, snackbar, back) }
            is ComputerPlace.Pair -> There(computers, p.id, list) { ServerPairPage(computers, it, snackbar, back) }
            is ComputerPlace.Invite -> There(computers, p.id, list) { ServerInvitePage(model, it, snackbar, back) }
            is ComputerPlace.Gateway -> There(computers, p.id, list) { GatewayDevicePage(model, it, snackbar, back) }
            is ComputerPlace.Client -> There(computers, p.id, list) { VpnClientPage(model, it, p.vpn, snackbar, back) }
            is ComputerPlace.Page -> There(computers, p.id, list) { PageThere(computers, it, p.page, snackbar, back) }
            is ComputerPlace.Editor -> There(computers, p.id, list) { EditorThere(computers, it, p.editing, snackbar, back) }
        }
    }
}

/** A page about a computer, while it is known; what it shows is read again every two seconds. */
@Composable
private fun There(computers: ComputersModel, id: String, @Suppress("UNUSED_PARAMETER") list: List<Computer>?, page: @Composable (ComputerModel) -> Unit) {
    val there = computers.model(id)
    if (there == null) {
        LaunchedEffect(id) { computers.show(emptyList()) }
        return
    }
    val place = computers.pages.value.lastOrNull()
    Polling(there, place) {
        there.refresh(
            settings = place is ComputerPlace.Page || place is ComputerPlace.Editor,
            activity = place is ComputerPlace.Page && place.page == ComputerPage.ACTIVITY,
        )
        if (place !is ComputerPlace.Of && place !is ComputerPlace.Page && place !is ComputerPlace.Editor) there.refreshServer()
    }
    page(there)
}

/** Opens the page a picture shows, once the sample computers are there. */
@Composable
private fun OpenSample(computers: ComputersModel, sample: String) {
    var opened by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (opened) return@LaunchedEffect
        opened = true
        computers.refresh()
        val id = computers.list.value?.firstOrNull()?.id ?: return@LaunchedEffect
        val there = computers.model(id) ?: return@LaunchedEffect
        val server = listOf(ComputerPlace.Of(id), ComputerPlace.Server(id))
        ComputerPage.entries.firstOrNull { sample == "computers-" + it.name.lowercase() }?.let {
            return@LaunchedEffect computers.show(server.take(1) + ComputerPlace.Page(id, it))
        }
        when (sample) {
            "computers-computer" -> computers.show(server.take(1))
            "computers-server" -> computers.show(server)
            "computers-add" -> computers.show(listOf(ComputerPlace.Add()))
            "computers-pair" -> computers.show(server + ComputerPlace.Pair(id))
            "computers-settings" -> {
                there.refreshServer()
                there.server.value?.config?.let { computers.show(server + ComputerPlace.Settings(id, ServerSettings(it))) }
            }
            "computers-client" -> {
                there.addClient(ServerVpn.WIREGUARD, tr("Tablet"), "home.example.org") {}
                computers.show(server + ComputerPlace.Client(id, ServerVpn.WIREGUARD))
            }
        }
    }
}

@Composable
private fun ComputersList(computers: ComputersModel, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val list by computers.list.collectAsStateWithLifecycle()
    val problem by computers.problem.collectAsStateWithLifecycle()
    EditorPage(tr("Computers"), snackbar, canSave = false, onSave = null, onBack = onDone) {
        val all = list
        when {
            all == null && problem != null -> WarningLine(problem ?: "")
            all == null -> Waiting(tr("Reading the list\u2026"))
            all.isEmpty() -> Note(tr("No computer yet."))
            else -> Group {
                all.forEachIndexed { i, c ->
                    GroupItem(index = i, count = all.size, title = c.name, supporting = c.addr, onClick = { computers.open(ComputerPlace.Of(c.id)) })
                }
            }
        }
        FilledTonalButton(onClick = { computers.open(ComputerPlace.Add()) }, enabled = all != null, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Add a computer")) }
        Note(tr("Manage Snake on a Mac, a Windows PC or a Linux computer on the same network, as you manage a router. On the computer, open Computers in Snake first and switch on that other devices may manage it."))
    }
}

/** A computer's name on this phone and its address, or the way off the list. */
@Composable
private fun ComputerEditor(model: AppModel, computer: Computer, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val computers = model.computers
    var name by rememberDraft(model.drafts, "computer.name.${computer.id}") { computer.name }
    var addr by rememberDraft(model.drafts, "computer.addr.${computer.id}") { computer.addr }
    var removing by rememberSaveable { mutableStateOf(false) }
    val next = computer.copy(name = name.trim(), addr = addr.trim())
    EditorPage(
        tr("Edit computer"), snackbar, canSave = next.name.isNotEmpty() && next.addr.isNotEmpty(),
        onSave = {
            if (next != computer) computers.change(next)
            onBack()
        },
        onBack = leaving(model.drafts, "computer.${computer.id}", { listOf(name, addr) }, onBack),
    ) {
        Field(tr("Name"), name) { name = it }
        Field(tr("Address"), addr, placeholder = "192.168.1.20:7446", keyboard = KeyboardType.Uri) { addr = it }
        Note(tr("The name is only for this phone. Change the address when the computer got another one on the network."))
        OutlinedButton(onClick = { removing = true }, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Remove this computer")) }
    }
    if (removing) {
        Confirm(
            tr("Remove \u201c{0}\u201d?", computer.name),
            tr("This phone can no longer manage it, until you pair again. It also stays on that computer's list of devices: remove it there too."),
            tr("Remove"), { removing = false },
        ) {
            computers.remove(computer)
            computers.show(emptyList())
        }
    }
}

/** Shown in place of a computer's page while it cannot be reached. */
@Composable
internal fun ComputerMissing(there: ComputerModel) {
    val problem by there.problem.collectAsStateWithLifecycle()
    problem?.let {
        Text(tr("Cannot reach {0}", there.here), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 16.dp))
        WarningLine(it)
    } ?: Waiting(tr("Connecting to {0}\u2026", there.here))
}

/** One computer: its state, its tunnels and the way to its pages. */
@Composable
private fun OverviewThere(computers: ComputersModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val computer by there.computer.collectAsStateWithLifecycle()
    val status by there.status.collectAsStateWithLifecycle()
    val policies by there.policies.collectAsStateWithLifecycle()
    val restarting by there.pages.restarting.collectAsStateWithLifecycle()
    val checking by there.pages.checking.collectAsStateWithLifecycle()
    var path by rememberSaveable(stateSaver = ShownPathSaver) { mutableStateOf<ShownPath?>(null) }
    path?.let { PathDialog(there.pages, it) { path = null } }
    EditorPage(computer.name, snackbar, canSave = false, onSave = null, onBack = onBack) {
        val s = status
        if (s == null) {
            ComputerMissing(there)
        } else {
            if (!s.router) PauseRow(there, s) else if (!s.running) Note(tr("Snake is off on {0}.", there.here))
            // An older Snake, and one that is off, lets others see its server only.
            val all = s.configRevision != null
            val pages = if (all) ComputerPage.entries else emptyList()
            Group(Modifier.padding(top = 12.dp)) {
                val count = if (s.router) 1 else pages.size + if (all) 3 else 2
                pages.forEachIndexed { i, page ->
                    GroupItem(index = i, count = count, title = page.title, onClick = { computers.open(ComputerPlace.Page(computer.id, page)) })
                }
                if (!s.router) {
                    GroupItem(
                        index = pages.size, count = count, title = tr("Snake Server"), supporting = tr("The devices that connect through {0}", there.here),
                        onClick = { computers.open(ComputerPlace.Server(computer.id)) },
                    )
                }
                if (all) {
                    GroupItem(
                        index = pages.size + 1, count = count, title = tr("Diagnostics"), supporting = tr("Look up a name in DNS, and read what Snake did lately."),
                        onClick = { computers.open(ComputerPlace.Editor(computer.id, Editing.OfDiagnostics)) },
                    )
                }
                GroupItem(index = count - 1, count = count, title = tr("Version"), supporting = s.version)
            }
            val list = policies
            if (!all && s.running) {
                Note(
                    if (s.router) tr("This is a router. Everything else is set on its own page.")
                    else tr("Update Snake there to change its policies and tunnels and see its activity from this phone."),
                )
                SectionTitle(tr("Policies"))
            }
            when {
                all || !s.running -> {}
                list == null -> Waiting(tr("Reading its policies\u2026"))
                list.isEmpty() -> Note(tr("No policies."))
                else -> Group {
                    list.forEachIndexed { i, p ->
                        GroupItem(
                            index = i, count = list.size, title = p.name, supporting = p.detail,
                            supportingIcon = protocolIconSlot(protocolNamedIn(p.detail), 16.dp),
                            trailing = { Switch(checked = p.on, onCheckedChange = { there.switchPolicy(p, it) }) },
                        )
                    }
                }
            }
            if (s.tunnels.isNotEmpty()) {
                SectionTitle(tr("Tunnels"))
                Group {
                    s.tunnels.forEachIndexed { i, t ->
                        val state = if (s.router && !s.running) tr("Off") else t.stateText(t.id in restarting)
                        GroupItem(
                            index = i, count = s.tunnels.size, title = t.label,
                            supporting = listOfNotNull(state, t.healthText(t.id in checking)).joinToString("\n"),
                            supportingIcon = protocolIconSlot(protocolNamedIn(state), 16.dp),
                            trailing = if (t.canRestart && !s.router) {
                                {
                                    TunnelMenu(
                                        t.label,
                                        restart = t.id !in restarting && !t.isRestarting,
                                        check = t.running && t.id !in checking,
                                        onRestart = { there.pages.restartTunnel(t.id, t.label) },
                                        onCheck = { there.pages.checkTunnel(t.id, t.label) },
                                        onPath = { path = ShownPath.ofTunnel(t.id, t.label) },
                                    )
                                }
                            } else {
                                null
                            },
                        )
                    }
                }
            }
        }
        // Also while it cannot be reached: its address may have changed.
        OutlinedButton(onClick = { computers.open(ComputerPlace.Edit(computer)) }, modifier = Modifier.padding(top = 16.dp)) { Text(tr("Name and address")) }
    }
}

/** One of the pages this phone has for itself too, of a computer. */
@Composable
private fun PageThere(computers: ComputersModel, there: ComputerModel, page: ComputerPage, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val model = there.pages
    val computer by there.computer.collectAsStateWithLifecycle()
    val state by there.status.collectAsStateWithLifecycle()
    val loaded by model.loaded.collectAsStateWithLifecycle()
    val config by model.config.collectAsStateWithLifecycle()
    val problem by there.settingsProblem.collectAsStateWithLifecycle()
    fun edit(e: Editing) = computers.open(ComputerPlace.Editor(computer.id, e))
    val status = state
    // Never with settings that were not read: a change of an empty list would be saved.
    val ready = status?.configRevision != null && loaded
    BackHandler { onBack() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(model.title(page.title), maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) } },
                actions = {
                    if (ready && status != null && page == ComputerPage.POLICIES) ProfileSwitcher(model, config, status) { edit(Editing.OfProfiles) }
                },
            )
        },
        floatingActionButton = {
            val (text, new) = when (page) {
                ComputerPage.POLICIES -> tr("New policy") to Editing.OfPolicy(null)
                ComputerPage.EXITS -> tr("Add tunnel") to Editing.OfTunnel(null)
                else -> return@Scaffold
            }
            if (ready) ExtendedFloatingActionButton(text = { Text(text) }, icon = { Icon(Icons.Filled.Add, contentDescription = null) }, onClick = { edit(new) })
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            val why = problem
            when {
                status == null -> ComputerMissing(there)
                status.configRevision == null -> Note(
                    if (status.running) tr("Update Snake on {0} to change its settings and see its activity from this phone.", there.here)
                    else tr("Snake is off on {0}. Its settings can be changed from here while it is on.", there.here),
                )
                !loaded -> if (why != null) WarningLine(why) else Waiting(tr("Reading its settings\u2026"))
                else -> when (page) {
                    ComputerPage.POLICIES -> PoliciesScreen(
                        config, status, model,
                        onProfiles = { edit(Editing.OfProfiles) },
                        onLists = { edit(Editing.OfLists) },
                        onEdit = { edit(Editing.OfPolicy(it)) },
                        onFolder = { edit(Editing.OfFolder(it, false)) },
                        onDefault = { edit(Editing.OfSettings) },
                    )
                    ComputerPage.EXITS -> ExitsScreen(config, status, model, onExit = { edit(Editing.OfExit(it)) }) { edit(Editing.OfTunnel(it)) }
                    ComputerPage.ROUTERS -> RouterScreen(config, status, routing = status.running, model, onRouter = { edit(Editing.OfRouter(it)) }, onFollow = { edit(Editing.OfFollow(it)) }, onComputers = {})
                    ComputerPage.ACTIVITY -> {
                        val records by model.records.collectAsStateWithLifecycle()
                        ActivityScreen(records, routing = status.running, model) { openWith(it, model.drafts) { e -> edit(e) } }
                    }
                }
            }
        }
    }
}

/** An editor of a computer's settings. It stays while the connection is lost: what was typed is not. */
@Composable
private fun EditorThere(computers: ComputersModel, there: ComputerModel, e: Editing, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val loaded by there.pages.loaded.collectAsStateWithLifecycle()
    val id = there.computer.value.id
    if (!loaded) return EditorPage(there.computer.value.name, snackbar, canSave = false, onSave = null, onBack = onBack) { ComputerMissing(there) }
    EditorOf(
        there.pages, e, snackbar,
        open = { computers.open(ComputerPlace.Editor(id, it)) },
        replace = { computers.show(computers.pages.value.dropLast(1) + ComputerPlace.Editor(id, it)) },
        back = onBack,
    )
}

private val PAUSE_THERE get() = tr("Every app there goes out directly, kill switches too")

@Composable
private fun PauseRow(there: ComputerModel, s: Status) {
    val paused = s.paused
    if (!s.running) {
        Note(tr("Snake is off on {0}.", there.here))
    } else if (paused != null) {
        Text(paused.text(), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 16.dp, top = 12.dp))
        Note(sentence(PAUSE_THERE))
        Button(onClick = { there.pages.resume() }) { Text(tr("Resume")) }
    } else {
        var menu by remember { mutableStateOf(false) }
        Box(Modifier.padding(top = 12.dp)) {
            OutlinedButton(onClick = { menu = true }) { Text(tr("Pause")) }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                Text(
                    PAUSE_THERE,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
                PAUSE_CHOICES.forEach { (minutes, label) ->
                    DropdownMenuItem(text = { Text(label) }, onClick = {
                        menu = false
                        there.pages.pause(minutes)
                    })
                }
            }
        }
    }
}

// Shared by these pages and the Server page (Server.kt)

@Composable
internal fun Waiting(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
        Spacer(Modifier.width(10.dp))
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Something that waits for the person; nothing is wrong. */
@Composable
internal fun NoticeLine(text: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        Icon(Icons.Filled.Info, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
internal fun WarningLine(text: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        Icon(Icons.Filled.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(20.dp))
        Text(sentence(text), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
internal fun Field(label: String, value: String, placeholder: String = "", keyboard: KeyboardType = KeyboardType.Text, enabled: Boolean = true, onChange: (String) -> Unit) {
    Spacer(Modifier.height(8.dp))
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = if (placeholder.isEmpty()) null else { { Text(placeholder) } },
        singleLine = true,
        enabled = enabled,
        keyboardOptions = KeyboardOptions(keyboardType = keyboard),
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
internal fun Confirm(title: String, text: String, yes: String, onClose: () -> Unit, onYes: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = {
                onClose()
                onYes()
            }) { Text(yes) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(tr("Cancel")) } },
    )
}
