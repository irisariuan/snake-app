package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Computer
import com.ariuan.snake.ComputerModel
import com.ariuan.snake.ComputerPlace
import com.ariuan.snake.Config
import com.ariuan.snake.DeviceCard
import com.ariuan.snake.Editing
import com.ariuan.snake.ExitKind
import com.ariuan.snake.Status
import com.ariuan.snake.find
import com.ariuan.snake.following
import com.ariuan.snake.forgetRouter
import com.ariuan.snake.label
import com.ariuan.snake.tr
import com.ariuan.snake.usingRouter
import com.ariuan.snake.whatForgettingDoes

// The routers and computers this phone uses, each once with all that it is
// to this phone (as mac/Sources/Snake/DevicesPage.swift).

@Composable
fun DevicesScreen(config: Config, status: Status, routing: Boolean, model: AppModel, open: (ComputerPlace) -> Unit) {
    val computers = model.computers
    val list by computers.list.collectAsStateWithLifecycle()
    val problem by computers.problem.collectAsStateWithLifecycle()
    Polling { computers.refresh() }
    LaunchedEffect(list?.map { it.id }) { computers.ask() }
    val cards = remember(config, list) { DeviceCard.all(config, list.orEmpty()) }
    var query by rememberSaveable { mutableStateOf("") }
    // With one there is nothing to search.
    val shown = if (cards.size < 2) cards else cards.filter { it.matches(query) }
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
    ) {
        SectionTitle(tr("Routers and computers"))
        if (cards.size > 1) SearchField(query, Modifier.fillMaxWidth().padding(bottom = 8.dp)) { query = it }
        when {
            cards.isEmpty() && list != null -> Note(tr("No router or computer yet."))
            cards.isEmpty() && problem == null -> Waiting(tr("Reading the list\u2026"))
            shown.isEmpty() && cards.isNotEmpty() -> Note(tr("Nothing matches \u201c{0}\u201d.", query.trim()))
        }
        Group {
            shown.forEachIndexed { i, card ->
                GroupItem(
                    index = i, count = shown.size, title = card.name,
                    supporting = listOf(card.line(status, config), card.labels).filter { it.isNotEmpty() }.joinToString("\n"),
                    onClick = { open(ComputerPlace.Device(card.ids.first())) },
                )
            }
        }
        problem?.let { WarningLine(it) }
        FilledTonalButton(onClick = { open(ComputerPlace.Add()) }, enabled = list != null, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Pair a device")) }
        Note(tr("Each device is here once. Open it to choose what it does for this phone: exits through it, a tunnel to it, managing it."))
        when {
            !config.watchesRouters -> LookForRouter(model, config)
            // The router of this network has its card once it is saved.
            status.home.state != "home" -> {
                RouterHome(model, config, status, routing)
                RouterOffers(config, status.home)
            }
        }
    }
}

/** One router or computer: what it does for this phone, and its own pages when this phone manages it. */
@Composable
internal fun DevicePage(model: AppModel, config: Config, place: ComputerPlace.Device, list: List<Computer>?, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val computers = model.computers
    val status by model.status.collectAsStateWithLifecycle()
    var ids by remember { mutableStateOf(place.ids) }
    val card = remember(config, list, ids) { DeviceCard.all(config, list.orEmpty()).find(ids) }
    val there = card?.computer?.let { computers.model(it.id) }
    LaunchedEffect(card?.ids, list == null) {
        if (card != null) {
            ids = card.ids
            place.ids = card.ids
        } else if (list != null) {
            onBack()
        }
    }
    Polling(there) {
        computers.refresh()
        there?.refresh()
    }
    EditorPage(card?.name ?: tr("Devices"), snackbar, canSave = false, onSave = null, onBack = onBack) {
        if (card == null) {
            Waiting(tr("Reading the list\u2026"))
            return@EditorPage
        }
        val here = card.isHere(status)
        val about = listOfNotNull(tr("Kind") to card.kind, card.computer?.let { tr("Address") to it.addr })
        Group(Modifier.padding(top = 12.dp)) {
            about.forEachIndexed { i, (title, text) -> GroupItem(index = i, count = about.size, title = title, supporting = text) }
        }
        Uses(model, config, status, card, there)
        if (there != null) ComputerSections(computers, there)
        if (here) {
            RouterHome(model, config, status, routing = true)
            CopyPolicies(model)
            RouterOffers(config, status.home)
        }
        Ends(model, config, status, card)
    }
}

/** What it does for this phone: each use is there or can be added. */
@Composable
private fun Uses(model: AppModel, config: Config, status: Status, card: DeviceCard, there: ComputerModel?) {
    val computers = model.computers
    val context = LocalContext.current
    val joining by computers.joining.collectAsStateWithLifecycle()
    val theirs = there?.status?.collectAsStateWithLifecycle()?.value
    val own = { e: Editing -> computers.open(ComputerPlace.Own(e)) }
    val router = card.router
    val computer = card.computer
    SectionTitle(tr("For this phone"))
    if (router != null) {
        val exits = config.exits.filter { it.kind == ExitKind.ROUTER && it.router == router.key }
        if (exits.isEmpty()) Note(tr("No exit goes through it yet. Choose this router in a policy, or add an exit for it."))
        else ExitList(model, config, exits) { own(Editing.OfExit(it)) }
    }
    val canFollow = knows(model, "follow_router")
    val rows = buildList<Triple<String, String, (() -> Unit)?>> {
        if (router != null) {
            add(
                Triple(
                    tr("Follow its policies"),
                    if (!canFollow) older() else status.following(router.key)?.text ?: tr("They become a profile here and change when they change there"),
                    if (canFollow) ({ own(Editing.OfFollow(router.key)) }) else null,
                ),
            )
        } else if (computer != null && computer.router && computer.routerKey.isNotEmpty() && config.useExits) {
            // Its key came from the router itself, which was paired by
            // icons: there is no fingerprint to compare.
            add(
                Triple(tr("Use it in exits"), tr("Policies can then go through its tunnels")) {
                    model.save(model.config.value.usingRouter(computer)) { ok -> if (ok) model.checkHome() }
                },
            )
        }
        card.tunnels.forEach { t ->
            val state = status.tunnels.firstOrNull { it.id == t.id }?.stateText(false) ?: tr("Off")
            add(Triple(t.label, state) { own(Editing.OfTunnel(t.id)) })
        }
        // An older Snake does not say which tunnel ends at it.
        if (card.tunnels.isEmpty() && computer != null && computer.system.isNotEmpty() && !card.isRouter && theirs?.configRevision != null) {
            val busy = computer.id in joining
            add(
                Triple(
                    tr("Use it as a tunnel"),
                    if (busy) tr("Adding\u2026") else tr("Connections go out from there, through its Snake Server"),
                    if (busy) null else ({ model.useAsTunnel(there, deviceName(model, context)) }),
                ),
            )
        }
        // Exits away from its network use only the tunnel chosen for it.
        if (router != null && config.tunnels.none { it.id == router.tunnel }) {
            add(Triple(tr("Choose a tunnel"), tr("Without one, exits go through it only on its own network")) { own(Editing.OfRouter(router.key)) })
        }
        if (computer == null) add(Triple(tr("Pair to manage"), tr("Its policies and state are then here too")) { computers.open(ComputerPlace.Add()) })
    }
    Group(Modifier.padding(top = 8.dp)) {
        rows.forEachIndexed { i, (title, text, action) -> GroupItem(index = i, count = rows.size, title = title, supporting = text, onClick = action) }
    }
    if (router == null && computer?.router == true && !config.useExits) ExitsNote(model, config)
    if (computer == null) Note(tr("To manage a router, first turn on the experiment \u201cManage the router from the Snake Apps\u201d on its Snake page."))
}

/** Its names, and the way to end what it is to this phone. */
@Composable
private fun Ends(model: AppModel, config: Config, status: Status, card: DeviceCard) {
    val computers = model.computers
    var forgetting by rememberSaveable { mutableStateOf(false) }
    var removing by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.padding(top = 16.dp)) {
        card.router?.let { r ->
            OutlinedButton(onClick = { computers.open(ComputerPlace.Own(Editing.OfRouter(r.key))) }) { Text(tr("Name, group and tunnel")) }
            OutlinedButton(onClick = { forgetting = true }) { Text(tr("Forget this router"), color = MaterialTheme.colorScheme.error) }
        }
        // Also while it cannot be reached: its address may have changed.
        card.computer?.let { c ->
            OutlinedButton(onClick = { computers.open(ComputerPlace.Edit(c)) }) { Text(tr("Name and address")) }
            OutlinedButton(onClick = { removing = true }) { Text(tr("Stop managing it"), color = MaterialTheme.colorScheme.error) }
        }
    }
    card.router?.takeIf { forgetting }?.let { r ->
        Confirm(
            tr("Forget the router \u201c{0}\u201d?", r.label), config.whatForgettingDoes(r.key, followed = status.following(r.key) != null),
            tr("Forget"), { forgetting = false },
        ) { model.save(model.config.value.forgetRouter(r.key)) { ok -> if (ok) model.checkHome() } }
    }
    card.computer?.takeIf { removing }?.let { c ->
        Confirm(
            tr("Stop managing \u201c{0}\u201d?", c.name),
            tr("This phone can no longer manage it, until you pair again. It also stays on that computer's list of devices: remove it there too."),
            tr("Stop managing"), { removing = false },
        ) { computers.remove(c) }
    }
}
