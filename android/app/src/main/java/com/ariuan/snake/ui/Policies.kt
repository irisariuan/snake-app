@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.profile
import com.ariuan.snake.Status
import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.core.content.edit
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
import com.ariuan.snake.ACTION_VIA
import com.ariuan.snake.FALLBACK_BLOCK
import com.ariuan.snake.Folder
import com.ariuan.snake.ListEntry
import com.ariuan.snake.listEntries
import com.ariuan.snake.Policy
import com.ariuan.snake.PolicyRow
import com.ariuan.snake.policyRows
import com.ariuan.snake.stepRow

@Composable
fun PoliciesScreen(config: Config, status: Status, model: AppModel, onProfiles: () -> Unit, onEdit: (Int) -> Unit, onFolder: (String) -> Unit, startOrdering: Boolean = false) {
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 96.dp),
    ) {
        var ordering by remember { mutableStateOf(startOrdering) }
        ProfileRow(config, status, onProfiles)
        Spacer(Modifier.height(12.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Note(
                if (config.policies.isEmpty()) {
                    "A policy says which apps, sites or addresses go through which tunnel, through a router, out directly, or are blocked."
                } else {
                    "Policies are tried by their number: the first one that matches a connection decides. Everything else goes out directly."
                },
                modifier = Modifier.weight(1f),
            )
            if (config.policies.size > 1) {
                TextButton(onClick = { ordering = !ordering }) { Text(if (ordering) "Done" else "Reorder") }
            }
        }
        // Policies outside the running profile are left out.
        val running = status.profile?.let { config.profile(it.id) }
        @Composable
        fun row(p: Policy, number: Int, index: Int, count: Int) {
            GroupItem(
                index = index,
                count = count,
                title = p.name.ifEmpty { "Policy ${p.id}" },
                supporting = summary(p, config) + (running?.let { if (p.id in it.policies) "" else " · Not in ${it.name}" } ?: ""),
                leading = {
                    Text("$number", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                },
                trailing = {
                    if (ordering) {
                        val rows = config.policyRows()
                        val at = rows.indexOf(PolicyRow.PolicyItem(p.id))
                        // An arrow is on only when its step changes something.
                        StepButtons(p.name.ifEmpty { "Policy ${p.id}" }, config.stepRow(rows, at, true) != config, config.stepRow(rows, at, false) != config) { up ->
                            model.save(config.stepRow(rows, at, up))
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

        // Closed folders, kept on the phone between launches (by name).
        val context = LocalContext.current
        val prefs = remember { context.getSharedPreferences(POLICIES_PREFS, Context.MODE_PRIVATE) }
        var closed by remember { mutableStateOf(prefs.getStringSet(CLOSED_FOLDERS, null)?.toSet() ?: emptySet()) }
        fun setOpen(name: String, open: Boolean) {
            closed = if (open) closed - name else closed + name
            prefs.edit { putStringSet(CLOSED_FOLDERS, closed) }
        }

        if (ordering) {
            // One flat list with the folders' headers as rows, as on the Mac:
            // arrows step a policy through, out of and into folders, and a
            // header's arrows move the whole folder. Closed folders open here.
            val rows = config.policyRows()
            val numbers = config.policies.withIndex().associate { it.value.id to it.index + 1 }
            var k = 0
            while (k < rows.size) {
                when (val r = rows[k]) {
                    is PolicyRow.FolderRow -> {
                        val at = k
                        Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(r.name, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary, modifier = Modifier.weight(1f).padding(start = 16.dp))
                            // An empty folder sits below the policies: its arrows only move it among the other empty ones.
                            StepButtons("folder ${r.name}", config.stepRow(rows, at, true) != config, config.stepRow(rows, at, false) != config) { up ->
                                model.save(config.stepRow(rows, at, up))
                            }
                        }
                        k++
                    }
                    is PolicyRow.PolicyItem -> {
                        var end = k
                        while (end < rows.size && rows[end] is PolicyRow.PolicyItem) end++
                        val run = rows.subList(k, end).mapNotNull { x -> config.policies.firstOrNull { it.id == (x as PolicyRow.PolicyItem).id } }
                        Group(Modifier.padding(top = if (k > 0 && rows[k - 1] !is PolicyRow.FolderRow) 12.dp else 0.dp)) {
                            run.forEachIndexed { n, p -> row(p, numbers[p.id] ?: 0, n, run.size) }
                        }
                        k = end
                    }
                }
            }
        } else {
            // Policies outside folders that follow each other share a group.
            val entries = config.listEntries()
            var i = 0
            while (i < entries.size) {
                when (val e = entries[i]) {
                    is ListEntry.One -> {
                        var end = i
                        while (end < entries.size && entries[end] is ListEntry.One) end++
                        val run = entries.subList(i, end).map { it as ListEntry.One }
                        Group(Modifier.padding(top = if (i > 0) 12.dp else 0.dp)) {
                            run.forEachIndexed { k, one -> row(one.policy, one.number, k, run.size) }
                        }
                        i = end
                    }

                    is ListEntry.InFolder -> {
                        val name = e.folder.name
                        val open = name !in closed
                        FolderHeader(e.folder, e.policies.size, open, { setOpen(name, it) }, config, model, onFolder)
                        // A closed folder shows only its header (Compose
                        // AnimatedVisibility: expands and shrinks in place).
                        AnimatedVisibility(visible = open, enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
                            if (e.policies.isEmpty()) {
                                Note("No policy is in this folder. Choose the folder in a policy's Rules tab.")
                            } else {
                                Group {
                                    e.policies.forEachIndexed { k, (p, number) -> row(p, number, k, e.policies.size) }
                                }
                            }
                        }
                        i++
                    }
                }
            }
        }

        Note("A setting a policy leaves open comes from its folder, then from the global settings (the gear at the top).")
    }
}

/** Where the Policies page keeps which folders are closed. */
const val POLICIES_PREFS = "policies"
const val CLOSED_FOLDERS = "closed_folders"

/**
 * A folder's name over its policies, with the switch that turns them all
 * off. Tapping the name (or the arrow) closes and opens the folder; the
 * arrow points down when open and to the side when closed, and a closed
 * folder says how many policies it holds. TalkBack hears "Expanded" or
 * "Collapsed" and gets expand/collapse actions (Compose semantics
 * stateDescription, expand, collapse).
 */
@Composable
private fun FolderHeader(
    folder: Folder,
    count: Int,
    open: Boolean,
    setOpen: (Boolean) -> Unit,
    config: Config,
    model: AppModel,
    onFolder: (String) -> Unit,
) {
    val turn by animateFloatAsState(if (open) 0f else -90f, label = "folder arrow")
    Row(modifier = Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            modifier = Modifier
                .weight(1f)
                .heightIn(min = 48.dp)
                .clickable(onClickLabel = if (open) "Collapse" else "Expand") { setOpen(!open) }
                .semantics(mergeDescendants = true) {
                    stateDescription = if (open) "Expanded" else "Collapsed"
                    if (open) collapse { setOpen(false); true } else expand { setOpen(true); true }
                },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Filled.KeyboardArrowDown,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier
                    .padding(start = 8.dp)
                    .rotate(turn),
            )
            Column(Modifier.weight(1f)) {
                SectionTitle(folder.name)
                when {
                    folder.off -> Note("Off: none of its policies routes.")
                    !open -> Note(if (count == 1) "1 policy" else "$count policies")
                }
            }
        }
        TextButton(onClick = { onFolder(folder.name) }) { Text("Settings") }
        Switch(
            checked = !folder.off,
            onCheckedChange = { on ->
                model.save(config.copy(folders = config.folders.map { if (it.name == folder.name) it.copy(off = !on) else it }))
            },
            modifier = Modifier.padding(start = 4.dp, end = 16.dp),
        )
    }
}

internal fun summary(p: Policy, config: Config): String {
    val what = buildList {
        if (p.allTraffic) add("all traffic")
        if (p.apps.isNotEmpty()) add(if (p.apps.size == 1) "1 app" else "${p.apps.size} apps")
        if (p.domains.isNotEmpty()) add(if (p.domains.size == 1) "1 site" else "${p.domains.size} sites")
        if (p.asns.isNotEmpty()) add(if (p.asns.size == 1) "1 network" else "${p.asns.size} networks")
        if (p.cidrs.isNotEmpty()) add(if (p.cidrs.size == 1) "1 address range" else "${p.cidrs.size} address ranges")
        if (p.lists.isNotEmpty()) add(if (p.lists.size == 1) "1 list" else "${p.lists.size} lists")
    }.joinToString(", ").ifEmpty { "Nothing chosen yet" }.replaceFirstChar { it.uppercase() }
    val names = config.tunnelsOf(p).map { config.tunnelName(it) }
    val own = if (names.isEmpty()) "no tunnel chosen" else "through " + names.joinToString(", then ")
    val where = when (p.effectiveAction) {
        ACTION_BLOCK -> "blocked"
        ACTION_DIRECT -> "direct"
        ACTION_VIA -> "through the router " + (config.savedRouter(p.via)?.label ?: "(not chosen)")
        else -> own
    }
    val tunnels = p.effectiveAction == ACTION_TUNNEL || (p.effectiveAction == ACTION_VIA && p.viaFallback != FALLBACK_BLOCK)
    val atRouter = p.routerPolicyNames
    return "$what · $where" +
        (if (atRouter.isNotEmpty()) " · at routers: ${atRouter.joinToString(", ")}" else "") +
        if (tunnels && config.killSwitchOf(p)) " · kill switch" else ""
}

/** Up and down arrows of Reorder mode, named for TalkBack ("Move Work up"). */
@Composable
private fun StepButtons(what: String, canUp: Boolean, canDown: Boolean, step: (up: Boolean) -> Unit) {
    Row {
        IconButton(onClick = { step(true) }, enabled = canUp) {
            Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Move $what up")
        }
        IconButton(onClick = { step(false) }, enabled = canDown) {
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Move $what down")
        }
    }
}
