@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.ariuan.snake.ACTION_BLOCK
import com.ariuan.snake.ACTION_DIRECT
import com.ariuan.snake.ACTION_TUNNEL
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.InstalledApp
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.Policy
import com.ariuan.snake.Status
import com.ariuan.snake.appRule
import com.ariuan.snake.packageOfRule

@Composable
fun PoliciesScreen(config: Config, model: AppModel, onEdit: (Int) -> Unit) {
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 96.dp),
    ) {
        if (config.policies.isEmpty()) {
            Note("A policy says which apps, names or addresses go through which tunnel, go out directly, or are blocked. The first policy that matches a connection decides.")
            return@Column
        }
        var ordering by remember { mutableStateOf(false) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Note(
                "Policies are tried from the top: the first one that matches a connection decides. Everything else goes out directly.",
                modifier = Modifier.weight(1f),
            )
            if (config.policies.size > 1) {
                TextButton(onClick = { ordering = !ordering }) { Text(if (ordering) "Done" else "Reorder") }
            }
        }
        // Moves the policy at index i by one place and saves the order.
        fun move(i: Int, by: Int) {
            val j = i + by
            if (j < 0 || j >= config.policies.size) return
            val list = config.policies.toMutableList()
            val moved = list.removeAt(i)
            list.add(j, moved)
            model.save(config.copy(policies = list))
        }
        Group {
            config.policies.forEachIndexed { i, p ->
                GroupItem(
                    index = i,
                    count = config.policies.size,
                    title = p.name.ifEmpty { "Policy ${p.id}" },
                    supporting = summary(p, config),
                    leading = {
                        Text(
                            "${i + 1}",
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    trailing = {
                        if (ordering) {
                            Row {
                                IconButton(onClick = { move(i, -1) }, enabled = i > 0) {
                                    Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Move up")
                                }
                                IconButton(onClick = { move(i, 1) }, enabled = i < config.policies.size - 1) {
                                    Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Move down")
                                }
                            }
                        } else {
                            Switch(
                                checked = p.enabled,
                                onCheckedChange = { on ->
                                    model.save(config.copy(policies = config.policies.map { if (it.id == p.id) it.copy(enabled = on) else it }))
                                },
                            )
                        }
                    },
                    onClick = { onEdit(p.id) },
                )
            }
        }
    }
}

private fun summary(p: Policy, config: Config): String {
    val what = buildList {
        if (p.apps.isNotEmpty()) add(if (p.apps.size == 1) "1 app" else "${p.apps.size} apps")
        if (p.domains.isNotEmpty()) add(if (p.domains.size == 1) "1 name" else "${p.domains.size} names")
        if (p.cidrs.isNotEmpty()) add(if (p.cidrs.size == 1) "1 address range" else "${p.cidrs.size} address ranges")
        if (p.lists.isNotEmpty()) add(if (p.lists.size == 1) "1 list" else "${p.lists.size} lists")
    }.joinToString(", ").ifEmpty { "Nothing chosen yet" }
    val where = when (p.effectiveAction) {
        ACTION_BLOCK -> "blocked"
        ACTION_DIRECT -> "direct"
        else -> {
            val names = p.tunnels.map { id -> config.tunnel(id)?.name?.ifEmpty { id } ?: id }
            val own = if (names.isEmpty()) "no tunnel chosen" else "through " + names.joinToString(", then ")
            val atRouter = p.routerPolicyNames
            if (atRouter.isNotEmpty()) "$own; at home: ${atRouter.joinToString(", ")}" else own
        }
    }
    return "$what · $where" + if (p.killSwitch && p.effectiveAction == ACTION_TUNNEL) " · kill switch" else ""
}

@Composable
fun PolicyEditor(
    model: AppModel,
    config: Config,
    status: Status,
    original: Policy?,
    snackbar: SnackbarHostState,
    onDone: () -> Unit,
) {
    var p by remember { mutableStateOf(original ?: config.newPolicy()) }
    // Names and address ranges are edited as text, one per line.
    var domains by remember { mutableStateOf(p.domains.joinToString("\n")) }
    var cidrs by remember { mutableStateOf(p.cidrs.joinToString("\n")) }
    var picking by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }

    fun lines(s: String) = s.lines().map { it.trim() }.filter { it.isNotEmpty() }

    val save: () -> Unit = {
        val out = p.copy(name = p.name.trim(), domains = lines(domains), cidrs = lines(cidrs))
        val policies = if (original == null) config.policies + out else config.policies.map { if (it.id == out.id) out else it }
        saving = true
        model.save(config.copy(policies = policies)) { ok ->
            saving = false
            if (ok) onDone()
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (original == null) "New policy" else "Policy") },
                navigationIcon = {
                    IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                },
                actions = {
                    TextButton(onClick = save, enabled = !saving && p.name.isNotBlank()) { Text("Save") }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp),
        ) {
            OutlinedTextField(
                value = p.name,
                onValueChange = { p = p.copy(name = it) },
                label = { Text("Name") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )

            SectionTitle("What happens to its connections")
            val actions = listOf(ACTION_TUNNEL to "Tunnel", ACTION_DIRECT to "Direct", ACTION_BLOCK to "Block")
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                actions.forEachIndexed { i, (value, label) ->
                    SegmentedButton(
                        selected = p.effectiveAction == value,
                        onClick = { p = p.copy(action = if (value == ACTION_TUNNEL) "" else value) },
                        shape = SegmentedButtonDefaults.itemShape(index = i, count = actions.size),
                        label = { Text(label) },
                    )
                }
            }

            if (p.effectiveAction == ACTION_TUNNEL) {
                SectionTitle("Tunnels, in the order they are tried")
                if (config.tunnels.isEmpty()) {
                    Note("There is no tunnel yet. Add one on the Tunnels page.")
                } else {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        // Chosen ones first, in their order.
                        val chosen = p.tunnels.mapNotNull { id -> config.tunnel(id) }
                        val rest = config.tunnels.filter { it.id !in p.tunnels }
                        (chosen + rest).forEach { t ->
                            val at = p.tunnels.indexOf(t.id)
                            FilterChip(
                                selected = at >= 0,
                                onClick = {
                                    p = p.copy(tunnels = if (at >= 0) p.tunnels - t.id else p.tunnels + t.id)
                                },
                                label = { Text(if (at >= 0 && p.tunnels.size > 1) "${at + 1}. ${t.name.ifEmpty { t.id }}" else t.name.ifEmpty { t.id }) },
                            )
                        }
                    }
                }

                val offered = status.home.policies.map { it.name }
                if (config.mode == MODE_CONNECTED || p.routerPolicyNames.isNotEmpty()) {
                    SectionTitle("At home, use the router's policy")
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            selected = p.routerPolicy.isEmpty(),
                            onClick = { p = p.copy(routerPolicy = "") },
                            label = { Text("None") },
                        )
                        (offered + listOfNotNull(p.routerPolicy.takeIf { it.isNotEmpty() && it !in offered })).forEach { name ->
                            FilterChip(
                                selected = p.routerPolicy == name,
                                onClick = { p = p.copy(routerPolicy = name) },
                                label = { Text(name) },
                            )
                        }
                    }
                    Note(
                        if (offered.isEmpty()) "The router's policies show here when this device is at home and Snake is on."
                        else "At home the router carries these connections by its own policy; away from home the tunnels above are used.",
                    )
                    // Another choice per group of saved routers (Home,
                    // Office, ...), shown once there is more than one
                    // group or a choice was made before.
                    val groups = (config.routerGroups + p.groupPolicies.keys).distinct()
                    if (groups.size > 1 || p.groupPolicies.isNotEmpty()) {
                        groups.forEach { group ->
                            val own = p.groupPolicies[group]
                            SectionTitle("At routers of the group $group")
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                FilterChip(
                                    selected = own == null,
                                    onClick = { p = p.copy(groupPolicies = p.groupPolicies - group) },
                                    label = { Text("Same as above") },
                                )
                                FilterChip(
                                    selected = own == "",
                                    onClick = { p = p.copy(groupPolicies = p.groupPolicies + (group to "")) },
                                    label = { Text("Router decides") },
                                )
                                (offered + listOfNotNull(own?.takeIf { it.isNotEmpty() && it !in offered })).forEach { name ->
                                    FilterChip(
                                        selected = own == name,
                                        onClick = { p = p.copy(groupPolicies = p.groupPolicies + (group to name)) },
                                        label = { Text(name) },
                                    )
                                }
                            }
                        }
                    }
                }

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("Kill switch", style = MaterialTheme.typography.titleMedium)
                        Text(
                            "When no tunnel of this policy works, block its connections instead of letting them out directly.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Switch(checked = p.killSwitch, onCheckedChange = { p = p.copy(killSwitch = it) }, modifier = Modifier.padding(start = 12.dp))
                }
            }

            SectionTitle("Apps")
            if (p.apps.isNotEmpty()) {
                Group {
                    p.apps.forEachIndexed { i, rule ->
                        val pkg = packageOfRule(rule)
                        GroupItem(
                            index = i,
                            count = p.apps.size,
                            title = if (pkg != null) model.label(pkg) else rule,
                            supporting = pkg,
                            leading = { AppIcon(pkg?.let { model.icon(it) }, if (pkg != null) model.label(pkg) else rule) },
                            trailing = {
                                IconButton(onClick = { p = p.copy(apps = p.apps - rule) }) {
                                    Icon(Icons.Filled.Close, contentDescription = "Remove")
                                }
                            },
                        )
                    }
                }
            }
            FilledTonalButton(onClick = { picking = true }, modifier = Modifier.padding(top = 8.dp)) { Text("Choose apps") }

            SectionTitle("Names")
            OutlinedTextField(
                value = domains,
                onValueChange = { domains = it },
                placeholder = { Text("example.com\n*.example.org") },
                supportingText = { Text("One per line, in the router's rule format. A name covers its subdomains.") },
                minLines = 3,
                modifier = Modifier.fillMaxWidth(),
            )

            SectionTitle("Address ranges")
            OutlinedTextField(
                value = cidrs,
                onValueChange = { cidrs = it },
                placeholder = { Text("203.0.113.0/24") },
                supportingText = { Text("One per line.") },
                minLines = 2,
                modifier = Modifier.fillMaxWidth(),
            )
            Note("With apps and names or ranges together, a connection must come from one of the apps and go to one of the names or ranges. A policy with only apps takes everything those apps do. A policy with nothing chosen matches nothing (for everything, use the ranges 0.0.0.0/0 and ::/0).")

            if (original != null) {
                Spacer(Modifier.height(16.dp))
                OutlinedButton(
                    onClick = {
                        saving = true
                        model.save(config.copy(policies = config.policies.filter { it.id != original.id })) { ok ->
                            saving = false
                            if (ok) onDone()
                        }
                    },
                    enabled = !saving,
                ) { Text("Delete policy", color = MaterialTheme.colorScheme.error) }
            }
        }
    }

    if (picking) {
        AppPicker(
            model = model,
            chosen = p.apps.mapNotNull { packageOfRule(it) }.toSet(),
            onDismiss = { picking = false },
            onChosen = { packages ->
                // Rules in other forms (typed by hand elsewhere) are kept.
                val others = p.apps.filter { packageOfRule(it) == null }
                p = p.copy(apps = others + packages.sorted().map { appRule(it) })
                picking = false
            },
        )
    }
}

/** Every installed app with a tick box; apps the person can open come first. */
@Composable
private fun AppPicker(model: AppModel, chosen: Set<String>, onDismiss: () -> Unit, onChosen: (Set<String>) -> Unit) {
    val apps by produceState<List<InstalledApp>?>(initialValue = null) { value = model.installedApps() }
    var picked by remember { mutableStateOf(chosen) }
    var query by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Choose apps") },
        text = {
            Column {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("Search") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                val all = apps
                if (all == null) {
                    Text("Reading the installed apps…", modifier = Modifier.padding(top = 16.dp))
                } else {
                    val q = query.trim().lowercase()
                    val shown = all.filter { q.isEmpty() || it.label.lowercase().contains(q) || it.packageName.contains(q) }
                    LazyColumn(
                        Modifier
                            .fillMaxWidth()
                            .heightIn(max = 420.dp),
                    ) {
                        items(shown, key = { it.packageName }) { app ->
                            val on = app.packageName in picked
                            ListItem(
                                headlineContent = { Text(app.label, maxLines = 1) },
                                leadingContent = { AppIcon(model.icon(app.packageName), app.label) },
                                supportingContent = { Text(app.packageName, maxLines = 1) },
                                trailingContent = { Checkbox(checked = on, onCheckedChange = null) },
                                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                                modifier = Modifier.toggleable(
                                    value = on,
                                    role = Role.Checkbox,
                                    onValueChange = { now -> picked = if (now) picked + app.packageName else picked - app.packageName },
                                ),
                            )
                        }
                    }
                }
            }
        },
        confirmButton = { Button(onClick = { onChosen(picked) }) { Text("Done") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
