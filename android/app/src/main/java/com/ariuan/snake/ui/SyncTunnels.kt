package com.ariuan.snake.ui

import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Switch
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Exit
import com.ariuan.snake.SyncModel
import com.ariuan.snake.SyncTunnels
import com.ariuan.snake.SyncView
import com.ariuan.snake.Tunnel
import com.ariuan.snake.controlsShown
import com.ariuan.snake.id
import com.ariuan.snake.label
import com.ariuan.snake.missingTunnels
import com.ariuan.snake.onlyHere
import com.ariuan.snake.sentence
import com.ariuan.snake.tr
import com.ariuan.snake.uid

// Tunnels that this phone shares with the person's other devices (SyncTunnels
// in Sync.kt). No key goes to them unless the person saves that tunnel.

/** The sync of this phone; null: it does not sync. */
@Composable
internal fun syncing(model: AppModel): SyncView? {
    val view = model.sync?.view?.collectAsStateWithLifecycle()?.value
    return view?.takeIf { model.showsSync && it.syncs }
}

/** On the Sync page. */
@Composable
internal fun SyncedTunnels(model: AppModel, sync: SyncModel, v: SyncView) {
    val config by model.config.collectAsStateWithLifecycle()
    var leaving by rememberSaveable { mutableStateOf(false) }
    val t = v.tunnels
    SectionTitle(tr("Tunnels"))
    SwitchRow(
        tr("Sync saved tunnels"),
        tr("Brings the tunnels that are saved for all devices to this one, with their keys, user names and passwords. The home device cannot read them. Most servers let a key be used by one device at a time: two devices that use the same tunnel at once can cut each other off. A device that has its own tunnel of the same name keeps it."),
        t.on,
    ) { if (it) sync.shareTunnels(true) else leaving = true }
    if (leaving) {
        val leave = { remove: Boolean -> {
            leaving = false
            sync.shareTunnels(false, remove)
        } }
        Question(
            tr("Remove the saved tunnels for all devices too?"),
            tr("Every device keeps the tunnels it has. Removing them ends this on your other devices as well."),
            { leaving = false },
            tr("Remove for All") to leave(true),
            tr("Only Stop Here") to leave(false),
        )
    }
    if (t.problem.isNotEmpty()) WarningLine(sentence(t.problem).controlsShown())
    if (t.on && config.tunnels.isNotEmpty()) {
        SectionTitle(tr("Save for all devices"))
        Group {
            config.tunnels.forEachIndexed { i, tunnel ->
                GroupItem(
                    index = i, count = config.tunnels.size, title = tunnel.label.controlsShown(),
                    trailing = {
                        Switch(checked = t.isSaved(tunnel.id), onCheckedChange = { sync.saveTunnels(listOf(tunnel.id), it) }, modifier = Modifier.semantics { contentDescription = tr("Save for all devices") + ": " + tunnel.label.controlsShown() })
                    },
                )
            }
        }
        Note(tr("A tunnel that is not saved stays on this device. Your other devices see only its name, and only in exits that sync all tunnels. One that you switch off is taken out, and every device keeps what it has."))
    }
    val replaced by sync.replaced.collectAsStateWithLifecycle()
    val missing = config.missingTunnels.filter { it.id !in replaced }
    if (missing.isNotEmpty()) {
        SectionTitle(tr("Tunnels not on this device"))
        Group {
            missing.forEachIndexed { i, m ->
                val name = m.name.controlsShown()
                GroupItem(
                    index = i, count = missing.size, title = name,
                    trailing = if (config.tunnels.isEmpty()) null else {
                        { Pick("", config.tunnels.map { it.id to it.label.controlsShown() }, tr("Choose a tunnel"), Modifier.widthIn(max = 200.dp), name) { sync.useFor(it, m.id) } }
                    },
                )
            }
        }
        Note(
            if (t.on) tr("Your policies use these tunnels of your other devices. Save one for all devices on the device that has it, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")
            else tr("Your policies use these tunnels of your other devices. Switch on \u201cSync saved tunnels\u201d to get those that are saved for all devices, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly."),
        )
    }
}

/** On a tunnel's page: whether the other devices get it. */
@Composable
internal fun SavedTunnel(model: AppModel, tunnel: Tunnel) {
    val t = syncing(model)?.tunnels ?: return
    val saved = t.isSaved(tunnel.id)
    SwitchRow(
        tr("Save for all devices"),
        if (t.on) tr("Applies at once.") + " " + tr("Your other devices get the tunnel with its key, user name and password. Switched off, it is taken out, and every device keeps what it has.")
        else tr("Applies at once.") + " " + tr("Your other devices can get the tunnel with its key, user name and password, and this device gets the tunnels that are saved for all devices."),
        saved,
    ) { model.sync?.saveTunnels(listOf(tunnel.id), it) }
    if (saved && t.problem.isNotEmpty()) WarningLine(sentence(t.problem).controlsShown())
}

/** On an exit's page: which of its tunnels the devices share. exit: as it is saved. */
@Composable
internal fun SharedTunnels(model: AppModel, config: Config, exit: Exit) {
    val v = syncing(model) ?: return
    val sync = model.sync ?: return
    val uid = exit.uid
    if (uid.isEmpty() || exit.onlyHere) return
    val shared = v.tunnels.shareOf(exit)
    val local = v.tunnels.onlyHere(exit.tunnels, config.tunnels)
    var asking by remember { mutableStateOf<List<String>>(emptyList()) }
    AsksToSave(config, asking, v, onClose = { asking = emptyList() }) { sync.setShare(uid, SyncTunnels.ALL, it) }
    SectionTitle(tr("Tunnels to sync"))
    Choice(listOf(SyncTunnels.OWN to tr("None"), SyncTunnels.SAVED to tr("Saved tunnels"), SyncTunnels.ALL to tr("All tunnels")), shared) {
        if (it == SyncTunnels.ALL && shared != it && local.isNotEmpty()) asking = local else if (it != shared) sync.setShare(uid, it)
    }
    if (shared == SyncTunnels.ALL && local.isNotEmpty()) {
        Note(tr("Only on this device: {0}", names(config, local)))
        TextButton(onClick = { asking = local }) { Text(tr("Save for all devices\u2026")) }
    }
    Note(
        when (shared) {
            SyncTunnels.OWN -> tr("Applies at once.") + " " + tr("Each device chooses its own tunnels here, and the rest of the exit is synced. When you choose another option, your other devices take over the tunnels of this device that it covers.")
            SyncTunnels.ALL -> tr("Applies at once.") + " " + tr("Your devices have the same list of tunnels here. One that you remove from this exit is removed on every device. A device that lacks a tunnel shows it on its Sync page.")
            else -> tr("Applies at once.") + " " + tr("Your devices use the same tunnels here, of those saved for all devices. A tunnel that is only on one device stays there, and the others do not see it. When you choose \u201cAll tunnels\u201d, your other devices take over the list of this device.")
        },
    )
}

private fun names(config: Config, tunnels: List<String>) = config.tunnels.filter { it.id in tunnels }.joinToString(", ") { it.label.controlsShown() }

/** Asks before tunnels of this phone go to the other devices with their keys; answer gets those to save: all or none. */
@Composable
internal fun AsksToSave(config: Config, tunnels: List<String>, v: SyncView?, onClose: () -> Unit, answer: (List<String>) -> Unit) {
    if (tunnels.isEmpty()) return
    val say = { save: List<String> -> {
        onClose()
        answer(save)
    } }
    Question(
        tr("Save these tunnels for all devices too?"),
        names(config, tunnels) + "\n\n" +
            if (v?.tunnels?.on == true) tr("They are only on this device. Saved, your other devices can get them with their keys, user names and passwords. Otherwise your other devices see only their names.")
            else tr("They are only on this device. Saved, your other devices can get them with their keys, user names and passwords, and this device gets the tunnels that are saved for all devices. Otherwise your other devices see only their names."),
        onClose,
        tr("Save for All") to say(tunnels),
        tr("Keep Only on This Device") to say(emptyList()),
    )
}
