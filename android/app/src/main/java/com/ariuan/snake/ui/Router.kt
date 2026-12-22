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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.Role
import kotlinx.coroutines.launch
import com.ariuan.snake.PLACE_ROUTER_POLICY
import com.ariuan.snake.Place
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
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.sentence
import com.ariuan.snake.HomeStatus
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.MODE_ISOLATED
import com.ariuan.snake.OLD_ROUTER_GROUP
import com.ariuan.snake.RouterLink
import com.ariuan.snake.Status

@Composable
fun RouterScreen(config: Config, status: Status, routing: Boolean, model: AppModel, onRouter: (String) -> Unit, onComputers: () -> Unit) {
    val connected = config.mode == MODE_CONNECTED
    val home = status.home
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
        ) {
            ToggleButton(
                checked = !connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_ISOLATED)) },
                shapes = ButtonGroupDefaults.connectedLeadingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text("Alone") }
            ToggleButton(
                checked = connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_CONNECTED)) { ok -> if (ok) model.checkHome() } },
                shapes = ButtonGroupDefaults.connectedTrailingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text("With a snake router") }
        }
        Note(
            if (connected) {
                "On the home network the router carries the traffic, and ${model.here} only tells it which of the router's policies a connection follows. Away from home ${model.here} uses its own tunnels. The router never gives its tunnel keys to ${model.here}."
            } else {
                "${sentence(model.here).removeSuffix(".")} routes by itself, with its own tunnels, everywhere."
            },
        )
        if (!connected) {
            SavedRouters(config, home, onRouter)
            if (model.there == null) ComputersRow(onComputers)
            return@Column
        }

        SectionTitle("This network")
        Group {
            val rows = buildList {
                add(
                    when {
                        !routing -> "Snake is off" to "Switch Snake on to look for the router."
                        home.state == "home" -> homeTitle(home) to when (home.marking) {
                            "tag" -> "Connections are handed to the router by a tag on their packets."
                            "register" -> "Tags do not arrive, so the router is told about each connection."
                            else -> "The router cannot be told which policy a connection follows."
                        }

                        home.state == "found" -> "A snake router is here" to "It is not one of your saved routers."
                        else -> "Away from home" to home.error.ifEmpty { "No snake router on this network." }.replaceFirstChar { it.uppercase() }
                    },
                )
                if (home.router.isNotEmpty()) add("Router" to listOf(home.router, home.version).filter { it.isNotEmpty() }.joinToString(" · "))
                if (home.fingerprint.isNotEmpty()) add("Key fingerprint" to home.fingerprint)
            }
            rows.forEachIndexed { i, (title, text) -> GroupItem(index = i, count = rows.size, title = title, supporting = text) }
        }
        if (home.state == "home" && home.error.isNotEmpty()) Note(home.error.replaceFirstChar { it.uppercase() })

        Row(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (home.state == "found" && home.key.isNotEmpty()) {
                // Saved into the group "Home"; groups are what policies
                // choose a router policy for.
                Button(onClick = {
                    model.save(config.copy(routers = config.routers + RouterLink(key = home.key, name = "Home", group = OLD_ROUTER_GROUP))) { ok -> if (ok) model.checkHome() }
                }) {
                    Text("Use this router as home")
                }
            }
            if (routing) FilledTonalButton(onClick = { model.checkHome() }) { Text("Look again") }
            if (home.state == "home" && config.savedRouter(home.key) != null) {
                OutlinedButton(onClick = { onRouter(home.key) }) { Text("Router settings") }
            }
        }
        if (home.state == "home" && config.savedRouter(home.key) != null) CopyPolicies(model)
        if (home.state == "found") {
            Note("Compare the fingerprint with the one the router shows in its policy editor (\"Offer to the snake app on devices\") before you use it.")
        }

        if (home.policies.isNotEmpty()) {
            SectionTitle("Policies the router offers")
            Group {
                home.policies.forEachIndexed { i, p ->
                    val used = config.policies.filter { own ->
                        val pl = own.placeAt(home.key)
                        pl.action == PLACE_ROUTER_POLICY && pl.routerPolicy == p.name
                    }.map { it.name }
                    GroupItem(
                        index = i,
                        count = home.policies.size,
                        title = p.name,
                        supporting = (if (used.isEmpty()) "Not used by a policy of ${model.here}" else "Used by " + used.joinToString(", ")) +
                            if (p.restricted) " · only for some devices" else "",
                    )
                }
            }
            Note("Choose one in a policy of ${model.here} (its Routers tab), or for every policy at once in the router's settings below.")
        }
        SavedRouters(config, home, onRouter)
        if (home.missing.isNotEmpty()) {
            Note("Not offered by the router any more: " + home.missing.joinToString(", ") + ". Those policies follow their kill switch at home.")
        }
        if (model.there == null) ComputersRow(onComputers)
    }
}

/** The way to the computers this phone manages. */
@Composable
private fun ComputersRow(onClick: () -> Unit) {
    SectionTitle("Computers")
    Group {
        GroupItem(index = 0, count = 1, title = "Manage your computers", supporting = "Snake on a Mac, a Windows PC or a Linux computer on this network", onClick = onClick)
    }
}

/** "At Flat (Home)": the saved router's name and group, when it has them. */
private fun homeTitle(home: HomeStatus): String {
    val name = home.name.ifEmpty { "home" }
    return if (home.group.isNotEmpty() && home.group != home.name) "At $name (${home.group})" else "At $name"
}

@Composable
private fun SavedRouters(config: Config, home: HomeStatus, onRouter: (String) -> Unit) {
    if (config.routers.isEmpty()) return
    SectionTitle("Saved routers")
    Group {
        config.routers.forEachIndexed { i, r ->
            GroupItem(
                index = i,
                count = config.routers.size,
                title = r.label,
                supporting = (listOf(r.group.ifEmpty { "No group" }) + r.tags).joinToString(" · ") +
                    (if (r.tunnel.isNotEmpty()) " · reached through ${config.tunnelName(r.tunnel)}" else "") +
                    if (home.state == "home" && r.key == home.key) " · here now" else "",
                onClick = { onRouter(r.key) },
            )
        }
    }
    Note("Tap a router for its name, its group, the tunnel that reaches it, and what each policy does on its network.")
}

/** Copies policies of this network's router into this device's list: their rules, not the router's tunnels. */
@Composable
private fun CopyPolicies(model: AppModel) {
    val scope = rememberCoroutineScope()
    var names by remember { mutableStateOf<List<String>?>(null) }
    var picked by remember { mutableStateOf(emptySet<String>()) }
    var busy by remember { mutableStateOf(false) }
    FilledTonalButton(
        onClick = {
            busy = true
            scope.launch {
                model.routerCopies()
                    .onSuccess {
                        names = it
                        picked = it.toSet()
                    }
                    .onFailure { model.message.value = (it.message ?: "The router did not answer").replaceFirstChar { c -> c.uppercase() } }
                busy = false
            }
        },
        enabled = !busy,
        modifier = Modifier.padding(top = 8.dp),
    ) { Text("Copy this router's policies") }
    Note("Makes policies of ${model.here} with the same sites, networks and address ranges, in a folder named after the router. Tunnels with the same name on ${model.here} are chosen; the router's keys never leave it.")
    val all = names ?: return
    AlertDialog(
        onDismissRequest = { names = null },
        title = { Text("Copy policies") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (all.isEmpty()) Text("This router offers no policy to copy.")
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
                    names = null
                    model.copyFromRouter(want) { ok ->
                        if (ok) model.message.value = if (want.size == 1) "Copied 1 policy" else "Copied ${want.size} policies"
                    }
                },
                enabled = picked.isNotEmpty(),
            ) { Text("Copy") }
        },
        dismissButton = { TextButton(onClick = { names = null }) { Text("Cancel") } },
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
    val names = ((if (here) status.home.policies.map { it.name } else emptyList()) + r.offered).distinct()
    EditorPage(
        title = original.label,
        snackbar = snackbar,
        canSave = !saving,
        onSave = save@{
            if (!model.unchanged(base, part(model.config.value))) return@save
            val list = tags.split(',').map { it.trim() }.filter { it.isNotEmpty() }.distinct()
            val draft = c.copy(routers = c.routers.map { if (it.key == key) it.copy(name = it.name.trim(), group = it.group.trim(), tags = list) else it })
            // Only this router and the policies' choices for it: a change made elsewhere meanwhile stays.
            finish(model.config.value.withRouterFrom(draft, key))
        },
        onBack = onDone,
    ) {
        OutlinedTextField(
            value = r.name,
            onValueChange = { setRouter(r.copy(name = it)) },
            label = { Text("Name") },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
        )
        OutlinedTextField(
            value = r.group,
            onValueChange = { setRouter(r.copy(group = it)) },
            label = { Text("Group") },
            placeholder = { Text("Home") },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
        )
        OutlinedTextField(
            value = tags,
            onValueChange = { tags = it },
            label = { Text("Tags") },
            supportingText = { Text("With commas between them. The group and tags are labels: they change no routing.") },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
        )

        SectionTitle("Tunnel that reaches this router")
        Choice(listOf("" to "None") + c.tunnels.map { it.id to it.label }, r.tunnel) { setRouter(r.copy(tunnel = it)) }
        Note("A tunnel of ${model.here} that ends at this router. Policies that go \"through a router\" use it away from the router's network, and the router then routes them by its own policies.")

        SectionTitle("What each policy does on this router's network")
        if (c.policies.isEmpty()) Note("There is no policy yet.")
        c.policies.forEachIndexed { i, p ->
            val place = p.atRouters[key] ?: Place()
            Text(
                "${i + 1}. ${p.name.ifEmpty { "Policy ${p.id}" }}",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(top = 12.dp),
            )
            PlaceChooser(model, c, place, r, "As at other routers", names) { pl ->
                c = c.copy(
                    policies = c.policies.map {
                        if (it.id == p.id) it.copy(atRouters = if (pl.isSet) it.atRouters + (key to pl) else it.atRouters - key) else it
                    },
                )
            }
            if (!place.isSet) Note("Now: ${placeText(p.placeAt(key), c, model.here)}.")
        }
        if (names.isEmpty() && c.policies.isNotEmpty()) {
            Note("This router's own policies show as choices once ${model.here} has been on its network with Snake on.")
        }

        Spacer(Modifier.height(16.dp))
        OutlinedButton(onClick = { finish(model.config.value.forgetRouter(key)) }, enabled = !saving) {
            Text("Forget this router", color = MaterialTheme.colorScheme.error)
        }
        Note("Every policy's choice for this router goes with it.")
    }
}
