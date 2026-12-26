package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.AlertDialog
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.FollowDetail
import com.ariuan.snake.FollowInfo
import com.ariuan.snake.FollowStatus
import com.ariuan.snake.Origin
import com.ariuan.snake.Policy
import com.ariuan.snake.Status
import com.ariuan.snake.asking
import com.ariuan.snake.capital
import com.ariuan.snake.following
import com.ariuan.snake.mayEdit
import com.ariuan.snake.notFollowing
import com.ariuan.snake.policiesFrom
import com.ariuan.snake.profile
import com.ariuan.snake.routerName
import com.ariuan.snake.routerTunnelLabel
import com.ariuan.snake.said
import com.ariuan.snake.stopFollowing
import com.ariuan.snake.tr
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

// Following a router (Follow.kt), as mac/Sources/SnakeKit/FollowViews.swift.

internal fun older() = tr("The Snake that runs the policies is older and cannot follow a router. Update it first.")

/** The saved routers, and whether their policies are followed. */
@Composable
internal fun FollowRows(model: AppModel, config: Config, status: Status, onFollow: (String) -> Unit) {
    if (config.routers.isEmpty()) return
    val knows = knows(model, "follow_router")
    SectionTitle(tr("Follow a router"))
    Group {
        config.routers.forEachIndexed { i, r ->
            GroupItem(
                index = i,
                count = config.routers.size,
                title = r.label,
                supporting = status.following(r.key)?.text ?: tr("Not followed"),
                onClick = if (knows) ({ onFollow(r.key) }) else null,
            )
        }
    }
    Note(
        if (!knows) older()
        else tr("{0} can use the policies of a router as a profile of its own, also away from the router. When they change on the router, they change here too.", model.here.replaceFirstChar { it.uppercase() }),
    )
}

/** One router: asking to follow it, and what it is to this device. */
@Composable
internal fun FollowPage(model: AppModel, config: Config, status: Status, key: String, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val router = config.savedRouter(key)
    if (router == null) {
        // Forgotten meanwhile.
        LaunchedEffect(Unit) { onDone() }
        return
    }
    val context = LocalContext.current
    var name by rememberSaveable { mutableStateOf(deviceName(model, context)) }
    var info by remember { mutableStateOf<FollowInfo?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var stopping by rememberSaveable { mutableStateOf(false) }
    // How many of its own changes wait: what is read meanwhile is older.
    var waiting by remember { mutableIntStateOf(0) }
    // Whether the page is still there to say what was refused.
    val life = remember { booleanArrayOf(true) }
    DisposableEffect(Unit) { onDispose { life[0] = false } }
    val calls by model.followCalls.collectAsState()
    LaunchedEffect(status.follows, calls) {
        if (waiting > 0) return@LaunchedEffect
        val new = model.following()
        if (new != null && waiting == 0) info = new
    }

    /** Shows these as the policies made their own. */
    fun show(own: List<FollowDetail.Own>) {
        info = info?.let { i -> i.copy(follows = i.follows.map { if (it.router == key) it.copy(own = own) else it }) }
    }

    /** Sends a change; the page says why it was refused, after undo. */
    fun send(path: String, body: JSONObject, expected: (Status) -> Status = { it }, undo: () -> Unit = {}, change: ((Config) -> Config)? = null) {
        problem = null
        waiting++
        model.follow(path, body.put("router", key), expected, change) { why ->
            waiting--
            if (why != null) undo()
            when {
                why == null -> {}
                life[0] -> problem = why
                else -> model.followRefused(why)
            }
        }
    }

    // Asked again, "" keeps the name it asked with before.
    fun ask() = send("", JSONObject().put("name", if (status.following(key) == null) name.trim() else ""), { it.asking(key) })
    fun stop(remove: Boolean) =
        send("/stop", JSONObject().put("remove", remove), { it.notFollowing(key) }) { it.stopFollowing(key, remove) }

    val f = status.following(key)
    val detail = info?.of(key)
    EditorPage(title = router.label, snackbar = snackbar, canSave = false, onSave = null, onBack = onDone) {
        problem?.let { WarningLine(it) }
        if (f == null) {
            Asking(name, { name = it }, enabled = knows(model, "follow_router"), ask = ::ask)
            return@EditorPage
        }
        FollowState(f, info, info?.name?.ifEmpty { null } ?: name, ::ask)
        val profile = config.profile(f.profile)
        if (profile != null) {
            SectionTitle(tr("Profile"))
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 16.dp)) {
                val running = status.profile?.id == profile.id
                Text(if (running) tr("{0} (running)", profile.name) else profile.name, modifier = Modifier.weight(1f))
                if (!running) FilledTonalButton(onClick = { model.pickProfile(profile.id) }) { Text(tr("Use now")) }
            }
            SwitchRow(tr("Default profile"), tr("Runs where no linked router is found and nothing is picked by hand."), config.defaultProfile == profile.id) { on ->
                model.save(model.config.value.copy(defaultProfile = if (on) profile.id else 0))
            }
        }
        if (f.profile != 0) {
            if (detail != null && detail.tunnels.isNotEmpty()) {
                TunnelsHere(model, config, detail, through = router.tunnel.isNotEmpty()) { tunnel, choice ->
                    val new = detail.choosing(tunnel, choice)
                    info = info?.let { i -> i.copy(follows = i.follows.map { if (it.router == key) new else it }) }
                    send("/tunnels", JSONObject().put("tunnels", JSONObject(new.choices)))
                }
            }
            TheirPolicies(config.policiesFrom(key), detail)
            val own = detail?.own.orEmpty()
            MadeOwn(own) { p ->
                show(own - p)
                send("/back", JSONObject().put("id", p.id), undo = { show(own) })
            }
        }
        Spacer(Modifier.height(16.dp))
        OutlinedButton(onClick = { if (f.profile == 0) stop(true) else stopping = true }) {
            Text(if (f.profile == 0) tr("Stop asking") else tr("Stop following…"), color = MaterialTheme.colorScheme.error)
        }
    }
    if (stopping) {
        AlertDialog(
            onDismissRequest = { stopping = false },
            title = { Text(tr("Stop following \u201c{0}\u201d?", router.label)) },
            text = { Text(tr("Changes on the router no longer arrive here.")) },
            confirmButton = {
                TextButton(onClick = {
                    stopping = false
                    stop(false)
                }) { Text(tr("Keep its policies as my own")) }
                TextButton(onClick = {
                    stopping = false
                    stop(true)
                }) { Text(tr("Remove its policies"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { stopping = false }) { Text(tr("Cancel")) } },
        )
    }
}

@Composable
private fun Asking(name: String, onName: (String) -> Unit, enabled: Boolean, ask: () -> Unit) {
    OutlinedTextField(
        value = name,
        onValueChange = onName,
        label = { Text(tr("Name of this device")) },
        singleLine = true,
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 12.dp),
    )
    Note(tr("The router's owner sees this name and allows the device on the router's Snake page, under Policies. The device must be on the router's network, or have a tunnel to the router."))
    Button(onClick = ask, enabled = enabled && name.isNotBlank()) { Text(tr("Follow this router")) }
    if (!enabled) Note(older())
    SectionTitle(tr("What happens"))
    Note(tr("The router's policies become a profile here. You choose when it runs."))
    Note(tr("When they change on the router, they change here too."))
    Note(tr("The router's tunnel keys are not copied. A tunnel of the same name here is used instead; without one, the traffic goes through the router or is blocked, never out directly."))
}

private fun Instant.shown(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT))

@Composable
private fun FollowState(f: FollowStatus, info: FollowInfo?, name: String, ask: () -> Unit) {
    val code = info?.code.orEmpty()
    if (f.isWaiting && code.isNotEmpty()) {
        SectionTitle(tr("Code"))
        SelectionContainer {
            Text(code, style = MaterialTheme.typography.headlineMedium, fontFamily = FontFamily.Monospace, modifier = Modifier.padding(horizontal = 16.dp))
        }
    }
    SectionTitle(tr("State"))
    Group {
        val rows = buildList {
            add(tr("State") to f.text)
            f.checked?.let { add(tr("Last checked") to it.shown()) }
            f.changed?.let { add(tr("Last change") to it.shown()) }
            if (f.profile != 0 && f.state == FollowStatus.OK) add(tr("Changes from here") to if (f.mayEdit) tr("Allowed") else tr("Not allowed"))
        }
        rows.forEachIndexed { i, (title, text) -> GroupItem(index = i, count = rows.size, title = title, supporting = text) }
    }
    if (f.problem.isNotEmpty()) WarningLine(capital(f.problem))
    when {
        f.isWaiting -> Note(tr("Open the router's Snake page, go to Policies and allow \u201c{0}\u201d if it shows the same code.", name))
        f.state == FollowStatus.OK -> Note(
            if (f.mayEdit) tr("You can edit the router's policies here. A change is saved on the router and then applies to every device there.")
            else tr("The policies can be changed on the router only. To change them from here too, allow it for this device on the router's Snake page, under Policies."),
        )
        f.state == FollowStatus.REFUSED && f.profile != 0 -> Note(tr("The policies stay as they were last, and get no more changes from the router."))
    }
    if (!f.isWaiting && f.state != FollowStatus.OK) FilledTonalButton(onClick = ask) { Text(tr("Ask again")) }
}

/** What this device uses for each tunnel of the router. through: a tunnel of it reaches the router. */
@Composable
private fun TunnelsHere(model: AppModel, config: Config, detail: FollowDetail, through: Boolean, choose: (String, String) -> Unit) {
    fun called(now: String) = when (now) {
        FollowDetail.VIA -> tr("Through the router")
        FollowDetail.BLOCK -> tr("Blocked")
        else -> config.tunnelName(now)
    }
    SectionTitle(tr("The router's tunnels here"))
    detail.tunnels.forEach { t ->
        Text(routerTunnelLabel(t.id, t.name), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
        val options = buildList {
            add("" to tr("Automatic: {0}", called(t.now)))
            config.tunnels.forEach { add(it.id to config.tunnelName(it.id)) }
            if (through || t.choice == FollowDetail.VIA) add(FollowDetail.VIA to tr("Through the router"))
            add(FollowDetail.BLOCK to tr("Blocked"))
        }
        Choice(options, t.choice) { if (it != t.choice) choose(t.id, it) }
    }
    Note(tr("Choose what {0} uses for each tunnel of the router. Automatic: its tunnel of the same name, else through the router when it has a tunnel to it, else the traffic is blocked. On the router's own network, the router carries the traffic.", model.here))
}

@Composable
private fun TheirPolicies(policies: List<Policy>, detail: FollowDetail?) {
    SectionTitle(tr("Its policies"))
    if (policies.isEmpty()) Note(tr("The router has no policy for this device."))
    Group {
        policies.forEachIndexed { i, p ->
            val notes = detail?.policies?.firstOrNull { it.id == p.id }?.notes.orEmpty()
            GroupItem(index = i, count = policies.size, title = p.name, supporting = notes.joinToString("\n") { said(it) }.ifEmpty { null })
        }
    }
    when (val n = detail?.others ?: 0) {
        0 -> {}
        1 -> Note(tr("1 more policy of the router is for other devices, so it is not here."))
        else -> Note(tr("{0} more policies of the router are for other devices, so they are not here.", n))
    }
}

/** The router's policies that the person made their own here. */
@Composable
private fun MadeOwn(own: List<FollowDetail.Own>, back: (FollowDetail.Own) -> Unit) {
    if (own.isEmpty()) return
    SectionTitle(tr("Made your own"))
    Group {
        own.forEachIndexed { i, p ->
            GroupItem(index = i, count = own.size, title = p.name, trailing = { TextButton(onClick = { back(p) }) { Text(tr("Bring back")) } })
        }
    }
    Note(tr("Your own policy is used instead of each of these. If you bring one back, it follows the router again, beside your own."))
}

/** Asks how a followed policy becomes the person's own, each time. done: an answer was sent. */
@Composable
internal fun MakeOwnDialog(model: AppModel, p: Policy, onDismiss: () -> Unit, done: () -> Unit = {}) {
    fun make(keep: Boolean) {
        model.makeOwn(p, keep)
        onDismiss()
        done()
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Make \u201c{0}\u201d your own?", p.name)) },
        text = {
            // It scrolls on a small screen or with large text.
            Text(
                tr("You can edit and move your own policy, and it no longer changes with the router. If it replaces the router's, you can bring that one back in the settings of the router's folder. If you keep both, the router's is switched off here. On the router's own network the router still decides, until you choose another exit for it."),
                modifier = Modifier.verticalScroll(rememberScrollState()),
            )
        },
        confirmButton = {
            TextButton(onClick = { make(false) }) { Text(tr("Replace the router's here")) }
            TextButton(onClick = { make(true) }) { Text(tr("Keep both")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/**
 * The top of the editor of a followed policy: whose it is, whether it can be
 * changed here, and what of it is not as on the router. edited: something was
 * typed that is not saved. onDone closes the editor.
 */
@Composable
internal fun FollowedNote(model: AppModel, config: Config, status: Status, p: Policy, from: Origin, notes: FollowDetail.Notes?, edited: Boolean, onDone: () -> Unit) {
    var making by rememberSaveable { mutableStateOf(false) }
    if (making) MakeOwnDialog(model, p, { making = false }, onDone)
    Text(tr("From the router \u201c{0}\u201d", config.routerName(from)), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(horizontal = 16.dp))
    notes?.notes?.forEach { Note(said(it)) }
    Note(
        if (status.mayEdit(p)) tr("What you change here is saved on the router, for every device that uses this policy. Its switches are only yours.")
        else tr("Only the router can change this policy. Its switches are yours."),
    )
    if (knows(model, "follow_own")) {
        OutlinedButton(onClick = { making = true }, enabled = !edited, modifier = Modifier.padding(horizontal = 16.dp)) { Text(tr("Make it your own…")) }
        if (edited) Note(tr("Save or cancel your changes first."))
    }
}
