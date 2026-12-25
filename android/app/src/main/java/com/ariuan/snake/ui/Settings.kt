@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.label

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import android.app.Activity
import androidx.compose.ui.platform.LocalContext
import com.ariuan.snake.AppModel
import com.ariuan.snake.Restart
import com.ariuan.snake.BLOCK_ALWAYS
import com.ariuan.snake.BLOCK_NEVER
import com.ariuan.snake.BLOCK_POLICY
import com.ariuan.snake.Config
import com.ariuan.snake.DnsDraft
import com.ariuan.snake.Problem
import com.ariuan.snake.Editing
import com.ariuan.snake.Folder
import com.ariuan.snake.Settings
import com.ariuan.snake.removeFolder
import com.ariuan.snake.PolicyRow
import com.ariuan.snake.Policy
import com.ariuan.snake.treeSequence
import com.ariuan.snake.folderIsIn
import com.ariuan.snake.depthOf
import com.ariuan.snake.folderAndInside
import com.ariuan.snake.setParent
import com.ariuan.snake.replaceFolder
import com.ariuan.snake.withSettingsFrom
import com.ariuan.snake.tr

/** A full-screen editor: a title, Back, Save, and a scrolling column. */
@Composable
fun EditorPage(
    title: String,
    snackbar: SnackbarHostState,
    canSave: Boolean,
    /** null: the page saves by itself, so it has no Save button. */
    onSave: (() -> Unit)?,
    onBack: () -> Unit,
    scroll: ScrollState = rememberScrollState(),
    content: @Composable () -> Unit,
) {
    BackHandler { onBack() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) } },
                actions = { if (onSave != null) TextButton(onClick = onSave, enabled = canSave) { Text(tr("Save")) } },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .imePadding()
                .verticalScroll(scroll)
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp),
        ) { content() }
    }
}

/** A page of rows that may be thousands: only those on screen are made. */
@Composable
internal fun RowsPage(title: String, snackbar: SnackbarHostState, onBack: () -> Unit, actions: @Composable () -> Unit = {}, content: LazyListScope.() -> Unit) {
    BackHandler { onBack() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) } },
                actions = { actions() },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        LazyColumn(modifier = Modifier.padding(padding).imePadding(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 32.dp), content = content)
    }
}

/** What a level gives the policies under it, in a few words. */
internal fun settingsText(s: Settings, config: Config): String = buildList {
    if (s.tunnels.isNotEmpty()) add(tr("tunnels ") + s.tunnels.joinToString(tr(", then ")) { config.tunnelName(it) })
    s.killSwitch?.let { add(if (it) tr("kill switch on") else tr("kill switch off")) }
    if (!s.leak.isEmpty) add(tr("leak protection"))
}.joinToString(" · ").ifEmpty { tr("Nothing set") }.replaceFirstChar { it.uppercase() }

/**
 * Settings for all apps: tunnels, leak protection, encrypted DNS, and
 * the folders. Changes save by themselves 0.8 s after the last one; when
 * the core refuses, the saved settings come back.
 */
@Composable
fun SettingsEditor(model: AppModel, config: Config, snackbar: SnackbarHostState, atInterception: Boolean = false, onFolder: (String?) -> Unit, onDnsLists: () -> Unit, onDone: () -> Unit) {
    // Kept in model.drafts: a change waiting for its 0.8 s outlives a rotation.
    var c by rememberDraft(model.drafts, "settings") { config }
    var dns by rememberDraft(model.drafts, "settings.dns") { DnsDraft.of(c.global.leak) }
    // What the core had when c last followed it: c differs from it in what
    // was changed here and is not saved yet, and in nothing else.
    var base by rememberDraft(model.drafts, "settings.base") { config }
    LaunchedEffect(config) {
        c = config.withSettingsFrom(c, base)
        base = config
    }
    // Each save puts only this page's settings onto the latest
    // configuration, so a change made elsewhere meanwhile (a policy
    // switched, a profile picked) stays.
    val merged = { model.config.value.withSettingsFrom(c, base) }
    val send = {
        val sent = c
        model.save(merged()) { ok ->
            // Refused before the screen drew the change, or never shown at
            // all: the effect above saw nothing. A change made since stays.
            if (!ok && c == sent) {
                base = model.config.value
                c = base
            }
        }
    }
    LaunchedEffect(c) {
        if (merged() == model.config.value) return@LaunchedEffect
        delay(800)
        // Shown at once, and followed above: also when it is refused and undone.
        send()
    }
    // Leaving before the 0.8 s are up still saves the last change.
    val flush = { if (merged() != model.config.value) send() }
    val scroll = rememberScrollState()
    var interceptionAt by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(interceptionAt != null) { interceptionAt?.let { scroll.scrollTo(it) } }
    EditorPage(
        title = tr("Default"),
        snackbar = snackbar,
        canSave = false,
        onSave = null,
        onBack = {
            flush()
            onDone()
        },
        scroll = scroll,
    ) {
        Note(tr("Settings for every policy. A policy's own setting wins, then its folder's, then these. Changes are saved as you make them."))

        SectionTitle(tr("Tunnels"))
        Note(tr("Used, in this order, by policies that choose none of their own."))
        TunnelOrder(model, c, c.global.tunnels) { c = c.copy(global = c.global.copy(tunnels = it)) }
        TriState(
            tr("Kill switch"),
            tr("When none of a policy's tunnels works, block its connections instead of letting them out directly."),
            c.global.killSwitch, null, "",
        ) { c = c.copy(global = c.global.copy(killSwitch = it)) }

        SectionTitle(tr("Leak protection"))
        LeakFields(model, c, c.global.leak, null, "", dns, { dns = it }) { c = c.copy(global = c.global.copy(leak = it)) }

        SectionTitle(tr("DNS lookups"))
        Text(tr("Other lookups go"), style = MaterialTheme.typography.titleMedium)
        Choice(
            listOf("" to tr("Directly")) + c.tunnels.map { it.id to tr("Through {0}", it.label) } +
                listOfNotNull(c.otherDns.takeIf { it.isNotEmpty() && c.tunnel(it) == null }?.let { it to tr("Through {0} (gone)", it) }),
            c.otherDns,
        ) { c = c.copy(otherDns = it) }
        val system = if (model.there == null) tr("Android") else tr("the system there")
        Note(tr("A lookup goes the way of the app that asked for it, when {0} tells which app that is: it follows that app's policy. Lookups no policy takes, and those {1} cannot credit to an app (such as the system's own), go the way you choose here, except where a saved router carries the traffic. When that tunnel cannot answer, they go directly.", system, system))

        SectionTitle(tr("Encrypted DNS"))
        val modes = listOf(BLOCK_POLICY to tr("Set by each policy"), BLOCK_ALWAYS to tr("Block for all"), BLOCK_NEVER to tr("Allow for all"))
        Text(tr("DNS over TLS"), style = MaterialTheme.typography.titleMedium)
        Choice(modes, c.blockDot.ifEmpty { BLOCK_POLICY }) { c = c.copy(blockDot = if (it == BLOCK_POLICY) "" else it) }
        Text(tr("DNS over HTTPS"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
        Choice(modes, c.blockDoh.ifEmpty { BLOCK_POLICY }) { c = c.copy(blockDoh = if (it == BLOCK_POLICY) "" else it) }
        Note(tr("Block for all: for every app, with or without a policy. Allow for all: blocked for no app. A choice made in a policy or folder wins over these. Blocked, apps fall back to ordinary DNS, which Snake answers."))
        SwitchRow(
            tr("Ask browsers to use ordinary DNS"),
            // The person's own names may not be those of Firefox and iCloud.
            config.dnsLists.canary?.filter { !it.startsWith("#") }.let { own ->
                when {
                    own == null -> tr("Answers the names Firefox and iCloud Private Relay check with \"no such name\", so they turn their own encrypted DNS off.")
                    own.isEmpty() -> tr("The list of these names is empty, so this does nothing.")
                    else -> tr("Answers {0} with \"no such name\".", own.take(4).joinToString(", ") + if (own.size > 4) "\u2026" else "")
                }
            },
            c.dohCanary ?: true,
        ) { c = c.copy(dohCanary = if (it) null else false) }
        val knowsLists = knows(model, "dns_lists")
        FilledTonalButton(onClick = {
            flush()
            onDnsLists()
        }, enabled = knowsLists, modifier = Modifier.padding(top = 8.dp)) { Text(tr("Edit the blocked DNS servers\u2026")) }
        if (!knowsLists) Note(olderText())
        val knowsNames = knows(model, "sniff_sni")
        SwitchRow(
            tr("Recognise sites by server name"),
            if (knowsNames) tr("For apps that use their own encrypted DNS: Snake reads the site's name where a secure connection begins (port 443). Sites that hide their name (ECH) are not recognised.") else olderText(),
            c.sniffSni,
            enabled = knowsNames,
        ) { c = c.copy(sniffSni = it) }

        SectionTitle(tr("Folders"))
        if (config.folders.isNotEmpty()) {
            // In list order, each folder indented under the one it is in.
            val listed = config.treeSequence().mapNotNull { (it as? PolicyRow.FolderRow)?.let { r -> config.folder(r.name) } }
            Group {
                listed.forEachIndexed { i, f ->
                    val n = config.policies.count { config.folderIsIn(it.folder, f.name) }
                    GroupItem(
                        index = i,
                        count = listed.size,
                        title = "\u2003".repeat(config.depthOf(PolicyRow.FolderRow(f.name))) + f.name,
                        supporting = (if (n == 1) tr("1 policy") else tr("{0} policies", n)) + (if (f.off) " · " + tr("off") else "") + " · " + settingsText(f.settings, config),
                        onClick = {
                            flush()
                            onFolder(f.name)
                        },
                    )
                }
            }
        }
        FilledTonalButton(onClick = {
            flush()
            onFolder(null)
        }, modifier = Modifier.padding(top = 8.dp)) { Text(tr("New folder")) }
        Note(tr("A folder keeps policies together, gives them settings, and can turn them all off at once. Folders can be in folders: settings come from the innermost one first. A folder does not change the order policies are tried in."))

        if (model.there != null) return@EditorPage
        // Saved at once, apart from what is typed above.
        InterceptionSettings(model, config, if (atInterception) Modifier.onPlaced { interceptionAt = it.positionInParent().y.toInt() } else Modifier)
        SectionTitle(tr("App"))
        val activity = LocalContext.current as? Activity
        OutlinedButton(onClick = {
            val a = activity ?: return@OutlinedButton
            // A change not saved yet is saved first; a refused one stops the restart, so its message shows.
            val next = merged()
            if (next != model.config.value) model.save(next) { ok -> if (ok) Restart.now(a) } else Restart.now(a)
        }, enabled = activity != null) { Text(tr("Restart Snake")) }
        Note(tr("Closes Snake and opens it again. Routing stops for a moment and comes back on by itself; in that moment apps connect directly, unless Android's \u201cBlock connections without VPN\u201d is on."))
    }
}

/** One folder: its name, its switch and what it gives its policies. name null: a new folder. */
@Composable
fun FolderEditor(model: AppModel, config: Config, editing: Editing.OfFolder, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = editing.name?.let { config.folder(it) }
    // As in the policy editor.
    val base = rememberDraft(model.drafts, "folder.base") { original }
    var f by rememberDraft(model.drafts, "folder") { original ?: Folder("") }
    var dns by rememberDraft(model.drafts, "folder.dns") { DnsDraft.of(f.settings.leak) }
    var saving by remember { mutableStateOf(false) }
    val taken = config.folders.any { it.name == f.name.trim() && it.name != original?.name }
    val finish: (Config) -> Unit = { new ->
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(new, edit = if (new.folder(f.name.trim()) != null) editing.copy(name = base.value?.name) else null)
        onDone()
    }
    EditorPage(
        title = if (original == null) tr("New folder") else tr("Folder"),
        snackbar = snackbar,
        canSave = !saving && f.name.isNotBlank() && !taken,
        onSave = save@{
            dns.shown(f.settings.leak).missing?.let {
                model.report(Problem(tr("Could not save"), it))
                return@save
            }
            val now = model.config.value
            val has = base.value?.let { now.folder(it.name) }
            if (!model.unchanged(base, has)) return@save
            val n = f.name.trim()
            var c = now.replaceFolder(has?.name ?: "", f.copy(name = n))
            // A folder that changed place goes last in the folder it is now in.
            if (has == null || has.parent != f.parent) c = c.setParent(n, f.parent.ifEmpty { null })
            finish(c)
        },
        onBack = leaving(model.drafts, "folder", { listOf(f, dns) }, onDone),
    ) {
        OutlinedTextField(
            value = f.name,
            onValueChange = { f = f.copy(name = it) },
            label = { Text(tr("Name")) },
            isError = taken,
            supportingText = if (taken) {
                { Text(tr("Another folder has this name.")) }
            } else {
                null
            },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
        )
        SwitchRow(tr("On"), tr("Off turns off every policy in this folder, and in the folders inside it, at once."), !f.off) { f = f.copy(off = !it) }

        // The folder it is in: any folder but itself and those inside it.
        val inside = original?.let { config.folderAndInside(it.name) } ?: emptySet()
        val parents = config.treeSequence().mapNotNull { (it as? PolicyRow.FolderRow)?.name }.filter { it !in inside && it != f.name.trim() && config.folder(it)?.from == null }
        if (parents.isNotEmpty() || f.parent.isNotEmpty()) {
            SectionTitle(tr("Inside"))
            Choice(listOf("" to tr("No folder")) + parents.map { it to config.folderPath(it) }, f.parent) { f = f.copy(parent = it) }
        }

        Note(if (f.parent.isEmpty()) tr("What this folder gives its policies, unless a policy chooses for itself. What is left open here comes from the Default page.") else tr("What this folder gives its policies, unless a policy chooses for itself. What is left open here comes from \u201c{0}\u201d, then the folders it is in, then the Default page.", f.parent))
        SectionTitle(tr("Tunnels for its policies that choose none"))
        TunnelOrder(model, config, f.settings.tunnels) { f = f.copy(settings = f.settings.copy(tunnels = it)) }
        // What is left open comes from the folder it is in (and outward), else the global settings.
        val base = config.inherited(Policy(id = 0, name = "", folder = f.parent))
        val baseName = if (f.parent.isEmpty()) tr("As the Default page") else tr("As \u201c{0}\u201d", f.parent)
        if (f.settings.tunnels.isEmpty() && base.tunnels.isNotEmpty()) {
            Note(tr("None chosen here, so these are used: {0}.", base.tunnels.joinToString(tr(", then ")) { config.tunnelName(it) }))
        }
        TriState(
            tr("Kill switch"),
            tr("When none of a policy's tunnels works, block its connections instead of letting them out directly."),
            f.settings.killSwitch, base.killSwitch ?: false, baseName,
        ) { f = f.copy(settings = f.settings.copy(killSwitch = it)) }

        SectionTitle(tr("Leak protection"))
        LeakFields(model, config, f.settings.leak, base.leak, baseName, dns, { dns = it }) { f = f.copy(settings = f.settings.copy(leak = it)) }

        if (original != null) {
            Spacer(Modifier.height(16.dp))
            OutlinedButton(onClick = { finish(model.config.value.removeFolder(original.name)) }, enabled = !saving) {
                Text(tr("Delete folder"), color = MaterialTheme.colorScheme.error)
            }
            Note(if (original.parent.isEmpty()) tr("What is in it stays, outside any folder.") else tr("What is in it moves into \u201c{0}\u201d.", original.parent))
        }
    }
}
