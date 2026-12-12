@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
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
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Status
import com.ariuan.snake.TYPE_OPENVPN
import com.ariuan.snake.TYPE_WIREGUARD
import com.ariuan.snake.Tunnel
import com.ariuan.snake.asksForSignIn
import com.ariuan.snake.bytesText
import com.ariuan.snake.tunnelTypeOf

@Composable
fun TunnelsScreen(config: Config, status: Status, model: AppModel, onEdit: (String) -> Unit) {
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 96.dp),
    ) {
        if (config.tunnels.isEmpty()) {
            Note("Tunnels are this device's own WireGuard or OpenVPN connections, added from a .conf or .ovpn file. They are used when a policy names them. The home router never gives its tunnels to this device.")
            return@Column
        }
        Group {
            config.tunnels.forEachIndexed { i, t ->
                val st = status.tunnels.firstOrNull { it.id == t.id }
                val kind = if (t.type == TYPE_WIREGUARD) "WireGuard" else "OpenVPN"
                val state = when {
                    !t.enabled -> "Switched off"
                    st == null || !status.running -> "Starts with Snake"
                    st.running && st.lastHandshake.isNotEmpty() -> "Connected · ↓ ${bytesText(st.rx)}  ↑ ${bytesText(st.tx)}"
                    st.running -> "Waiting for the server"
                    st.error.isNotEmpty() -> st.error.replaceFirstChar { it.uppercase() }
                    else -> "Not used by a policy"
                }
                GroupItem(
                    index = i,
                    count = config.tunnels.size,
                    title = t.name.ifEmpty { t.id },
                    supporting = "$kind · $state",
                    trailing = {
                        Switch(
                            checked = t.enabled,
                            onCheckedChange = { on ->
                                model.save(config.copy(tunnels = config.tunnels.map { if (it.id == t.id) it.copy(enabled = on) else it }))
                            },
                        )
                    },
                    onClick = { onEdit(t.id) },
                )
            }
        }
        Note("Tunnel keys stay on this device, in the app's private storage.")
    }
}

@Composable
fun TunnelEditor(
    model: AppModel,
    config: Config,
    status: Status,
    original: Tunnel?,
    snackbar: SnackbarHostState,
    onDone: () -> Unit,
) {
    var name by remember { mutableStateOf(original?.name ?: "") }
    var conf by remember { mutableStateOf(original?.conf ?: "") }
    var username by remember { mutableStateOf(original?.username ?: "") }
    var password by remember { mutableStateOf(original?.password ?: "") }
    var saving by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val type = tunnelTypeOf(conf)

    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            val text = readText(context, uri)
            if (text == null) {
                model.message.value = "That file could not be read as a tunnel configuration."
            } else {
                conf = text
                if (name.isBlank()) name = fileName(context, uri).substringBeforeLast('.')
            }
        }
    }

    val save: () -> Unit = {
        val t = Tunnel(
            id = original?.id ?: config.newTunnelId(name.trim()),
            name = name.trim(),
            type = type,
            enabled = original?.enabled ?: true,
            conf = conf,
            username = if (type == TYPE_OPENVPN) username.trim() else "",
            password = if (type == TYPE_OPENVPN) password else "",
        )
        val tunnels = if (original == null) config.tunnels + t else config.tunnels.map { if (it.id == t.id) t else it }
        saving = true
        model.save(config.copy(tunnels = tunnels)) { ok ->
            saving = false
            if (ok) onDone()
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (original == null) "Add tunnel" else "Tunnel") },
                navigationIcon = {
                    IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                },
                actions = {
                    TextButton(onClick = save, enabled = !saving && name.isNotBlank() && conf.isNotBlank()) { Text("Save") }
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
                value = name,
                onValueChange = { name = it },
                label = { Text("Name") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )

            SectionTitle("Configuration")
            FilledTonalButton(onClick = { pick.launch(arrayOf("*/*")) }) { Text("Choose a .conf or .ovpn file") }
            Spacer(Modifier.height(8.dp))
            OutlinedTextField(
                value = conf,
                onValueChange = { conf = it },
                placeholder = { Text("…or paste the file's text here") },
                textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                minLines = 8,
                maxLines = 16,
                modifier = Modifier.fillMaxWidth(),
            )
            if (conf.isNotBlank()) {
                Note(if (type == TYPE_WIREGUARD) "This is a WireGuard configuration." else "This is read as an OpenVPN profile.")
            }

            if (conf.isNotBlank() && type == TYPE_OPENVPN) {
                if (!status.openvpn) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(
                            "This build of the app has no OpenVPN yet: the tunnel can be saved, but it will not connect.",
                            color = MaterialTheme.colorScheme.onTertiaryContainer,
                            modifier = Modifier.padding(16.dp),
                        )
                    }
                }
                if (asksForSignIn(conf) || username.isNotEmpty()) {
                    SectionTitle("Sign-in")
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        label = { Text("User name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("Password") },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            if (original != null) {
                val users = config.policies.filter { original.id in it.tunnels }
                Spacer(Modifier.height(24.dp))
                OutlinedButton(
                    onClick = {
                        saving = true
                        // Policies that named it no longer do.
                        val policies = config.policies.map { it.copy(tunnels = it.tunnels - original.id) }
                        model.save(config.copy(tunnels = config.tunnels.filter { it.id != original.id }, policies = policies)) { ok ->
                            saving = false
                            if (ok) onDone()
                        }
                    },
                    enabled = !saving,
                ) { Text("Delete tunnel", color = MaterialTheme.colorScheme.error) }
                if (users.isNotEmpty()) {
                    Note("Used by: " + users.joinToString(", ") { it.name.ifEmpty { "Policy ${it.id}" } } + ". Deleting it takes it out of those policies.")
                }
            }
        }
    }
}

/** The file's text; null when it is too big or not text. */
private fun readText(context: Context, uri: Uri): String? = try {
    context.contentResolver.openInputStream(uri)?.use { input ->
        val bytes = input.readNBytes(1 shl 20)
        // A configuration is text: no zero bytes, and it ends within the limit.
        if (input.read() != -1 || bytes.any { it == 0.toByte() }) null else String(bytes)
    }
} catch (e: Exception) {
    null
}

private fun fileName(context: Context, uri: Uri): String {
    try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0) ?: ""
        }
    } catch (e: Exception) {
        // No name then.
    }
    return ""
}
