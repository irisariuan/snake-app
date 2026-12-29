package com.ariuan.snake.ui

import android.app.Activity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.PairServer
import com.ariuan.snake.SNAKE_SYNC_PREFIX
import com.ariuan.snake.ServerPairing
import com.ariuan.snake.SyncAsk
import com.ariuan.snake.SyncItem
import com.ariuan.snake.SyncJoin
import com.ariuan.snake.SyncModel
import com.ariuan.snake.SyncView
import com.ariuan.snake.controlsShown
import com.ariuan.snake.reason
import com.ariuan.snake.sentence
import com.ariuan.snake.snakeSyncTarget
import com.ariuan.snake.tr
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

// Keeping this phone's policies the same as those of the person's other
// Windows and Android devices (Sync.kt).

/** How the sync goes, in a few words. */
internal fun SyncView.line(): String = when {
    fileError.isNotEmpty() || on && problem.isNotEmpty() -> tr("Needs attention")
    home.isEmpty() || !on -> tr("Off")
    else -> tr("Through \u201c{0}\u201d", home.controlsShown())
}

@Composable
internal fun SyncPage(model: AppModel, sync: SyncModel, snackbar: SnackbarHostState, onChoose: () -> Unit, onDone: () -> Unit) {
    val view by sync.view.collectAsStateWithLifecycle()
    val join by sync.join.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var name by rememberDraft(model.drafts, "sync.name") { deviceName(model, context) }
    var giving by rememberSaveable { mutableStateOf(false) }
    // The key may be gone by the time the page comes back.
    val gives = giving && view?.hasKey == true
    val activity = context as? Activity
    DisposableEffect(sync) {
        // A rotation: the same pairing shows again in a moment.
        onDispose { if (activity?.isChangingConfigurations != true) sync.stopJoining() }
    }
    EditorPage(
        title = if (gives) tr("Add a device") else tr("Sync"),
        snackbar = snackbar,
        canSave = false,
        onSave = null,
        onBack = {
            when {
                join != null -> sync.stopJoining()
                giving -> giving = false
                else -> onDone()
            }
        },
    ) {
        val v = view
        when {
            join != null -> Joining(sync, join!!)
            gives -> GivesKey(sync) { giving = false }
            v == null -> Waiting(tr("Getting ready\u2026"))
            v.fileError.isNotEmpty() -> {
                WarningLine(sentence(v.fileError).controlsShown())
                Note(tr("Nothing is synced until this device is disconnected and paired again. Its policies stay."))
                Disconnect(sync, v)
            }
            v.home.isEmpty() -> FindHome(sync, name, null) { name = it }
            else -> Synced(model, sync, v, name, onName = { name = it }, onChoose = onChoose) { giving = true }
        }
        SyncQuestion(sync)
    }
}

/** This phone syncs, or would if nothing were in the way. */
@Composable
private fun Synced(model: AppModel, sync: SyncModel, v: SyncView, name: String, onName: (String) -> Unit, onChoose: () -> Unit, onGive: () -> Unit) {
    val complaint by sync.complaint.collectAsStateWithLifecycle()
    var anew by rememberSaveable { mutableStateOf(false) }
    val home = v.home.controlsShown()
    SwitchRow(tr("Sync policies"), tr("Through \u201c{0}\u201d", home), v.on) { sync.switch(it) }
    if (v.on) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.padding(vertical = 8.dp)) {
            OutlinedButton(onClick = { sync.syncNow() }, enabled = !v.busy) { Text(if (v.busy) tr("Syncing\u2026") else tr("Sync now")) }
        }
        Note(v.last?.let { tr("Last synced: {0}", it.dayAndTime()) } ?: tr("Not synced yet"))
    }
    if (v.on && v.problem.isNotEmpty()) WarningLine(sentence(v.problem).controlsShown())
    complaint?.let { WarningLine(it) }
    when (v.needs.takeIf { v.on }) {
        SyncView.NEEDS_KEY -> {
            Note(tr("Your devices share their policies locked, and this one does not have the key yet. On a device that syncs already, open Sync and choose \u201cAdd a device\u201d. It then shows icons to enter here."))
            if (v.keyFrom.isNotEmpty()) {
                NoticeLine(tr("\u201c{0}\u201d waits to hand over the key.", v.keyFrom.controlsShown()))
                Button(onClick = { sync.takeKey(name.trim()) }, enabled = name.isNotBlank()) { Text(tr("Enter its icons")) }
            }
            OutlinedButton(onClick = { anew = true }, enabled = !v.busy, modifier = Modifier.padding(top = 8.dp)) { Text(tr("Begin anew\u2026")) }
        }
        SyncView.NEEDS_NEW -> OutlinedButton(onClick = { anew = true }, enabled = !v.busy) { Text(tr("Begin anew\u2026")) }
        SyncView.NEEDS_PAIRING -> FindHome(sync, name, home, onName)
    }
    if (anew) {
        AlertDialog(
            onDismissRequest = { anew = false },
            title = { Text(tr("Replace what your devices share?")) },
            text = { Text(tr("What this device has takes its place. Your other devices keep their policies, but they need the key of this device before they sync again.")) },
            confirmButton = {
                TextButton(onClick = {
                    anew = false
                    sync.beginAnew()
                }) { Text(tr("Begin Anew"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { anew = false }) { Text(tr("Cancel")) } },
        )
    }
    if (v.on && v.hasKey) {
        SectionTitle(tr("Your other devices"))
        FilledTonalButton(onClick = onGive) { Text(tr("Add a device")) }
        Note(tr("First pair the other device with \u201c{0}\u201d. Then this device hands it the key, with which it can read your policies and the tunnels that are saved for all devices.", home))
    }
    if (v.on) {
        ThisDevice(sync, v, onChoose)
        SyncedTunnels(model, sync, v)
    }
    if (v.linkName.isNotEmpty()) Note(tr("\u201c{0}\u201d keeps these devices and iCloud the same.", v.linkName.controlsShown()))
    if (v.notes.isNotEmpty()) {
        SectionTitle(tr("Notes"))
        v.notes.forEach { n ->
            Text(n.text ?: tr("Something changed on two devices at the same time. Update Snake to see what."), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(horizontal = 16.dp).padding(top = 8.dp))
            n.at?.let { Text(it.dayAndTime(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp)) }
        }
        TextButton(onClick = { sync.clearNotes() }) { Text(tr("Clear")) }
    }

    SectionTitle(tr("Home device"))
    var addr by rememberSaveable(v.addr) { mutableStateOf(v.addr) }
    Field(tr("Address of \u201c{0}\u201d", home), addr, "192.168.1.20", KeyboardType.Uri) { addr = it }
    if (addr.trim() != v.addr) FilledTonalButton(onClick = { sync.move(addr.trim()) }, enabled = addr.isNotBlank(), modifier = Modifier.padding(top = 8.dp)) { Text(tr("Use this address")) }
    Note(tr("While \u201c{0}\u201d sleeps or its routing is off, nothing is synced. Changes wait on each device. Away from home, this device reaches it only while Snake is on, through a Snakey or WireGuard tunnel to it that a policy uses.", home))
    What()
    Disconnect(sync, v)
}

/** What goes along, and what does not. */
@Composable
private fun What() = Folded(tr("What is synced")) {
    Note(tr("Policies, exits, folders, rule lists, extensions, profiles, which policies are on, and the settings for encrypted DNS. Each device asks before it runs an extension that came from another one. Which profile runs, and which one is the default, is up to each device."))
    Note(tr("Saved routers stay on the device that has them, and so do tunnels, unless you save them for all devices. An exit from another device blocks its traffic here until this device has one of its tunnels, or you choose one for it. It never goes out directly instead."))
}

@Composable
private fun Disconnect(sync: SyncModel, v: SyncView) {
    var asking by rememberSaveable { mutableStateOf(false) }
    OutlinedButton(onClick = { asking = true }, modifier = Modifier.padding(top = 16.dp)) { Text(tr("Disconnect"), color = MaterialTheme.colorScheme.error) }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(tr("Stop syncing this device?")) },
            text = {
                Text(
                    tr("Its policies stay as they are.") +
                        if (v.hasKey || v.fileError.isNotEmpty()) " " + tr("It forgets the key, though. If no other device has the key, what your devices share cannot be read any more.") else "",
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    asking = false
                    sync.disconnect()
                }) { Text(tr("Disconnect"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("Cancel")) } },
        )
    }
}

/** Finds a home device and connects to it. again: this one, which does not let the phone in any more. */
@Composable
private fun FindHome(sync: SyncModel, name: String, again: String?, onName: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val complaint by sync.complaint.collectAsStateWithLifecycle()
    var nearby by remember { mutableStateOf<List<PairServer>>(emptyList()) }
    var looking by remember { mutableStateOf(false) }
    var trouble by remember { mutableStateOf<String?>(null) }
    var address by rememberSaveable { mutableStateOf("") }
    val named = name.isNotBlank()

    fun look() {
        looking = true
        scope.launch {
            sync.nearby(context.applicationContext).fold(
                onSuccess = {
                    nearby = it
                    trouble = null
                },
                onFailure = { trouble = it.reason },
            )
            looking = false
        }
    }

    fun connect(where: String) {
        trouble = null
        sync.pair(where, name.trim())
    }

    LaunchedEffect(Unit) { look() }
    if (again == null) {
        complaint?.let { WarningLine(it) }
        Note(tr("Keeps your policies the same on this device and your other Windows and Android devices. A home device, such as a computer that is always on, keeps them for all of them. They are locked with a key that only your syncing devices have."))
    } else {
        Note(tr("\u201c{0}\u201d does not let this device in any more. Pair with it again to go on. For another home device, disconnect first.", again))
    }
    trouble?.let { WarningLine(it) }
    SectionTitle(tr("Home devices waiting nearby"))
    if (nearby.isEmpty()) {
        if (looking) Waiting(tr("Looking on this network\u2026")) else Note(tr("No home device is waiting on this network."))
    } else {
        Group {
            nearby.forEachIndexed { i, home ->
                GroupItem(
                    index = i, count = nearby.size, title = home.name.controlsShown(), supporting = home.addr,
                    trailing = { TextButton(onClick = { connect(home.addr) }, enabled = named) { Text(tr("Pair")) } },
                )
            }
        }
    }
    OutlinedButton(onClick = { look() }, enabled = !looking, modifier = Modifier.padding(top = 8.dp)) { Text(tr("Look again")) }
    Note(tr("On the home device, first let devices sync through it in Snake, and pair a device there. Both must be on the same network."))

    SectionTitle(tr("Or scan its QR code"))
    FilledTonalButton(onClick = {
        trouble = null
        scanQr(context, onFailed = { trouble = it }) { text ->
            val target = text?.let(::snakeSyncTarget)
            if (target != null && target.startsWith(SNAKE_SYNC_PREFIX)) connect(target) else trouble = tr("That QR code is not the code of a home device.")
        }
    }, enabled = named) { Text(tr("Scan the QR code")) }

    SectionTitle(tr("Or enter its address"))
    val target = snakeSyncTarget(address)
    OutlinedTextField(
        value = address,
        onValueChange = { address = it },
        label = { Text(tr("Address")) },
        placeholder = { Text("192.168.1.20") },
        singleLine = true,
        textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { target?.takeIf { named }?.let(::connect) }),
        modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(8.dp))
    FilledTonalButton(onClick = { target?.let(::connect) }, enabled = target != null && named) { Text(tr("Connect")) }

    SectionTitle(tr("Name"))
    OutlinedTextField(value = name, onValueChange = onName, label = { Text(tr("This device's name")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
    Note(tr("The home device lists this device under it."))
    if (again == null) What()
}

@Composable
private fun Joining(sync: SyncModel, join: SyncJoin) {
    when (join) {
        is SyncJoin.Connecting -> {
            Waiting(tr("Connecting\u2026"))
            TextButton(onClick = { sync.stopJoining() }) { Text(tr("Cancel")) }
        }
        is SyncJoin.Icons, is SyncJoin.Checking -> IconEntry(
            prompt = if (join.key) {
                tr("Enter the icons that your other device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed.")
            } else {
                tr("Enter the icons that the home device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed.")
            },
            entry = (join as? SyncJoin.Icons)?.entry ?: (join as SyncJoin.Checking).entry,
            action = if (join.key) tr("Take the key") else tr("Pair"),
            sent = if (join is SyncJoin.Checking) tr("Checking\u2026") else null,
            onChange = { sync.change(it) },
            onSend = { sync.send() },
        )
    }
}

/** Shows the icons to enter on the device that gets the key. */
@Composable
private fun GivesKey(sync: SyncModel, onDone: () -> Unit) {
    val wait = sync.giving
    val state by wait.state.collectAsStateWithLifecycle()
    val complaint by wait.complaint.collectAsStateWithLifecycle()
    val activity = LocalContext.current as? Activity
    DisposableEffect(wait) {
        wait.open()
        onDispose { if (activity?.isChangingConfigurations != true) wait.close() }
    }
    val p = state
    val why = complaint
    when {
        why != null -> {
            WarningLine(why)
            FilledTonalButton(onClick = { wait.again() }) { Text(tr("Try again")) }
        }
        p == null -> Waiting(tr("Getting ready\u2026"))
        p.state == ServerPairing.DONE -> {
            Text(tr("\u201c{0}\u201d has the key now and syncs your policies.", p.device.controlsShown().ifEmpty { tr("The device") }), modifier = Modifier.padding(16.dp))
            Button(onClick = onDone) { Text(tr("Done")) }
        }
        else -> {
            SectionTitle(tr("Enter these icons on the other device"))
            Spacer(Modifier.height(8.dp))
            PairingIconRow(p.enter, finding = true)
            Note(tr("With their colors, in this order. Only a device with the right icons gets the key. With it, that device can read and change your policies, and read the tunnels that are saved for all devices, so enter them only on a device of yours."))
            Waiting(tr("Waiting for the other device\u2026"))
            Note(tr("There, open Sync. If it is not paired with the home device yet, do that first. Then it offers to enter these icons."))
        }
    }
}

/** What is up to this phone. */
@Composable
private fun ThisDevice(sync: SyncModel, v: SyncView, onChoose: () -> Unit) {
    SectionTitle(tr("This device"))
    SwitchRow(tr("Sync which policies are on"), tr("When this is off, this device has its own switches for policies and folders, also in profiles. A policy that is new from another device is switched off here, and one that you make here is switched off on your other devices."), !v.ownSwitches) { sync.syncSwitches(it) }
    SwitchRow(tr("Sync the settings for encrypted DNS"), tr("Those for the whole device. Off: this device has its own."), !v.ownDns) { sync.syncDns(it) }
    Spacer(Modifier.height(12.dp))
    Group {
        GroupItem(index = 0, count = 1, title = tr("Only on this device"), supporting = tr("Choose what your other devices do not get"), onClick = onChoose)
    }
}

/** Everything that can be only on this phone. */
@Composable
internal fun SyncItemsPage(sync: SyncModel, snackbar: SnackbarHostState, onDone: () -> Unit) {
    EditorPage(title = tr("Only on this device"), snackbar = snackbar, canSave = false, onSave = null, onBack = onDone) {
        val view by sync.view.collectAsStateWithLifecycle()
        val v = view
        if (v == null) Waiting(tr("Getting ready\u2026")) else if (v.paired) Items(sync, v) else Note(tr("This device does not sync."))
        SyncQuestion(sync)
    }
}

@Composable
private fun Items(sync: SyncModel, view: SyncView) {
    val all by sync.items.collectAsStateWithLifecycle()
    // The settings changed, here or by the sync.
    LaunchedEffect(view.revision, view.last) { sync.refreshItems() }
    val trouble by sync.itemTrouble.collectAsStateWithLifecycle()
    val shown = all ?: return trouble.let { if (it == null) Waiting(tr("Getting ready\u2026")) else WarningLine(it) }
    Note(tr("What you switch on stays on this device: your other devices do not see it, or go on with a version of their own. A folder counts with all that is in it."))
    Note(tr("A new policy goes to your other devices within seconds. To keep it here from the start, make it in a folder that is only on this device."))
    if (shown.waits.isNotEmpty()) {
        SectionTitle(tr("Changes that stay here for now"))
        shown.waits.forEach { p ->
            Text(p.name.controlsShown(), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(horizontal = 16.dp).padding(top = 8.dp))
            p.why.forEach { why ->
                WarningLine(why.text)
                why.uses?.let { used -> TextButton(onClick = { sync.keepHere(used, false) }, modifier = Modifier.padding(horizontal = 4.dp)) { Text(tr("Sync \u201c{0}\u201d Too", used.name.controlsShown())) } }
            }
        }
    }
    listOf(
        "folder" to tr("Folders"), "policy" to tr("Policies"), "profile" to tr("Profiles"), "exit" to tr("Exits"),
        "list" to tr("Rule lists"), "mitm_list" to tr("MITM rule lists"), "extension" to tr("Extensions"),
    ).forEach { (kind, title) ->
        val these = shown.items.filter { it.kind == kind }
        if (these.isEmpty()) return@forEach
        SectionTitle(title)
        Group {
            these.forEachIndexed { i, item ->
                val on = item.here && !item.taking
                GroupItem(
                    index = i, count = these.size, title = item.name.controlsShown().ifEmpty { item.id }, supporting = item.line(),
                    trailing = {
                        Switch(checked = on, onCheckedChange = { sync.keepHere(item, it) }, enabled = item.folder.isEmpty() || item.taking, modifier = Modifier.semantics { contentDescription = tr("Only on this device") + ": " + item.name.controlsShown() })
                    },
                )
            }
        }
    }
}

private fun SyncItem.line(): String? = when {
    taking -> tr("The version of your other devices comes with the next sync. What you change here until then is not kept.")
    folder.isNotEmpty() -> tr("Its folder \u201c{0}\u201d is only on this device.", folder.controlsShown())
    here && there -> tr("Your other devices go on with a version of their own.")
    here -> tr("Your other devices do not have it.")
    else -> null
}

/** What the person has to say before their choice is made. */
@Composable
private fun SyncQuestion(sync: SyncModel) {
    val asked by sync.ask.collectAsStateWithLifecycle()
    val names = { all: List<String> -> all.take(10).joinToString(", ") { "\u201c" + it.controlsShown() + "\u201d" } + if (all.size > 10) "\u2026" else "" }
    when (val q = asked) {
        null -> Unit
        is SyncAsk.Switches -> Question(
            sync,
            q,
            tr("Switch these as on your other devices?"),
            q.changes.joinToString("\n") { it.text },
            tr("Switch Them") to { sync.syncSwitches(true, q.changes) },
        )
        SyncAsk.Dns -> Question(
            sync,
            q,
            tr("Which settings for encrypted DNS should all devices have?"),
            tr("They are not the same here and on your other devices."),
            tr("Use This Device\u2019s Everywhere") to { sync.syncDns(true, SyncAsk.HERE) },
            tr("Use Those of the Others") to { sync.syncDns(true, SyncAsk.THERE) },
        )
        is SyncAsk.Item -> {
            val name = q.item.name.controlsShown()
            val answer = { here: Boolean, word: String -> { sync.keepHere(q.item, here, word) } }
            when (q.asks) {
                SyncAsk.ASK_KEEP -> Question(
                    sync,
                    q,
                    tr("Keep \u201c{0}\u201d only on this device?", name),
                    tr("Your other devices have it too. They can keep their version and go on sharing it, and what you change here stays here.") +
                        if (q.usedBy.isEmpty()) "" else "\n\n" + tr("It cannot be removed there: {0} use it.", names(q.usedBy)),
                    *listOfNotNull(
                        tr("Keep It There Too") to answer(true, SyncAsk.KEEP),
                        (tr("Remove It There") to answer(true, SyncAsk.REMOVE)).takeIf { q.usedBy.isEmpty() },
                    ).toTypedArray(),
                )
                SyncAsk.ASK_WHICH -> Question(
                    sync,
                    q,
                    tr("Which \u201c{0}\u201d should all devices have?", name),
                    tr("It is not the same here and on your other devices. If you use theirs, what you changed here is lost.") +
                        if (q.alone.isEmpty()) "" else "\n\n" + tr("Only this device has {0}. That stays so.", names(q.alone)),
                    *listOfNotNull(
                        tr("Use This Device\u2019s Everywhere") to answer(false, SyncAsk.SHARE),
                        tr("Use the One of the Others") to answer(false, SyncAsk.TAKE),
                        (tr("Keep Both") to answer(false, SyncAsk.BOTH)).takeIf { q.both },
                    ).toTypedArray(),
                )
                else -> Question(
                    sync,
                    q,
                    tr("Sync all that is in \u201c{0}\u201d too?", name),
                    tr("Only this device has {0}.", names(q.alone)),
                    tr("Sync Them Too") to answer(false, SyncAsk.SHARE_ALL),
                    tr("Keep Them Only Here") to answer(false, SyncAsk.SHARE),
                )
            }
        }
    }
}

@Composable
private fun Question(sync: SyncModel, q: SyncAsk, title: String, text: String, vararg answers: Pair<String, () -> Unit>) =
    Question(title, text, { sync.dismiss(q) }, *answers)

@Composable
internal fun Question(title: String, text: String, onCancel: () -> Unit, vararg answers: Pair<String, () -> Unit>) {
    AlertDialog(
        onDismissRequest = onCancel,
        title = { Text(title) },
        text = { Text(text, modifier = Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                answers.forEach { (label, act) -> TextButton(onClick = act) { Text(label) } }
                TextButton(onClick = onCancel) { Text(tr("Cancel")) }
            }
        },
    )
}

private fun Instant.dayAndTime(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT))
