@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.DnsDraft
import com.ariuan.snake.Editing
import com.ariuan.snake.Exit
import com.ariuan.snake.ExitKind
import com.ariuan.snake.FALLBACK_BLOCK
import com.ariuan.snake.FALLBACK_TUNNELS
import com.ariuan.snake.LeakOwner
import com.ariuan.snake.Missing
import com.ariuan.snake.Policy
import com.ariuan.snake.PolicyExits
import com.ariuan.snake.Problem
import com.ariuan.snake.Profile
import com.ariuan.snake.Status
import com.ariuan.snake.controlsShown
import com.ariuan.snake.detail
import com.ariuan.snake.exit
import com.ariuan.snake.exitChoices
import com.ariuan.snake.exitNameTaken
import com.ariuan.snake.newExit
import com.ariuan.snake.policiesWithExit
import com.ariuan.snake.profile
import com.ariuan.snake.routerTunnelLabel
import com.ariuan.snake.summary
import com.ariuan.snake.tr
import com.ariuan.snake.withExit
import com.ariuan.snake.withWay
import com.ariuan.snake.withoutExit

// Exits (Exits.kt): their list and editor, where a policy goes in each
// profile, and the profiles' table.

/** Said until the settings go by exits: this phone's own do from its first start on. makes: not in an editor, the open policy would change below it. */
@Composable
internal fun ExitsNote(model: AppModel, config: Config, makes: Boolean = true) {
    if (!knows(model, "exits")) {
        Note(tr("The Snake that runs the policies is older and does not know exits. Until you update it, its policies go on as they are, and where they go cannot be changed here."))
        return
    }
    Note(tr("The policies still say themselves where they go. Snake can make exits of that, which policies share. Nothing changes its way."))
    if (!makes) return Note(tr("You can do that on the {0}.", model.page(tr("Exits"))))
    FilledTonalButton(onClick = { model.save(model.config.value.copy(useExits = true)) }) { Text(tr("Make exits")) }
}

/** Exits, with where each leads and how many policies go through it. onExit null: only to look at. onPath: shows the way of one. */
@Composable
internal fun ExitList(model: AppModel, config: Config, exits: List<Exit> = config.exits, onPath: ((Exit) -> Unit)? = null, onExit: ((String) -> Unit)? = null) {
    Group {
        exits.forEachIndexed { i, e ->
            val users = config.policiesWithExit(e.id).size
            GroupItem(
                index = i,
                count = exits.size,
                title = e.name,
                supporting = config.detail(e, model.here) + "\n" + when (users) {
                    0 -> tr("Not used")
                    1 -> tr("1 policy")
                    else -> tr("{0} policies", users)
                },
                trailing = if (onPath == null) null else { { PathMenu(e.name) { onPath(e) } } },
                onClick = onExit?.let { { it(e.id) } },
            )
        }
    }
}

/** One exit. id null: a new one. */
@Composable
internal fun ExitEditor(model: AppModel, config: Config, status: Status, id: String?, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = id?.let { i -> config.exits.firstOrNull { it.id == i } }
    var e by rememberDraft(model.drafts, "exit") { original ?: config.newExit() }
    var dns by rememberDraft(model.drafts, "exit.dns") { DnsDraft.of(e.leak) }
    // As in the policy editor.
    val base = rememberDraft(model.drafts, "exit.base") { original }
    val taken = config.exitNameTaken(e.name, original?.id)
    val goes = e.kind == ExitKind.TUNNELS || e.kind == ExitKind.ROUTER
    val complain: (String) -> Unit = { model.report(Problem(tr("Could not save"), it)) }

    val syncs = syncing(model)
    var toSave by remember { mutableStateOf<List<String>>(emptyList()) }

    /** saving: tunnels to save for all devices; null: not asked yet. */
    fun save(saving: List<String>?) {
        val now = model.config.value
        val has = base.value?.let { b -> now.exits.firstOrNull { it.id == b.id } }
        when {
            now.exitNameTaken(e.name, has?.id) -> return complain(tr("Another exit is already called that. Choose another name."))
            e.kind == ExitKind.ROUTER && e.router.isEmpty() -> return complain(tr("Choose the router it goes through."))
            e.kind == ExitKind.TUNNELS && e.tunnels.isEmpty() && e.missing.all { it.kind == Missing.ROUTER } -> return complain(tr("Choose at least one tunnel."))
        }
        dns.shown(e.leak).missing?.let { return complain(it) }
        if (!model.unchanged(base, has)) return
        val ask = if (saving == null) syncs?.tunnels?.toAsk(e, has, now.tunnels).orEmpty() else emptyList()
        if (ask.isNotEmpty()) {
            toSave = ask
            return
        }
        // A new one's id may have been taken while the editor was open.
        model.save(now.withExit(e.copy(id = has?.id ?: now.newExit().id)), edit = Editing.OfExit(has?.id))
        if (!saving.isNullOrEmpty()) model.sync?.saveTunnels(saving, true)
        onDone()
    }
    AsksToSave(config, toSave, syncs, onClose = { toSave = emptyList() }) { save(it) }

    var deleting by rememberSaveable { mutableStateOf(false) }
    if (deleting && original != null) DeleteExit(config, original, onClose = { deleting = false }) { other ->
        model.save(model.config.value.withoutExit(original.id, other))
        onDone()
    }

    EditorPage(
        title = if (original == null) tr("New exit") else e.name.ifBlank { tr("Exit") },
        snackbar = snackbar,
        canSave = e.name.isNotBlank() && !taken,
        onSave = { save(null) },
        onBack = leaving(model.drafts, "exit", { listOf(e, dns) }, onDone),
    ) {
        OutlinedTextField(
            value = e.name,
            onValueChange = { e = e.copy(name = it) },
            label = { Text(tr("Name")) },
            isError = taken,
            supportingText = if (taken) {
                { Text(tr("Another exit is already called that. Choose another name.")) }
            } else {
                null
            },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
        )
        SectionTitle(tr("Goes through"))
        if (!goes) {
            Note(config.summary(e, model.here))
        } else if (config.routers.isNotEmpty() || e.kind == ExitKind.ROUTER) {
            Choice(listOf(ExitKind.TUNNELS to ownTunnels(model), ExitKind.ROUTER to tr("A router")), e.kind) { e = e.copy(kind = it) }
        }
        if (e.kind == ExitKind.ROUTER) RouterPart(model, config, status, e) { e = it }
        if (e.kind == ExitKind.TUNNELS || e.kind == ExitKind.ROUTER && e.fallback != FALLBACK_BLOCK) {
            SectionTitle(
                when {
                    e.kind == ExitKind.ROUTER -> tr("Tunnels, when the router cannot be reached")
                    e.ordered -> tr("Tunnels, in the order they are tried")
                    else -> tr("Tunnels")
                },
            )
            e.missing.filter { !(it.isElsewhere && e.tunnels.isNotEmpty()) }.forEach { m ->
                WarningLine(
                    when {
                        m.kind == Missing.CHOICE -> tr("This exit has no way that {0} can use, so its traffic is blocked. Choose a tunnel or another way.", model.here)
                        m.kind == Missing.ROUTER -> tr("{0}: a router not saved on {1}", m.name.controlsShown(), model.here)
                        m.isElsewhere -> tr("No tunnel of {0} is chosen here. Your other devices may use their own. Until you choose one, the traffic is blocked.", model.here)
                        else -> tr("{0}: a tunnel not on {1}", m.name.controlsShown(), model.here)
                    },
                )
                if (m.kind == Missing.TUNNEL && !m.isElsewhere) TextButton(onClick = { e = e.copy(missing = e.missing - m) }) { Text(tr("Remove")) }
            }
            TunnelOrder(model, config, e.tunnels, ordered = e.ordered) { e = e.copy(tunnels = it) }
            if (e.tunnels.size > 1) {
                val known = knows(model, "selection")
                val part = Policy(id = 0, name = "", selection = e.selection)
                UseFirst(model, part, known) { e = e.copy(selection = it.selection) }
                (if (known) useFirstNote(model, part) else olderText()).let { if (it.isNotEmpty()) Note(it) }
            }
        }
        if (original != null && (e.kind == ExitKind.TUNNELS || e.kind == ExitKind.ROUTER && e.fallback != FALLBACK_BLOCK)) SharedTunnels(model, config, original)
        if (goes) {
            SwitchRow(
                tr("Kill switch"),
                if (e.blocksOtherwise) tr("When nothing above works, the traffic is blocked.") else tr("When nothing above works, the traffic goes out without a tunnel."),
                e.blocksOtherwise,
                enabled = !(e.kind == ExitKind.ROUTER && e.fallback == FALLBACK_BLOCK),
            ) { e = e.copy(killSwitch = it) }
            CountryPart(model, e.country) { e = e.copy(country = it) }
        }
        if (e.kind != ExitKind.BLOCK) {
            SectionTitle(tr("Leak protection"))
            Note(tr("Closes ways around the tunnel. It counts while the traffic goes through a tunnel or router."))
            LeakFields(model, config, status, e.leak, chooses = true, LeakOwner.OfExit(e.id), dns, { dns = it }) { e = e.copy(leak = it) }
        }
        SectionTitle(tr("Used by"))
        val users = original?.let { config.policiesWithExit(it.id) }.orEmpty()
        Note(if (users.isEmpty()) tr("No policy goes through it yet. Choose it in a policy.") else users.joinToString(", ") { it.name })
        if (original != null) {
            Spacer(Modifier.height(16.dp))
            OutlinedButton(onClick = { deleting = true }) { Text(tr("Delete exit"), color = MaterialTheme.colorScheme.error) }
        }
    }
}

/** What the policies of a deleted exit use from then on. */
@Composable
private fun DeleteExit(config: Config, e: Exit, onClose: () -> Unit, onYes: (String) -> Unit) {
    val users = config.policiesWithExit(e.id)
    if (users.isEmpty()) {
        Confirm(tr("Delete the exit “{0}”?", e.name), tr("No policy uses it. Its tunnels stay."), tr("Delete"), onClose) { onYes(Exit.BLOCK_ID) }
        return
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Delete the exit “{0}”?", e.name)) },
        text = {
            Column {
                Text(tr("{0} go through it. Its tunnels stay.", users.joinToString(", ") { "“${it.name}”" }))
                config.exits.filter { it.id != e.id && it.kind != ExitKind.DIRECT }.take(3).forEach { other ->
                    TextButton(onClick = { onYes(other.id) }) { Text(tr("Delete, and use “{0}” instead", other.name)) }
                }
                TextButton(onClick = { onYes(Exit.BLOCK_ID) }) { Text(tr("Delete, and block its policies"), color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onClose) { Text(tr("Cancel")) } },
    )
}

/** The saved router an exit goes through, and what it follows there. */
@Composable
private fun RouterPart(model: AppModel, config: Config, status: Status, e: Exit, set: (Exit) -> Unit) {
    SectionTitle(tr("Router"))
    val r = config.savedRouter(e.router)
    if (r == null && e.router.isNotEmpty()) WarningLine(tr("Its router is not saved here."))
    Choice(config.routers.map { it.key to it.label }, e.router) {
        if (it != e.router) set(e.copy(router = it, routerPolicy = "", routerTunnel = "", missing = e.missing.filter { m -> m.kind != Missing.ROUTER }))
    }
    Note(tr("On the router’s network the traffic is handed to it. Elsewhere it goes there through the tunnel to the router."))
    if (r != null) {
        if (r.tunnel.isEmpty()) Note(tr("Away from its network it cannot be reached: no tunnel to it is chosen yet. Choose one in the router’s settings."))
        Text(tr("There, it follows"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
        val names = (status.offered(r).orEmpty() + e.routerPolicy).filter { it.isNotEmpty() }.distinct()
        Choice(listOf("" to tr("The router’s own rules")) + names.map { it to it }, e.routerPolicy) {
            if (it != e.routerPolicy) set(e.copy(routerPolicy = it, routerTunnel = ""))
        }
        if (names.isEmpty()) Note(nothingOffered(model, status, r))
        // The tunnel of the router's policy, when the router lets devices pick.
        val home = status.home
        val live = home.policies.firstOrNull { home.state == "home" && home.key == r.key && it.name == e.routerPolicy }
        val choices = live?.choices.orEmpty()
        if (e.routerPolicy.isNotEmpty() && (choices.isNotEmpty() || e.routerTunnel.isNotEmpty())) {
            val picked = choices.firstOrNull { it.tunnel == e.routerTunnel }
            Text(tr("Tunnel"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
            Choice(
                listOf("" to tr("Automatic")) + choices.map { it.tunnel to routerTunnelLabel(it.tunnel, it.name) } +
                    listOfNotNull(e.routerTunnel.takeIf { it.isNotEmpty() && picked == null }?.let { it to routerTunnelLabel(it) }),
                e.routerTunnel,
            ) { set(e.copy(routerTunnel = it)) }
            if (e.routerTunnel.isNotEmpty() && live != null && picked?.usable != true) {
                Note(
                    if (picked == null) tr("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                    else tr("This tunnel cannot be used now. The router's policy chooses another one until it works again."),
                )
            }
        }
    }
    Text(tr("When that router cannot be reached"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
    Choice(
        listOf(FALLBACK_TUNNELS to if (model.there == null) tr("Use my tunnels") else tr("Use its tunnels"), FALLBACK_BLOCK to tr("Block")),
        e.fallback.ifEmpty { FALLBACK_TUNNELS },
    ) { set(e.copy(fallback = if (it == FALLBACK_TUNNELS) "" else it)) }
}

// Where a policy goes

private const val OFF = "off"

/** A button that says what is chosen and opens the list to choose from. A null entry is a line between them. */
@Composable
internal fun Pick(chosen: String, options: List<Pair<String, String>?>, unknown: String, modifier: Modifier = Modifier, label: String = "", onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val now = options.firstOrNull { it?.first == chosen }?.second ?: unknown
    Box(modifier) {
        OutlinedButton(
            onClick = { open = true },
            enabled = !LocalLocked.current,
            modifier = if (label.isEmpty()) Modifier else Modifier.semantics { contentDescription = "$label: $now" },
        ) {
            Text(now, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            Icon(Icons.Filled.ArrowDropDown, contentDescription = null)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { o ->
                if (o == null) HorizontalDivider() else DropdownMenuItem(text = { Text(o.second) }, onClick = {
                    open = false
                    if (o.first != chosen) onPick(o.first)
                })
            }
        }
    }
}

/** In a policy's editor: the exit it has, in each profile. */
@Composable
internal fun GoesTo(model: AppModel, config: Config, p: Policy, way: PolicyExits, set: (Policy, PolicyExits) -> Unit) {
    fun put(new: Pair<Policy, PolicyExits>) = set(new.first, new.second)
    // A followed policy goes where its router says.
    val chooses = p.from == null && config.useExits
    if (p.from == null) {
        SectionTitle(tr("Goes to"))
        if (!config.useExits) {
            ExitsNote(model, config, makes = false)
        } else {
            val one = way.single(p)
            Pick(one, config.exitChoices(one), if (p.exit.isEmpty()) tr("Choose…") else tr("Depends on the profile"), Modifier.padding(start = 16.dp), tr("Goes to")) { put(way.choosingAll(it, p)) }
            config.exit(one)?.let { Note(config.detail(it, model.here)) }
            Note(tr("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Change exits on the {0}.", model.page(tr("Exits"))))
        }
    }
    if (config.profiles.isEmpty()) {
        SwitchRow(tr("On"), "", p.enabled) { put(way.switched(it, p, null)) }
        return
    }
    SectionTitle(tr("In each profile"))
    (config.profiles.map { it.id } + null).forEach { id -> key(id) {
        val name = id?.let { config.profile(it) }?.let { it.name.ifEmpty { tr("Profile {0}", it.id) } } ?: tr("When no profile runs")
        val on = way.isOn(p, id)
        if (!chooses) {
            SwitchRow(name, "", on) { put(way.switched(it, p, id)) }
        } else {
            WayRow(name) {
                val now = way.exit(p, id)
                Pick(if (on) now else OFF, wayOptions(config, now), tr("Choose…"), Modifier.width(180.dp), name) {
                    put(if (it == OFF) way.switched(false, p, id) else way.choosing(it, p, id))
                }
            }
        }
    } }
    Note(tr("Switching the profile switches this too: a policy can be off in one and go elsewhere in another."))
}

private fun wayOptions(config: Config, now: String): List<Pair<String, String>?> = listOf(OFF to tr("Off"), null) + config.exitChoices(now)

@Composable
private fun WayRow(title: String, pick: @Composable () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, top = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        pick()
    }
}

/**
 * Off or an exit, for one policy in one profile (null: while none runs);
 * only on and off when it has no exit of the person's. set: null is off,
 * "" on, as it was.
 */
@Composable
private fun WayPick(config: Config, choices: List<Pair<String, String>>, p: Policy, profile: Profile?, label: String, modifier: Modifier, set: (String?) -> Unit) {
    val on = profile?.let { p.id in it.policies } ?: p.enabled
    val exit = (profile?.exits?.get(p.id) ?: p.exit)
    val options = if (p.from != null || !config.useExits) listOf(OFF to tr("Off"), "" to tr("On")) else listOf(OFF to tr("Off"), null) +
        listOfNotNull((exit to tr("An exit that is gone")).takeIf { exit.isNotEmpty() && config.exit(exit) == null }) + choices +
        listOfNotNull(("" to tr("On")).takeIf { exit.isEmpty() })
    val now = if (!on) OFF else if (p.from != null || !config.useExits) "" else exit
    Pick(now, options, tr("Choose…"), modifier, label) { set(if (it == OFF) null else it) }
}

/** The policies of one profile: off, or the exit each has while it runs. */
@Composable
internal fun ProfilePolicies(config: Config, profile: Profile, set: (Profile) -> Unit) {
    val choices = config.exitChoices("")
    config.policies.forEach { p -> key(p.id) {
        val name = p.name.ifEmpty { tr("Policy {0}", p.id) }
        WayRow(name) { WayPick(config, choices, p, profile, name, Modifier.width(180.dp)) { set(profile.withWay(it, p)) } }
    } }
}

/** Policies down, profiles across: what each does where. Changes apply at once. */
@Composable
internal fun ProfileTable(model: AppModel, config: Config, running: Int?) {
    val columns: List<Profile?> = config.profiles + null
    val choices = remember(config) { config.exitChoices("") }
    Row {
        // The names stay while the profiles scroll.
        Column(Modifier.width(112.dp)) {
            Cell { Text(tr("Policy"), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            config.policies.forEach { p ->
                Cell { Text(p.name.ifEmpty { tr("Policy {0}", p.id) }, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            columns.forEach { profile -> key(profile?.id) {
                val title = if (profile == null) tr("No profile") else profile.name.ifEmpty { tr("Profile {0}", profile.id) }
                Column(Modifier.width(152.dp)) {
                    Cell {
                        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                        if (profile?.id == running) Icon(Icons.Filled.CheckCircle, contentDescription = tr("Running"), tint = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = 4.dp).height(16.dp))
                    }
                    config.policies.forEach { p -> key(p.id) {
                        Cell {
                            WayPick(config, choices, p, profile, tr("{0} in {1}", p.name, title), Modifier.padding(end = 8.dp)) { new ->
                                model.save(model.config.value.withWay(new, p, profile?.id))
                            }
                        }
                    } }
                }
            } }
        }
    }
}

/** As high in every column of the table, whatever is in it. */
@Composable
private fun Cell(content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    Row(Modifier.height(52.dp), verticalAlignment = Alignment.CenterVertically, content = content)
}
