@file:OptIn(ExperimentalMaterial3Api::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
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
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Computer
import com.ariuan.snake.ComputerModel
import com.ariuan.snake.ComputerPlace
import com.ariuan.snake.ComputersModel
import com.ariuan.snake.Config
import com.ariuan.snake.PAUSE_CHOICES
import com.ariuan.snake.ServerSettings
import com.ariuan.snake.ServerVpn
import com.ariuan.snake.Status
import com.ariuan.snake.sentence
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
fun ComputersPages(model: AppModel, config: Config, snackbar: SnackbarHostState, sample: String, onDone: () -> Unit) {
    val computers = model.computers
    val pages by computers.pages.collectAsStateWithLifecycle()
    val list by computers.list.collectAsStateWithLifecycle()
    if (sample.isNotEmpty()) OpenSample(computers, sample)
    val back = { if (pages.isEmpty()) onDone() else computers.back() }
    Polling(pages.isEmpty()) { if (pages.isEmpty()) computers.refresh() }
    // Each page is keyed: the same kind of page of another computer starts afresh.
    key(pages.size, pages.lastOrNull()) {
        when (val p = pages.lastOrNull()) {
            null -> ComputersList(computers, snackbar, onDone)
            is ComputerPlace.Add -> EditorPage("Add a computer", snackbar, canSave = false, onSave = null, onBack = back) {
                SnakeyPairForm(
                    model, config, connectAtOnce = p.atOnce,
                    // Back on the list, with its page opened over it.
                    onAdded = { computers.show(listOf(ComputerPlace.Of(it))) },
                    toManage = true,
                )
            }
            is ComputerPlace.Edit -> ComputerEditor(model, p.computer, snackbar, back)
            is ComputerPlace.Of -> There(computers, p.id, list) { ComputerPage(computers, it, snackbar, back) }
            is ComputerPlace.Server -> There(computers, p.id, list) { ServerPage(computers, it, snackbar, back) }
            is ComputerPlace.Settings -> There(computers, p.id, list) { ServerSettingsPage(model, it, p, snackbar, back) }
            is ComputerPlace.Pair -> There(computers, p.id, list) { ServerPairPage(computers, it, snackbar, back) }
            is ComputerPlace.Invite -> There(computers, p.id, list) { ServerInvitePage(model, it, snackbar, back) }
            is ComputerPlace.Gateway -> There(computers, p.id, list) { GatewayDevicePage(model, it, snackbar, back) }
            is ComputerPlace.Client -> There(computers, p.id, list) { VpnClientPage(model, it, p.vpn, snackbar, back) }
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
    val server = computers.pages.value.lastOrNull() !is ComputerPlace.Of
    Polling(there, server) {
        there.refresh()
        if (server) there.refreshServer()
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
                there.addClient(ServerVpn.WIREGUARD, "Tablet", "home.example.org") {}
                computers.show(server + ComputerPlace.Client(id, ServerVpn.WIREGUARD))
            }
        }
    }
}

@Composable
private fun ComputersList(computers: ComputersModel, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val list by computers.list.collectAsStateWithLifecycle()
    val problem by computers.problem.collectAsStateWithLifecycle()
    EditorPage("Computers", snackbar, canSave = false, onSave = null, onBack = onDone) {
        val all = list
        when {
            all == null && problem != null -> WarningLine(problem ?: "")
            all == null -> Waiting("Reading the list\u2026")
            all.isEmpty() -> Note("No computer yet.")
            else -> Group {
                all.forEachIndexed { i, c ->
                    GroupItem(index = i, count = all.size, title = c.name, supporting = c.addr, onClick = { computers.open(ComputerPlace.Of(c.id)) })
                }
            }
        }
        FilledTonalButton(onClick = { computers.open(ComputerPlace.Add()) }, enabled = all != null, modifier = Modifier.padding(top = 12.dp)) { Text("Add a computer") }
        Note("Manage Snake on a Mac, a Windows PC or a Linux computer on the same network, as you manage a router. On the computer, open Computers in Snake first and switch on that other devices may manage it.")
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
        "Edit computer", snackbar, canSave = next.name.isNotEmpty() && next.addr.isNotEmpty(),
        onSave = {
            if (next != computer) computers.change(next)
            onBack()
        },
        onBack = onBack,
    ) {
        Field("Name", name) { name = it }
        Field("Address", addr, placeholder = "192.168.1.20:7446", keyboard = KeyboardType.Uri) { addr = it }
        Note("The name is only for this phone. Change the address when the computer got another one on the network.")
        OutlinedButton(onClick = { removing = true }, modifier = Modifier.padding(top = 12.dp)) { Text("Remove this computer") }
    }
    if (removing) {
        Confirm(
            "Remove \u201c${computer.name}\u201d?",
            "This phone can no longer manage it, until you pair again. It also stays on that computer's list of devices: remove it there too.",
            "Remove", { removing = false },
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
        Text("Cannot reach ${there.here}", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 16.dp))
        WarningLine(it)
    } ?: Waiting("Connecting to ${there.here}\u2026")
}

/** One computer: its state, its policies' switches, its tunnels and the way to its server. */
@Composable
private fun ComputerPage(computers: ComputersModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val computer by there.computer.collectAsStateWithLifecycle()
    val status by there.status.collectAsStateWithLifecycle()
    val policies by there.policies.collectAsStateWithLifecycle()
    EditorPage(computer.name, snackbar, canSave = false, onSave = null, onBack = onBack) {
        val s = status
        if (s == null) {
            ComputerMissing(there)
        } else {
            PauseRow(there, s)
            Group(Modifier.padding(top = 12.dp)) {
                GroupItem(
                    index = 0, count = 2, title = "Server", supporting = "The devices that connect through ${there.here}",
                    onClick = { computers.open(ComputerPlace.Server(computer.id)) },
                )
                GroupItem(index = 1, count = 2, title = "Version", supporting = s.version)
            }
            SectionTitle("Policies")
            val list = policies
            when {
                list == null -> Waiting("Reading its policies\u2026")
                list.isEmpty() -> Note("No policies.")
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
                SectionTitle("Tunnels")
                Group {
                    s.tunnels.forEachIndexed { i, t ->
                        val state = t.stateText(false)
                        GroupItem(
                            index = i, count = s.tunnels.size, title = t.name.ifEmpty { t.id }, supporting = state,
                            supportingIcon = protocolIconSlot(protocolNamedIn(state), 16.dp),
                            trailing = if (t.canRestart) {
                                { RestartButton(t.name.ifEmpty { t.id }, t.isRestarting) { there.restartTunnel(t.id, t.name.ifEmpty { t.id }) } }
                            } else {
                                null
                            },
                        )
                    }
                }
            }
        }
        // Also while it cannot be reached: its address may have changed.
        OutlinedButton(onClick = { computers.open(ComputerPlace.Edit(computer)) }, modifier = Modifier.padding(top = 16.dp)) { Text("Name and address") }
    }
}

private const val PAUSE_THERE = "Every app there goes out directly, kill switches too"

@Composable
private fun PauseRow(there: ComputerModel, s: Status) {
    val paused = s.paused
    if (!s.running) {
        Note("Snake is off on ${there.here}.")
    } else if (paused != null) {
        Text(paused.text(), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 16.dp, top = 12.dp))
        Note("$PAUSE_THERE.")
        Button(onClick = { there.resume() }) { Text("Resume") }
    } else {
        var menu by remember { mutableStateOf(false) }
        Box(Modifier.padding(top = 12.dp)) {
            OutlinedButton(onClick = { menu = true }) { Text("Pause") }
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
                        there.pause(minutes)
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
        dismissButton = { TextButton(onClick = onClose) { Text("Cancel") } },
    )
}
