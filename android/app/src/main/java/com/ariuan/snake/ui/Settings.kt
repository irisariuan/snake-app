@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.BLOCK_ALWAYS
import com.ariuan.snake.BLOCK_NEVER
import com.ariuan.snake.BLOCK_POLICY
import com.ariuan.snake.Config
import com.ariuan.snake.Folder
import com.ariuan.snake.Settings
import com.ariuan.snake.removeFolder
import com.ariuan.snake.replaceFolder

/** A full-screen editor: a title, Back, Save, and a scrolling column. */
@Composable
fun EditorPage(
    title: String,
    snackbar: SnackbarHostState,
    canSave: Boolean,
    onSave: () -> Unit,
    onBack: () -> Unit,
    content: @Composable () -> Unit,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") } },
                actions = { TextButton(onClick = onSave, enabled = canSave) { Text("Save") } },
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
        ) { content() }
    }
}

/** What a level gives the policies under it, in a few words. */
internal fun settingsText(s: Settings, config: Config): String = buildList {
    if (s.tunnels.isNotEmpty()) add("tunnels " + s.tunnels.joinToString(", then ") { config.tunnelName(it) })
    s.killSwitch?.let { add(if (it) "kill switch on" else "kill switch off") }
    if (!s.leak.isEmpty) add("leak protection")
}.joinToString(" · ").ifEmpty { "Nothing set" }.replaceFirstChar { it.uppercase() }

/** The global settings, the device-wide encrypted DNS switches, and the folders. */
@Composable
fun SettingsEditor(model: AppModel, config: Config, snackbar: SnackbarHostState, onFolder: (String?) -> Unit, onDone: () -> Unit) {
    var c by remember { mutableStateOf(config) }
    var saving by remember { mutableStateOf(false) }
    EditorPage(
        title = "Global settings",
        snackbar = snackbar,
        canSave = !saving && c != config,
        onSave = {
            saving = true
            model.save(c) { ok ->
                saving = false
                if (ok) onDone()
            }
        },
        onBack = onDone,
    ) {
        Note("These fill in what a folder and a policy leave open. A policy's own setting wins, then its folder's, then these.")
        SectionTitle("Tunnels for policies that choose none")
        TunnelOrder(c, c.global.tunnels) { c = c.copy(global = c.global.copy(tunnels = it)) }
        TriState(
            "Kill switch",
            "When none of a policy's tunnels works, block its connections instead of letting them out directly.",
            c.global.killSwitch, null, "",
        ) { c = c.copy(global = c.global.copy(killSwitch = it)) }

        SectionTitle("Leak protection")
        LeakFields(c.global.leak, null, "") { c = c.copy(global = c.global.copy(leak = it)) }

        SectionTitle("Encrypted DNS on the whole device")
        val modes = listOf(BLOCK_POLICY to "Each policy decides", BLOCK_ALWAYS to "Always refuse", BLOCK_NEVER to "Never refuse")
        Text("DNS over TLS", style = MaterialTheme.typography.titleMedium)
        Choice(modes, c.blockDot.ifEmpty { BLOCK_POLICY }) { c = c.copy(blockDot = if (it == BLOCK_POLICY) "" else it) }
        Text("DNS over HTTPS", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
        Choice(modes, c.blockDoh.ifEmpty { BLOCK_POLICY }) { c = c.copy(blockDoh = if (it == BLOCK_POLICY) "" else it) }
        Note("Always: for every app, with or without a policy. Never: overrides every policy. Refused, apps fall back to ordinary DNS, which Snake answers.")
        SwitchRow(
            "Ask browsers to use ordinary DNS",
            "Answers the names Firefox and iCloud Private Relay check with \"no such name\", so they turn their own encrypted DNS off.",
            c.dohCanary ?: true,
        ) { c = c.copy(dohCanary = if (it) null else false) }

        SectionTitle("Folders")
        if (c != config) {
            Note("Save the changes above before you open a folder.")
        } else {
            if (config.folders.isNotEmpty()) {
                Group {
                    config.folders.forEachIndexed { i, f ->
                        val n = config.policies.count { it.folder == f.name }
                        GroupItem(
                            index = i,
                            count = config.folders.size,
                            title = f.name,
                            supporting = (if (n == 1) "1 policy" else "$n policies") + (if (f.off) " · off" else "") + " · " + settingsText(f.settings, config),
                            onClick = { onFolder(f.name) },
                        )
                    }
                }
            }
            FilledTonalButton(onClick = { onFolder(null) }, modifier = Modifier.padding(top = 8.dp)) { Text("New folder") }
        }
        Note("A folder keeps policies together, gives them settings, and can turn them all off at once. It does not change the order policies are tried in.")
    }
}

/** One folder: its name, its switch and what it gives its policies. name null: a new folder. */
@Composable
fun FolderEditor(model: AppModel, config: Config, name: String?, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = name?.let { config.folder(it) }
    var f by remember { mutableStateOf(original ?: Folder("")) }
    var saving by remember { mutableStateOf(false) }
    val taken = config.folders.any { it.name == f.name.trim() && it.name != original?.name }
    val finish: (Config) -> Unit = { new ->
        saving = true
        model.save(new) { ok ->
            saving = false
            if (ok) onDone()
        }
    }
    EditorPage(
        title = if (original == null) "New folder" else "Folder",
        snackbar = snackbar,
        canSave = !saving && f.name.isNotBlank() && !taken,
        onSave = { finish(config.replaceFolder(original?.name ?: "", f.copy(name = f.name.trim()))) },
        onBack = onDone,
    ) {
        OutlinedTextField(
            value = f.name,
            onValueChange = { f = f.copy(name = it) },
            label = { Text("Name") },
            isError = taken,
            supportingText = if (taken) {
                { Text("Another folder has this name.") }
            } else {
                null
            },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
        )
        SwitchRow("On", "Off turns every policy of this folder off at once.", !f.off) { f = f.copy(off = !it) }

        Note("What this folder gives its policies, unless a policy chooses for itself. What is left open here comes from the global settings.")
        SectionTitle("Tunnels for its policies that choose none")
        TunnelOrder(config, f.settings.tunnels) { f = f.copy(settings = f.settings.copy(tunnels = it)) }
        if (f.settings.tunnels.isEmpty() && config.global.tunnels.isNotEmpty()) {
            Note("None chosen here, so the global ones are used: " + config.global.tunnels.joinToString(", then ") { config.tunnelName(it) } + ".")
        }
        TriState(
            "Kill switch",
            "When none of a policy's tunnels works, block its connections instead of letting them out directly.",
            f.settings.killSwitch, config.global.killSwitch ?: false, "As the global settings",
        ) { f = f.copy(settings = f.settings.copy(killSwitch = it)) }

        SectionTitle("Leak protection")
        LeakFields(f.settings.leak, config.global.leak, "As the global settings") { f = f.copy(settings = f.settings.copy(leak = it)) }

        if (original != null) {
            Spacer(Modifier.height(16.dp))
            OutlinedButton(onClick = { finish(config.removeFolder(original.name)) }, enabled = !saving) {
                Text("Delete folder", color = MaterialTheme.colorScheme.error)
            }
            Note("Its policies stay, outside any folder.")
        }
    }
}
