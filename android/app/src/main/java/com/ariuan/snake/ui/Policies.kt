@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.profile
import com.ariuan.snake.shownProfile
import com.ariuan.snake.withSwitch
import com.ariuan.snake.Status
import com.ariuan.snake.policyWayLine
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.core.content.edit
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenu
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.foundation.layout.Box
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Folder
import com.ariuan.snake.R
import com.ariuan.snake.depthOf
import com.ariuan.snake.onlyHere
import com.ariuan.snake.hissRules
import com.ariuan.snake.isHiss
import com.ariuan.snake.parentOf
import com.ariuan.snake.folderIsIn
import com.ariuan.snake.Policy
import com.ariuan.snake.ShownPath
import com.ariuan.snake.PolicyRow
import com.ariuan.snake.policyRows
import com.ariuan.snake.routerName
import com.ariuan.snake.stepRow
import com.ariuan.snake.tr

@Composable
fun PoliciesScreen(config: Config, status: Status, model: AppModel, onProfiles: () -> Unit, onLists: () -> Unit, onEdit: (Int) -> Unit, onFolder: (String) -> Unit, startOrdering: Boolean = false, startTesting: Boolean = false, onDefault: (() -> Unit)? = null, onExtensions: (() -> Unit)? = null, onYes: (Int) -> Unit = onEdit, onUpdate: (String) -> Unit = { onLists() }) {
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 96.dp),
    ) {
        var ordering by rememberSaveable { mutableStateOf(startOrdering) }
        var testing by rememberSaveable { mutableStateOf(startTesting) }
        var path by rememberSaveable(stateSaver = ShownPathSaver) { mutableStateOf<ShownPath?>(null) }
        path?.let { PathDialog(model, it) { path = null } }
        var making by rememberSaveable { mutableStateOf<Int?>(null) }
        config.policies.firstOrNull { it.id == making && it.from != null }?.let { MakeOwnDialog(model, it, { making = null }) }
        val knowsOwn = knows(model, "follow_own")
        if (testing) TestConnection(model, config, sample = startTesting && model.demo) { testing = false }
        // Interception is only this phone's own.
        if (model.there == null) InterceptionNotices(config, onYes, onUpdate)
        ProfileRow(config, status, onProfiles, onLists, onDefault, onExtensions)
        Spacer(Modifier.height(12.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Note(
                if (config.policies.isEmpty()) {
                    tr("A policy says which apps, sites or addresses go through which tunnel, through a router, out directly, or are blocked.")
                } else {
                    tr("Policies are tried by their number: the first one that matches a connection decides. Everything else goes out directly.")
                },
                modifier = Modifier.weight(1f),
            )
            if (config.policies.size > 1) {
                TextButton(onClick = { ordering = !ordering }) { Text(if (ordering) tr("Done") else tr("Reorder")) }
            }
        }
        TextButton(onClick = { testing = true }) { Text(tr("Test a connection")) }
        // Each profile keeps its own switches: the rows show the running one's.
        val shown = config.shownProfile(status)
        val sync = model.sync?.view?.collectAsStateWithLifecycle()?.value
        val syncs = sync != null && sync.paired && sync.on
        @Composable
        fun row(p: Policy, number: Int, index: Int, count: Int) {
            GroupItem(
                index = index,
                count = count,
                title = p.name.ifEmpty { tr("Policy {0}", p.id) },
                supporting = summary(p, config, status, shown, syncs),
                leading = {
                    Text("$number", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                },
                trailing = {
                    if (ordering) {
                        val rows = config.policyRows()
                        val at = rows.indexOf(PolicyRow.PolicyItem(p.id))
                        // An arrow is on only when its step changes something.
                        StepButtons(p.name.ifEmpty { tr("Policy {0}", p.id) }, config.stepRow(rows, at, true) != config, config.stepRow(rows, at, false) != config) { up ->
                            model.save(config.stepRow(rows, at, up))
                        }
                    } else {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            PathMenu(p.name.ifEmpty { tr("Policy {0}", p.id) }, onOwn = if (p.from != null && knowsOwn) ({ making = p.id }) else null) { path = ShownPath.of(p) }
                            // The running profile's switch (no profile: the policy's own).
                            Switch(
                                checked = config.switchOn(p.id, shown),
                                onCheckedChange = { on -> model.save(config.withSwitch(p.id, on, shown)) },
                            )
                        }
                    }
                },
                onClick = { onEdit(p.id) },
            )
        }

        // Closed folders, kept on the phone between launches (by name; a computer's apart).
        val key = CLOSED_FOLDERS + (model.there?.let { "." + it.computer.value.id } ?: "")
        val context = LocalContext.current
        val prefs = remember { context.getSharedPreferences(POLICIES_PREFS, Context.MODE_PRIVATE) }
        var closed by remember { mutableStateOf(prefs.getStringSet(key, null)?.toSet() ?: emptySet()) }
        fun setOpen(name: String, open: Boolean) {
            closed = if (open) closed - name else closed + name
            prefs.edit { putStringSet(key, closed) }
        }

        // One list for both modes: folders' headers are rows, and what is in
        // a folder is indented under it (folders can be in folders). In
        // Reorder mode every folder is open and each row has arrows.
        val rows = if (ordering) config.policyRows() else config.policyRows(closed)
        val numbers = config.policies.withIndex().associate { it.value.id to it.index + 1 }
        var k = 0
        while (k < rows.size) {
            val r = rows[k]
            val indent = (config.depthOf(r) * 16).dp
            when (r) {
                is PolicyRow.FolderRow -> {
                    val at = k
                    val f = config.folder(r.name) ?: Folder(r.name)
                    val open = ordering || r.name !in closed
                    if (ordering) {
                        Row(Modifier.padding(start = indent, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(r.name, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary, modifier = Modifier.weight(1f).padding(start = 16.dp))
                            StepButtons(tr("folder {0}", r.name), config.stepRow(rows, at, true) != config, config.stepRow(rows, at, false) != config) { up ->
                                model.save(config.stepRow(rows, at, up))
                            }
                        }
                    } else {
                        val inside = config.policies.count { config.folderIsIn(it.folder, r.name) }
                        FolderHeader(f, inside, open, { setOpen(r.name, it) }, config, model, onFolder, Modifier.padding(start = indent))
                        val next = rows.getOrNull(k + 1)
                        if (open && (next == null || config.depthOf(next) <= config.depthOf(r))) {
                            Note(if (f.from != null) tr("The router has no policy for this device.") else tr("Nothing is in this folder yet. Choose it in a policy's Rules tab, or use Reorder."), Modifier.padding(start = indent + 16.dp))
                        }
                    }
                    k++
                }
                is PolicyRow.PolicyItem -> {
                    // Policies next to each other in the same folder share a group.
                    val parent = config.parentOf(r)
                    var end = k
                    while (end < rows.size && rows[end] is PolicyRow.PolicyItem && config.parentOf(rows[end]) == parent) end++
                    val run = rows.subList(k, end).mapNotNull { x -> config.policies.firstOrNull { it.id == (x as PolicyRow.PolicyItem).id } }
                    val gap = k > 0 && rows[k - 1] !is PolicyRow.FolderRow
                    Group(Modifier.padding(start = indent, top = if (gap) 12.dp else 0.dp)) {
                        run.forEachIndexed { n, p -> row(p, numbers[p.id] ?: 0, n, run.size) }
                    }
                    k = end
                }
            }
        }

        Note(tr("A setting a policy leaves open comes from its folder, then from the folders that folder is in, then from the Default page ({0}).", if (model.there == null) tr("the gear at the top") else tr("Default, above")))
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
    modifier: Modifier = Modifier,
) {
    val turn by animateFloatAsState(if (open) 0f else -90f, label = "folder arrow")
    Row(modifier = modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            modifier = Modifier
                .weight(1f)
                .heightIn(min = 48.dp)
                .clickable(onClickLabel = if (open) tr("Collapse") else tr("Expand")) { setOpen(!open) }
                .semantics(mergeDescendants = true) {
                    stateDescription = if (open) tr("Expanded") else tr("Collapsed")
                    if (open) collapse { setOpen(false); true } else expand { setOpen(true); true }
                },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Filled.KeyboardArrowDown,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                // The arrow's glyph starts where a policy's number starts, so rows of
                // one level line up (the icon's path begins about 7 dp into its 24 dp box;
                // checked on the CI emulator's pictures).
                modifier = Modifier
                    .padding(start = 13.dp)
                    .rotate(turn),
            )
            val followed = folder.from != null
            if (followed) {
                Icon(
                    painterResource(R.drawable.ic_router),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(start = 8.dp),
                )
            }
            Column(Modifier.weight(1f)) {
                SectionTitle(folder.name)
                if (followed) Note(tr("Follows this router"))
                when {
                    folder.off -> Note(tr("Off: nothing in it routes."))
                    !open -> Note(if (count == 1) tr("1 policy") else tr("{0} policies", count))
                }
            }
        }
        TextButton(onClick = { onFolder(folder.name) }) { Text(tr("Settings")) }
        Switch(
            checked = !folder.off,
            onCheckedChange = { on ->
                model.save(config.copy(folders = config.folders.map { if (it.name == folder.name) it.copy(off = !on) else it }))
            },
            modifier = Modifier.padding(start = 4.dp, end = 16.dp),
        )
    }
}

/** What a policy covers, then how its connections go right now (the core's phrases, the same on every app). */
internal fun summary(p: Policy, config: Config, status: Status, shown: Int?, syncs: Boolean): String {
    val what = buildList {
        if (p.allTraffic) add(tr("all traffic"))
        if (p.apps.isNotEmpty()) add(if (p.apps.size == 1) tr("1 app") else tr("{0} apps", p.apps.size))
        val rules = if (p.isHiss) hissRules(p.domains).size else 0
        if (rules > 0) add(rulesText(rules))
        if (p.domains.isNotEmpty() && !p.isHiss) add(if (p.domains.size == 1) tr("1 site") else tr("{0} sites", p.domains.size))
        if (p.asns.isNotEmpty()) add(if (p.asns.size == 1) tr("1 network") else tr("{0} networks", p.asns.size))
        if (p.cidrs.isNotEmpty()) add(if (p.cidrs.size == 1) tr("1 address range") else tr("{0} address ranges", p.cidrs.size))
        if (p.lists.isNotEmpty()) add(if (p.lists.size == 1) tr("1 list") else tr("{0} lists", p.lists.size))
    }.joinToString(", ").ifEmpty { tr("Nothing chosen yet") }.replaceFirstChar { it.uppercase() }
    val from = p.from?.let { tr("From \u201c{0}\u201d", config.routerName(it)) }
    val here = if (syncs && config.onlyHere(p)) tr("only on this device") else null
    return listOfNotNull(from, here, what, policyWayLine(p, config, status, shown)).joinToString(" · ")
}

/** What else can be done with a policy than open it and switch it. */
@Composable
internal fun PathMenu(label: String, onOwn: (() -> Unit)? = null, onPath: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("Actions for {0}", label)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(text = { Text(tr("Show path")) }, onClick = {
                open = false
                onPath()
            })
            if (onOwn != null) {
                DropdownMenuItem(text = { Text(tr("Make it your own…")) }, onClick = {
                    open = false
                    onOwn()
                })
            }
        }
    }
}

/** Up and down arrows of Reorder mode, named for TalkBack ("Move Work up"). */
@Composable
private fun StepButtons(what: String, canUp: Boolean, canDown: Boolean, step: (up: Boolean) -> Unit) {
    Row {
        IconButton(onClick = { step(true) }, enabled = canUp) {
            Icon(Icons.Filled.KeyboardArrowUp, contentDescription = tr("Move {0} up", what))
        }
        IconButton(onClick = { step(false) }, enabled = canDown) {
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = tr("Move {0} down", what))
        }
    }
}
