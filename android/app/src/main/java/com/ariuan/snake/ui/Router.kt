@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.label

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.TextButton
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.selection.toggleable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.Role
import kotlinx.coroutines.launch
import com.ariuan.snake.PLACE_ROUTER_POLICY
import com.ariuan.snake.Place
import com.ariuan.snake.following
import com.ariuan.snake.forgetRouter
import com.ariuan.snake.withRouterFrom
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.HomeStatus
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.MODE_ISOLATED
import com.ariuan.snake.OLD_ROUTER_GROUP
import com.ariuan.snake.PairEntry
import com.ariuan.snake.PairPick
import com.ariuan.snake.RouterCopies
import com.ariuan.snake.RouterLink
import com.ariuan.snake.Status
import com.ariuan.snake.tr
import com.ariuan.snake.capital

@Composable
fun RouterScreen(config: Config, status: Status, routing: Boolean, model: AppModel, onRouter: (String) -> Unit, onFollow: (String) -> Unit, onComputers: () -> Unit, copyAtOnce: Boolean = false) {
    val connected = config.mode == MODE_CONNECTED
    val home = status.home
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
    ) {
        SectionTitle(tr("Snake Client"))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
        ) {
            ToggleButton(
                checked = !connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_ISOLATED)) },
                shapes = ButtonGroupDefaults.connectedLeadingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text(tr("Alone")) }
            ToggleButton(
                checked = connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_CONNECTED)) { ok -> if (ok) model.checkHome() } },
                shapes = ButtonGroupDefaults.connectedTrailingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text(tr("With my router")) }
        }
        Note(
            if (connected) {
                tr("On the home network the router carries the traffic, and {0} only tells it which of the router's policies a connection follows. Away from home {1} uses its own tunnels. The router never gives its tunnel keys to {2}.", model.here, model.here, model.here)
            } else {
                tr("{0} routes by itself, with its own tunnels, everywhere.", model.here.replaceFirstChar { it.uppercase() })
            },
        )
        if (!config.watchesRouters) {
            SavedRouters(config, home, onRouter)
            FollowRows(model, config, status, onFollow)
            if (model.there == null) ComputersRow(onComputers)
            return@Column
        }

        if (!connected && home.state == "home") {
            Note(tr("This router is saved, but {0} works alone: a policy uses the router only where its Routers tab says so, or when it goes through a router.", model.here))
        } else if (!connected) Note(tr("{0} works alone. It still looks for saved routers, because a policy can use their policies and a profile can be linked to one.", model.here.replaceFirstChar { it.uppercase() }))
        SectionTitle(tr("This network"))
        Group {
            val rows = buildList {
                add(
                    when {
                        !routing -> tr("Snake is off") to tr("Switch Snake on to look for the router.")
                        home.state == "home" -> homeTitle(home) to when (home.marking) {
                            "tag" -> tr("Connections are handed to the router by a tag on their packets.")
                            "register" -> tr("Tags do not arrive, so the router is told about each connection.")
                            else -> tr("The router cannot be told which policy a connection follows.")
                        }

                        home.state == "found" -> tr("A Snake router is here") to tr("It is not one of your saved routers.")
                        else -> tr("Away from home") to capital(home.error).ifEmpty { tr("No Snake router on this network.") }
                    },
                )
                if (home.router.isNotEmpty()) add(tr("Router") to listOf(home.router, home.version).filter { it.isNotEmpty() }.joinToString(" · "))
                if (home.fingerprint.isNotEmpty()) add(tr("Key fingerprint") to home.fingerprint)
            }
            rows.forEachIndexed { i, (title, text) -> GroupItem(index = i, count = rows.size, title = title, supporting = text) }
        }
        if (home.state == "home" && home.error.isNotEmpty()) Note(capital(home.error))

        Row(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (home.state == "found" && home.key.isNotEmpty()) {
                // Saved into the group "Home"; groups are what policies
                // choose a router policy for.
                Button(onClick = {
                    model.save(config.copy(routers = config.routers + RouterLink(key = home.key, name = OLD_ROUTER_GROUP, group = OLD_ROUTER_GROUP))) { ok -> if (ok) model.checkHome() }
                }) {
                    Text(tr("Use this router as home"))
                }
            }
            if (routing) FilledTonalButton(onClick = { model.checkHome() }) { Text(tr("Look again")) }
            if (home.state == "home" && config.savedRouter(home.key) != null) {
                OutlinedButton(onClick = { onRouter(home.key) }) { Text(tr("Router settings")) }
            }
        }
        if (home.state == "home" && config.savedRouter(home.key) != null) CopyPolicies(model, copyAtOnce)
        if (home.state == "found") {
            Note(tr("Compare the fingerprint with the one the router shows in its policy editor (\"Offer to the Snake App on devices\") before you use it."))
        }

        if (home.policies.isNotEmpty()) {
            SectionTitle(tr("Policies the router offers"))
            Group {
                home.policies.forEachIndexed { i, p ->
                    val used = config.policies.filter { own ->
                        val pl = own.placeAt(home.key, config.mode)
                        pl.action == PLACE_ROUTER_POLICY && pl.routerPolicy == p.name
                    }.map { it.name }
                    GroupItem(
                        index = i,
                        count = home.policies.size,
                        title = p.name,
                        supporting = (if (used.isEmpty()) tr("Not used by a policy of {0}", model.here) else tr("Used by ") + used.joinToString(", ")) +
                            if (p.restricted) tr(" · only for some devices") else "",
                    )
                }
            }
            Note(tr("Choose one in a policy of {0} (its Routers tab), or for every policy at once in the router's settings below.", model.here))
        }
        SavedRouters(config, home, onRouter)
        FollowRows(model, config, status, onFollow)
        if (home.missing.isNotEmpty()) {
            Note(tr("Not offered by the router any more: ") + home.missing.joinToString(", ") + tr(". Those policies follow their kill switch at home."))
        }
        if (model.there == null) ComputersRow(onComputers)
    }
}

/** The way to the computers this phone manages. */
@Composable
private fun ComputersRow(onClick: () -> Unit) {
    SectionTitle(tr("Computers"))
    Group {
        GroupItem(index = 0, count = 1, title = tr("Manage your computers"), supporting = tr("Snake on a Mac, a Windows PC or a Linux computer on this network"), onClick = onClick)
    }
}

/** "At Flat (Home)": the saved router's name and group, when it has them. */
private fun homeTitle(home: HomeStatus): String {
    val name = home.name.ifEmpty { tr("home") }
    return if (home.group.isNotEmpty() && home.group != home.name) tr("At {0} ({1})", name, home.group) else tr("At {0}", name)
}

@Composable
private fun SavedRouters(config: Config, home: HomeStatus, onRouter: (String) -> Unit) {
    if (config.routers.isEmpty()) return
    var query by rememberSaveable { mutableStateOf("") }
    // With one router there is nothing to search.
    val shown = if (config.routers.size < 2) config.routers else config.routers.filter { it.matches(query) }
    SectionTitle(tr("Saved routers"))
    if (config.routers.size > 1) SearchField(query, Modifier.fillMaxWidth().padding(bottom = 8.dp)) { query = it }
    if (shown.isEmpty()) Note(tr("No saved router matches \u201c{0}\u201d.", query.trim()))
    Group {
        shown.forEachIndexed { i, r ->
            GroupItem(
                index = i,
                count = shown.size,
                title = r.label,
                supporting = (listOf(r.group.ifEmpty { tr("No group") }) + r.tags).joinToString(" · ") +
                    (if (r.tunnel.isNotEmpty()) tr(" · reached through {0}", config.tunnelName(r.tunnel)) else "") +
                    if (home.state == "home" && r.key == home.key) tr(" · here now") else "",
                onClick = { onRouter(r.key) },
            )
        }
    }
    Note(tr("Tap a router for its name, its group, the tunnel that reaches it, and what each policy does on its network."))
}

/** Kept while the phone is turned: the router gives its policies once. */
private val CopiesSaver = listSaver<RouterCopies?, Any>(
    save = { if (it == null) emptyList() else listOf<Any>(it.enter, it.problem, it.id) + it.names },
    restore = { l -> if (l.isEmpty()) null else RouterCopies(l.drop(3).map { it as String }, l[0] as Int, l[1] as String, l[2] as String) },
)

private val EntrySaver = listSaver<PairEntry, Int>(save = { listOf(it.count) + it.numbers }, restore = { l -> PairEntry(l.drop(1).map { PairPick(it) }, l[0]) })

/**
 * Copies policies of this network's router into this device's list: their
 * rules, not the router's tunnels. askAtOnce: ask the router at once
 * (pictures in CI).
 */
@Composable
private fun CopyPolicies(model: AppModel, askAtOnce: Boolean) {
    val scope = rememberCoroutineScope()
    var copies by rememberSaveable(stateSaver = CopiesSaver) { mutableStateOf<RouterCopies?>(null) }
    var entry by rememberSaveable(stateSaver = EntrySaver) { mutableStateOf(PairEntry(count = 0)) }
    var picked by rememberSaveable(stateSaver = StringSetSaver) { mutableStateOf(emptySet<String>()) }
    var busy by remember { mutableStateOf(false) }
    // Which question to the router is the current one: the answer to a
    // closed dialog's is dropped.
    var turn by remember { mutableIntStateOf(0) }
    val ask: (List<Int>?) -> Unit = ask@{ icons ->
        // A second quick tap would use up another try.
        if (busy) return@ask
        busy = true
        val mine = ++turn
        scope.launch {
            val got = model.routerCopies(icons)
            if (mine != turn) return@launch
            got.onSuccess {
                copies = it
                entry = PairEntry(count = it.enter)
                picked = it.names.toSet()
            }.onFailure {
                val why = capital(it.message ?: tr("The router did not answer"))
                // Entered icons stay: they may be sent again when the
                // answer got lost.
                if (icons == null) model.message.value = why else copies = copies?.copy(problem = why)
            }
            busy = false
        }
    }
    val close = {
        turn++
        busy = false
        copies = null
    }
    LaunchedEffect(Unit) { if (askAtOnce) ask(null) }
    FilledTonalButton(
        onClick = { ask(null) },
        enabled = !busy,
        modifier = Modifier.padding(top = 8.dp),
    ) { Text(tr("Copy this router's policies")) }
    Note(tr("Makes policies of {0} with the same sites, networks and address ranges, in a folder named after the router. Tunnels with the same name on {1} are chosen; the router's keys never leave it.", model.here, model.here))
    val shown = copies ?: return
    // A tap beside the dialog must not lose what the router gives once.
    val keepOpen = DialogProperties(dismissOnClickOutside = false)
    // As wide as the screen, so that the icons are not too small to tap.
    val wide = DialogProperties(dismissOnClickOutside = false, usePlatformDefaultWidth = false)
    if (shown.enter > 0) {
        AlertDialog(
            onDismissRequest = close,
            properties = wide,
            modifier = Modifier.padding(horizontal = 12.dp),
            title = { Text(tr("Copy policies")) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    if (shown.problem.isNotEmpty()) Text(capital(shown.problem), color = MaterialTheme.colorScheme.error)
                    IconEntry(
                        prompt = tr("Tap the {0} icons the router shows, in the same order. The same icon can come more than once. To see them, open Policies on the router's Snake page and press “Let a device copy”.", shown.enter),
                        entry = entry,
                        action = tr("Continue"),
                        sent = if (busy) tr("Asking the router…") else null,
                        // The dialog has its own title, button and margins.
                        around = 560,
                        onChange = { change -> entry = change(entry) },
                    ) { ask(entry.numbers) }
                }
            },
            confirmButton = { TextButton(onClick = close) { Text(tr("Cancel")) } },
        )
        return
    }
    val all = shown.names
    AlertDialog(
        onDismissRequest = close,
        properties = keepOpen,
        title = { Text(tr("Copy policies")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (all.isEmpty()) Text(tr("This router offers no policy to copy."))
                all.forEach { name ->
                    val on = name in picked
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .toggleable(value = on, role = Role.Checkbox, onValueChange = { now -> picked = if (now) picked + name else picked - name })
                            .padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Checkbox(checked = on, onCheckedChange = null)
                        Text(name, modifier = Modifier.padding(start = 12.dp))
                    }
                }
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    val want = all.filter { it in picked }
                    close()
                    model.copyFromRouter(want, shown.id) { ok ->
                        if (ok) model.message.value = if (want.size == 1) tr("Copied 1 policy") else tr("Copied {0} policies", want.size)
                    }
                },
                enabled = picked.isNotEmpty(),
            ) { Text(tr("Copy")) }
        },
        dismissButton = { TextButton(onClick = close) { Text(tr("Cancel")) } },
    )
}

/** A saved router: its name and labels, the tunnel that reaches it, and what each policy does on its network. */
@Composable
fun RouterEditor(model: AppModel, config: Config, status: Status, key: String, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = config.savedRouter(key)
    if (original == null) {
        // Forgotten meanwhile.
        LaunchedEffect(Unit) { onDone() }
        return
    }
    var c by rememberDraft(model.drafts, "router") { config }
    // As in the policy editor: only what this page changes.
    fun part(of: Config) = of.savedRouter(key)?.let { r ->
        listOf(r.name, r.group, r.tags, r.tunnel) to of.policies.mapNotNull { p -> p.atRouters[key]?.let { p.id to it } }.toMap()
    }
    val base = rememberDraft(model.drafts, "router.base") { part(config) }
    var tags by rememberDraft(model.drafts, "router.tags") { original.tags.joinToString(", ") }
    var saving by remember { mutableStateOf(false) }
    val r = c.savedRouter(key) ?: original
    val setRouter: (RouterLink) -> Unit = { new -> c = c.copy(routers = c.routers.map { if (it.key == key) new else it }) }
    val finish: (Config) -> Unit = { new ->
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        // The home check runs once the core has the new router list.
        model.save(new, edit = Editing.OfRouter(key).takeIf { new.savedRouter(key) != null }) { ok -> if (ok) model.checkHome() }
        onDone()
    }
    val here = status.home.state == "home" && status.home.key == key
    val names = status.offered(r).orEmpty()
    EditorPage(
        title = original.label,
        snackbar = snackbar,
        canSave = !saving,
        onSave = save@{
            if (!model.unchanged(base, part(model.config.value))) return@save
            val list = tags.split(',', '，', '、').map { it.trim() }.filter { it.isNotEmpty() }.distinct()
            val draft = c.copy(routers = c.routers.map { if (it.key == key) it.copy(name = it.name.trim(), group = it.group.trim(), tags = list) else it })
            // Only this router and the policies' choices for it: a change made elsewhere meanwhile stays.
            finish(model.config.value.withRouterFrom(draft, key))
        },
        onBack = leaving(model.drafts, "router", { listOf(c, tags) }, onDone),
    ) {
        OutlinedTextField(
            value = r.name,
            onValueChange = { setRouter(r.copy(name = it)) },
            label = { Text(tr("Name")) },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
        )
        OutlinedTextField(
            value = r.group,
            onValueChange = { setRouter(r.copy(group = it)) },
            label = { Text(tr("Group")) },
            placeholder = { Text(tr("Home")) },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
        )
        OutlinedTextField(
            value = tags,
            onValueChange = { tags = it },
            label = { Text(tr("Tags")) },
            supportingText = { Text(tr("With commas between them. The group and tags are labels: they change no routing.")) },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
        )

        SectionTitle(tr("Tunnel that reaches this router"))
        Choice(listOf("" to tr("None")) + c.tunnels.map { it.id to it.label }, r.tunnel) { setRouter(r.copy(tunnel = it)) }
        Note(tr("A tunnel of {0} that ends at this router. Policies that go \"through a router\" use it away from the router's network, and the router then routes them by its own policies.", model.here))

        SectionTitle(tr("What each policy does on this router's network"))
        if (c.policies.none { it.from == null }) Note(tr("There is no policy yet."))
        c.policies.forEachIndexed { i, p ->
            // What a followed policy does is chosen on its router.
            if (p.from != null) return@forEachIndexed
            val place = p.atRouters[key] ?: Place()
            Text(
                "${i + 1}. ${p.name.ifEmpty { tr("Policy {0}", p.id) }}",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(top = 12.dp),
            )
            PlaceChooser(model, c, place, r, tr("As at other routers"), names, if (here) status.home.policies else emptyList()) { pl ->
                c = c.copy(
                    policies = c.policies.map {
                        if (it.id == p.id) it.copy(atRouters = if (pl.isSet) it.atRouters + (key to pl) else it.atRouters - key) else it
                    },
                )
            }
            if (!place.isSet) Note(tr("Now: {0}.", placeText(p.placeAt(key, c.mode), c, model.here)))
        }
        if (names.isEmpty() && c.policies.any { it.from == null }) {
            Note(nothingOffered(model, status, r))
        }

        Spacer(Modifier.height(16.dp))
        OutlinedButton(onClick = { finish(model.config.value.forgetRouter(key)) }, enabled = !saving) {
            Text(tr("Forget this router"), color = MaterialTheme.colorScheme.error)
        }
        Note(tr("Every policy's choice for this router goes with it.") + if (status.following(key) != null) tr(" The policies followed from it stay, as your own.") else "")
    }
}
