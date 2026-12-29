@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.withoutTunnel
import com.ariuan.snake.label

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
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
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.Row
import androidx.compose.ui.Alignment
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import com.ariuan.snake.healthText
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.foundation.clickable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.Status
import com.ariuan.snake.ShownPath
import com.ariuan.snake.fastHopNote
import com.ariuan.snake.passthroughNote
import com.ariuan.snake.readUpTo
import com.ariuan.snake.SnakeyProtocol
import com.ariuan.snake.TYPE_OPENVPN
import com.ariuan.snake.TYPE_SNAKEY
import com.ariuan.snake.TYPE_WIREGUARD
import com.ariuan.snake.Tunnel
import com.ariuan.snake.asksForSignIn
import com.ariuan.snake.snakeyDevice
import com.ariuan.snake.snakeyDeviceCode
import com.ariuan.snake.snakeyInvite
import com.ariuan.snake.snakeyMambaKey
import com.ariuan.snake.snakeyOffload
import com.ariuan.snake.snakeyPassthrough
import com.ariuan.snake.snakeyProtocol
import com.ariuan.snake.snakeyProtocols
import com.ariuan.snake.snakeyUsesBbr
import com.ariuan.snake.withSnakeyBbr
import com.ariuan.snake.withSnakeyOffload
import com.ariuan.snake.withSnakeyPassthrough
import com.ariuan.snake.withSnakeyProtocol
import com.ariuan.snake.tunnelTypeOf
import com.ariuan.snake.typeLabel
import com.ariuan.snake.deleteProblem
import com.ariuan.snake.tr

/** The ways out: the exits that policies go through, and the tunnels these are made of. */
@Composable
fun ExitsScreen(config: Config, status: Status, model: AppModel, onExit: (String?) -> Unit, onEdit: (String?) -> Unit) {
    val restarting by model.restarting.collectAsState()
    val checking by model.checking.collectAsState()
    var path by rememberSaveable(stateSaver = ShownPathSaver) { mutableStateOf<ShownPath?>(null) }
    path?.let { PathDialog(model, it) { path = null } }
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 96.dp),
    ) {
        if (!config.useExits) {
            ExitsNote(model, config)
        } else {
            if (config.exits.isEmpty()) Note(tr("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Add a tunnel first, then choose it in a policy or add an exit for it."))
            else ExitList(model, config, onPath = { path = ShownPath.of(it) }) { onExit(it) }
            FilledTonalButton(onClick = { onExit(null) }, modifier = Modifier.padding(top = 8.dp)) { Text(tr("New exit")) }
        }
        SectionTitle(tr("Tunnels"))
        if (config.tunnels.isEmpty()) {
            Note(tr("Tunnels are the own connections of {0}: WireGuard or OpenVPN from a .conf or .ovpn file, or Snakey by pairing with a server (its icons) or from its invite. They are used when an exit names them. The router never gives its tunnels to {1}.", model.here, model.here))
            return@Column
        }
        val thisVersion = if (model.there == null) tr("This version of the app") else tr("The version of Snake there")
        Group {
            config.tunnels.forEachIndexed { i, t ->
                val st = status.tunnels.firstOrNull { it.id == t.id }
                val state = when {
                    !t.enabled -> tr("Switched off")
                    t.type == TYPE_SNAKEY && status.version.isNotEmpty() && !status.snakey -> tr("{0} cannot run Snakey tunnels", thisVersion)
                    st == null || !status.running -> tr("Starts with Snake")
                    else -> st.stateText(t.id in restarting)
                }
                val canRestart = t.enabled && st != null && status.running && st.canRestart
                GroupItem(
                    index = i,
                    count = config.tunnels.size,
                    title = t.label,
                    supporting = listOfNotNull(state, if (t.enabled && status.running) st?.healthText(t.id in checking) else null).joinToString("\n"),
                    supportingIcon = protocolIconSlot(protocolNamedIn(state), 16.dp),
                    trailing = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (canRestart) {
                                TunnelMenu(
                                    t.label,
                                    restart = t.id !in restarting && !st!!.isRestarting,
                                    check = st!!.running && t.id !in checking,
                                    onRestart = { model.restartTunnel(t.id, t.label) },
                                    onCheck = { model.checkTunnel(t.id, t.label) },
                                    onPath = { path = ShownPath.ofTunnel(t.id, t.label) },
                                )
                            }
                            Switch(
                            checked = t.enabled,
                            onCheckedChange = { on ->
                                model.save(config.copy(tunnels = config.tunnels.map { if (it.id == t.id) it.copy(enabled = on) else it }))
                            },
                        )
                        }
                    },
                    onClick = { onEdit(t.id) },
                )
            }
        }
        Note(
            if (model.there == null) tr("Tunnel keys stay on this device, in the app's private storage.")
            else tr("Tunnel keys are kept on {0}. This phone reads them to show and change its tunnels, and does not store them.", model.here),
        )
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
    /** Opens another tunnel's page: the one an invite just made. */
    onOpen: (String) -> Unit = {},
    /** Where a new tunnel comes from at first: "file", "pair" or "invite". */
    startFrom: String = "file",
    /** Pairing connects to this address at once (pictures in CI). */
    pairAtOnce: String? = null,
) {
    // What is typed lives in model.drafts: it outlives a rotation, and
    // the keys and password stay out of the saved-instance Bundle.
    var name by rememberDraft(model.drafts, "tunnel.name") { original?.name ?: "" }
    var conf by rememberDraft(model.drafts, "tunnel.conf") { original?.conf ?: "" }
    var username by rememberDraft(model.drafts, "tunnel.username") { original?.username ?: "" }
    var password by rememberDraft(model.drafts, "tunnel.password") { original?.password ?: "" }
    var fastHop by rememberDraft(model.drafts, "tunnel.fasthop") { original?.fastHop ?: false }
    // As in the policy editor; its switch is not this page's.
    fun part(c: Config, id: String?) = id?.let { c.tunnel(it) }?.copy(enabled = true)
    val base = rememberDraft(model.drafts, "tunnel.base") { part(model.config.value, original?.id) }
    var saving by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val snakey = original?.type == TYPE_SNAKEY
    val type = if (snakey) TYPE_SNAKEY else tunnelTypeOf(conf)
    // A new tunnel comes from a file, from pairing with a snakey server,
    // or from a snakey invite.
    var from by rememberSaveable { mutableStateOf(if (original == null) startFrom else "file") }
    val fromInvite = from != "file"
    // While a pairing runs, the choice of source is hidden: switching would end it.
    var pairBusy by rememberSaveable { mutableStateOf(false) }
    // The profile holds the keys: hidden until asked for, on a saved tunnel.
    var showProfile by rememberSaveable { mutableStateOf(original == null) }
    // No two tunnels of one type share a name.
    val taken = config.tunnelNameTaken(name, type, original?.id)

    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            val text = readText(context, uri)
            if (text == null) {
                model.message.value = tr("That file could not be read as a tunnel configuration.")
            } else {
                conf = text
                if (name.isBlank()) name = config.freeTunnelName(fileName(context, uri).substringBeforeLast('.'), tunnelTypeOf(text))
            }
        }
    }

    val save: () -> Unit = save@{
        val now = model.config.value
        val has = part(now, base.value?.id)
        if (!model.unchanged(base, has)) return@save
        val t = Tunnel(
            id = has?.id ?: now.newTunnelId(name.trim()),
            name = name.trim(),
            type = type,
            enabled = has?.let { now.tunnel(it.id)?.enabled } ?: true,
            conf = conf,
            username = if (type == TYPE_OPENVPN) username.trim() else "",
            password = if (type == TYPE_OPENVPN) password else "",
            fastHop = type == TYPE_SNAKEY && fastHop,
            rest = has?.let { now.tunnel(it.id)?.rest } ?: emptyMap(),
        )
        val tunnels = if (has == null) now.tunnels + t else now.tunnels.map { if (it.id == t.id) t else it }
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(now.copy(tunnels = tunnels), edit = Editing.OfTunnel(has?.id))
        onDone()
    }

    val leave = leaving(model.drafts, "tunnel", { listOf(name, conf, username, password, fastHop) }, onDone)
    BackHandler { leave() }
    var deleting by rememberSaveable { mutableStateOf(false) }
    val syncs = syncing(model)
    if (deleting && original != null) {
        Confirm(tr("Delete the tunnel \u201c{0}\u201d?", original.label), tr("Its keys are removed from {0}.", model.here) + if (syncs?.tunnels?.isSaved(original.id) == true) " " + tr("Your other devices keep the tunnel.") else "", tr("Delete"), onClose = { deleting = false }) {
            val now = model.config.value
            // A policy may have begun to use it meanwhile.
            val problem = now.deleteProblem(original.id)
            if (problem != null) {
                model.report(problem)
            } else {
                // Shown at once; a refusal undoes it with a message (AppModel.save).
                model.save(now.withoutTunnel(original.id))
                onDone()
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (original == null) tr("Add tunnel") else tr("Tunnel")) },
                navigationIcon = {
                    IconButton(onClick = leave) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) }
                },
                actions = {
                    if (!fromInvite) {
                        TextButton(onClick = save, enabled = !saving && name.isNotBlank() && conf.isNotBlank() && !taken) { Text(tr("Save")) }
                    }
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
            if (original == null && !pairBusy) {
                Choice(listOf("file" to tr("From a file"), "pair" to tr("Pair with a Snakey server"), "invite" to tr("From a Snakey invite")), from) { from = it }
                Spacer(Modifier.height(8.dp))
            }
            if (from == "pair") {
                SnakeyPairForm(model, config, connectAtOnce = pairAtOnce, onAdded = onOpen, onBusy = { pairBusy = it })
                return@Column
            }
            if (from == "invite") {
                SnakeyInviteForm(model, config, onAdded = onOpen)
                return@Column
            }
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                label = { Text(tr("Name")) },
                singleLine = true,
                isError = taken,
                supportingText = if (taken) {
                    { Text(tr("Another {0} tunnel is called {1}. Give this one another name.", typeLabel(type), name.trim())) }
                } else {
                    null
                },
                modifier = Modifier.fillMaxWidth(),
            )

            if (snakey) {
                val now = original!!.copy(conf = conf)
                if (!status.snakey && status.version.isNotEmpty()) {
                    Warning(tr("{0} cannot run Snakey tunnels: the tunnel can be saved, but it will not connect.", if (model.there == null) tr("This version of the app") else tr("The version of Snake there")))
                }
                now.snakeyDevice?.let { (_, pin) ->
                    SectionTitle(if (model.there == null) tr("This device") else tr("What {0} is known by", model.here))
                    now.snakeyDeviceCode.ifEmpty { null }?.let { CopyRow(tr("Device code"), it) }
                    CopyRow(tr("Pin"), pin)
                    val mamba = now.snakeyMambaKey
                    if (mamba.isNotEmpty()) CopyRow(tr("Mamba key"), mamba)
                    Note(tr("The server lets in only devices its owner allowed, so give the owner this device code. On a server with the snakey program, they run “snakey device add” and paste the code when it asks. On a Snake router, or a computer with Snake, they add the device by its code. Until then this tunnel keeps trying by itself."))
                }
                val offered = now.snakeyProtocols
                if (offered.isNotEmpty()) {
                    SectionTitle(tr("Connection"))
                    Choice(
                        listOf<Pair<SnakeyProtocol?, String>>(null to tr("Automatic")) + offered.map { it to it.title },
                        now.snakeyProtocol,
                        icon = { protocolIconSlot(it) },
                    ) { conf = now.withSnakeyProtocol(it).conf }
                    val chosen = now.snakeyProtocol
                    chosen?.let { Note("${it.title}: ${it.summary}.") }
                    val bbr = now.snakeyUsesBbr
                    if (bbr != null && (chosen ?: SnakeyProtocol.VIPER) == SnakeyProtocol.VIPER) {
                        ListItem(
                            headlineContent = { Text(tr("Pace uploads with BBR")) },
                            trailingContent = { Switch(checked = bbr, onCheckedChange = { conf = now.withSnakeyBbr(it).conf }) },
                        )
                    }
                    val offload = now.snakeyOffload
                    if (offload != null && (chosen ?: SnakeyProtocol.MAMBA) == SnakeyProtocol.MAMBA) {
                        ListItem(
                            headlineContent = { Text(tr("Kernel UDP offload")) },
                            trailingContent = { Switch(checked = offload, onCheckedChange = { conf = now.withSnakeyOffload(it).conf }) },
                        )
                    }
                    val passthrough = now.snakeyPassthrough
                    if (passthrough != null && chosen.let { it == null || it == SnakeyProtocol.MAMBA || it == SnakeyProtocol.KRAIT || it == SnakeyProtocol.COBRA }) {
                        ListItem(
                            headlineContent = { Text(tr("Passthrough")) },
                            trailingContent = { Switch(checked = passthrough, onCheckedChange = { conf = now.withSnakeyPassthrough(it).conf }) },
                        )
                    }
                    val knowsFastHop = status.knows("path")
                    ListItem(
                        headlineContent = { Text(tr("Fast Hop")) },
                        trailingContent = { Switch(checked = fastHop, enabled = knowsFastHop, onCheckedChange = { fastHop = it }) },
                    )
                    Note(
                        tr("Automatic tries ") + offered.joinToString(tr(", then ")) { it.title } + tr(", and uses the first that answers. Pick one to use only that one: Mamba is the lightest, Krait reaches a server with no open port, Viper looks like ordinary HTTP/3, Cobra and Boa get through networks that block UDP (Cobra is faster, Boa works through a CDN). Only the protocols this server offers are listed.") +
                            (if (bbr != null) tr("\n\nPace uploads with BBR: off by default, because the connections inside the tunnel already control their own speed. Try it on a slow or lossy upload link. It changes only what {0} sends over Viper.", model.here) else "") +
                            (if (offload != null) tr("\n\nKernel UDP offload: on by default. Mamba hands the system several packets at once, which is faster. Turn it off if Mamba is slow or stalls on {0}.", model.here) else "") +
                            (if (passthrough != null) "\n\n" + passthroughNote(model.here) else "") +
                            "\n\n" + (if (knowsFastHop) fastHopNote() else tr("Fast Hop: the Snake that runs this tunnel is older and would not keep this. Update it first.")),
                    )
                }
            }

            if (original != null) SavedTunnel(model, original)
            if (original == null) {
                SectionTitle(tr("Configuration"))
                FilledTonalButton(onClick = { pick.launch(arrayOf("*/*")) }) { Text(tr("Choose a .conf or .ovpn file")) }
                Spacer(Modifier.height(8.dp))
            } else {
                Spacer(Modifier.height(8.dp))
                ListItem(
                    headlineContent = { Text(tr("VPN profile")) },
                    trailingContent = {
                        Icon(
                            if (showProfile) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown,
                            contentDescription = if (showProfile) tr("Hide") else tr("Show"),
                        )
                    },
                    modifier = Modifier.clickable { showProfile = !showProfile },
                )
            }
            if (showProfile) {
                OutlinedTextField(
                    value = conf,
                    onValueChange = { conf = it },
                    placeholder = { Text(tr("…or paste the file's text here")) },
                    textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                    minLines = 8,
                    maxLines = 16,
                    modifier = Modifier.fillMaxWidth(),
                )
                Note(
                    when {
                        original != null -> tr("It holds this tunnel's keys, so open it only where nobody else can see the screen. A change takes effect when you save.")
                        conf.isBlank() -> ""
                        type == TYPE_WIREGUARD -> tr("This is a WireGuard configuration.")
                        else -> tr("This is read as an OpenVPN profile.")
                    },
                )
            }

            if (conf.isNotBlank() && type == TYPE_OPENVPN) {
                if (!status.openvpn) {
                    Warning(tr("{0} has no OpenVPN yet: the tunnel can be saved, but it will not connect.", if (model.there == null) tr("This build of the app") else tr("The build of Snake there")))
                }
                if (asksForSignIn(conf) || username.isNotEmpty()) {
                    SectionTitle(tr("Sign-in"))
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        label = { Text(tr("User name")) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text(tr("Password")) },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            if (original != null) {
                val restarting by model.restarting.collectAsState()
                val st = status.tunnels.firstOrNull { it.id == original.id }
                if (original.enabled && st != null && status.running && st.canRestart) {
                    val busy = original.id in restarting || st.isRestarting
                    Spacer(Modifier.height(24.dp))
                    FilledTonalButton(
                        onClick = { model.restartTunnel(original.id, original.label) },
                        enabled = !busy,
                    ) { Text(if (busy) tr("Restarting…") else tr("Restart tunnel")) }
                    Note(tr("Drops this tunnel's connection and makes it again. Connections through it start over."))
                }
                Spacer(Modifier.height(24.dp))
                OutlinedButton(
                    onClick = {
                        // A tunnel a policy uses stays until it is taken
                        // out of that policy (as on the Mac).
                        val problem = model.config.value.deleteProblem(original.id)
                        if (problem != null) model.report(problem) else deleting = true
                    },
                    enabled = !saving,
                ) { Text(tr("Delete tunnel"), color = MaterialTheme.colorScheme.error) }
                config.deleteProblem(original.id)?.let { Note(it.text) }
            }
        }
    }
}

/** The file's text; null when it is too big or not text. */
private fun readText(context: Context, uri: Uri): String? = try {
    context.contentResolver.openInputStream(uri)?.use { input ->
        val bytes = input.readUpTo(1 shl 20)
        // A configuration is text: no zero bytes, and it ends within the limit.
        if (input.read() != -1 || bytes.any { it == 0.toByte() }) null else String(bytes)
    }
} catch (e: Exception) {
    null
}

internal fun fileName(context: Context, uri: Uri): String {
    try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0) ?: ""
        }
    } catch (e: Exception) {
        // No name then.
    }
    return ""
}

@Composable
private fun Warning(text: String) {
    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Text(text, color = MaterialTheme.colorScheme.onTertiaryContainer, modifier = Modifier.padding(16.dp))
    }
}

/** A value shown in full, with a button that copies it. */
@Composable
private fun CopyRow(title: String, value: String) {
    val context = LocalContext.current
    ListItem(
        overlineContent = { Text(title) },
        headlineContent = { Text(value, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium) },
        trailingContent = {
            TextButton(onClick = { copyText(context, title, value) }) { Text(tr("Copy")) }
        },
    )
}

/**
 * Puts text on the clipboard. Android 13 and later confirm a copy
 * themselves; before that the app says so (developer.android.com,
 * "Copy and paste": avoid duplicate notifications).
 */
internal fun copyText(context: Context, label: String, text: String) {
    // Pins, public keys and rules are not secrets, so the preview may show them.
    val clip = ClipData.newPlainText(label, text)
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
    if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.S_V2) {
        android.widget.Toast.makeText(context, tr("{0} copied", label), android.widget.Toast.LENGTH_SHORT).show()
    }
}

private fun pasteText(context: Context): String? =
    context.getSystemService(ClipboardManager::class.java)?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()

/** The computer's name; or the one people gave this phone in Settings, else its model. */
internal fun deviceName(model: AppModel, context: Context): String = model.there?.computer?.value?.name
    ?: Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: Build.MODEL

internal fun nameLabel(model: AppModel): String = if (model.there == null) tr("This device's name") else tr("Name of {0}", model.here)

/** Makes a snakey tunnel from a server's invite, saves it and opens its page (which shows the pin). */
@Composable
private fun SnakeyInviteForm(model: AppModel, config: Config, onAdded: (String) -> Unit) {
    val context = LocalContext.current
    var invite by rememberDraft(model.drafts, "invite") { "" }
    var name by rememberDraft(model.drafts, "invite.name") { config.freeTunnelName("Snakey", TYPE_SNAKEY) }
    val taken = config.tunnelNameTaken(name, TYPE_SNAKEY)
    var device by rememberDraft(model.drafts, "invite.device") { deviceName(model, context) }
    val activity = context as? Activity
    // Kept in AppModel, so that a rotation neither cancels the import nor enables the button again.
    val working by model.inviting.collectAsState()
    val complaint by model.inviteComplaint.collectAsState()
    val invited by model.invited.collectAsState()
    DisposableEffect(model) {
        model.inviteForms++
        onDispose {
            model.inviteForms--
            // A rotation: the same form shows again in a moment.
            if (activity?.isChangingConfigurations == true) return@onDispose
            // The last form closed: an old warning or result must not greet
            // the next one. A result nobody opened becomes a message.
            if (model.inviteForms == 0) {
                model.inviteComplaint.value = null
                model.invited.value?.let {
                    model.invited.value = null
                    model.message.value = tr("Added the tunnel. Its page shows the pin for the server's owner.")
                }
            }
        }
    }
    LaunchedEffect(invited) {
        invited?.let {
            model.invited.value = null
            onAdded(it)
        }
    }
    val line = snakeyInvite(invite)

    OutlinedTextField(
        value = invite,
        onValueChange = { invite = it; model.inviteComplaint.value = null },
        label = { Text(tr("Invite")) },
        textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
        minLines = 3,
        maxLines = 6,
        modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(8.dp))
    FilledTonalButton(onClick = { pasteText(context)?.let { invite = it; model.inviteComplaint.value = null } }) { Text(tr("Paste")) }
    Note(tr("The line that starts with \"snakey-invite:\". The server's owner gets it from \"snakey device invite\" on the server."))
    if (invite.isNotBlank() && line == null) Note(tr("This text holds no Snakey invite."))

    SectionTitle(tr("Names"))
    OutlinedTextField(
        value = name,
        onValueChange = { name = it },
        label = { Text(tr("Tunnel name")) },
        singleLine = true,
        isError = taken,
        supportingText = if (taken) {
            { Text(tr("Another Snakey tunnel is called {0}.", name.trim())) }
        } else {
            null
        },
        modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(8.dp))
    OutlinedTextField(value = device, onValueChange = { device = it }, label = { Text(nameLabel(model)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
    Note(tr("Snake makes a new key for {0}. The key stays there; the server's owner gets only its device code, which the next page shows.", model.here))
    complaint?.let { Warning(it) }
    Spacer(Modifier.height(16.dp))
    FilledTonalButton(
        enabled = !working && line != null && name.isNotBlank() && device.isNotBlank() && !taken,
        onClick = { model.addSnakey(line!!, device.trim(), name.trim()) },
    ) { Text(if (working) tr("Adding…") else tr("Add tunnel")) }
}

/**
 * What can be done with a tunnel in use: restart it (its connection is
 * dropped and made again), or check it now. restart, check false: not now.
 */
@Composable
internal fun TunnelMenu(label: String, restart: Boolean, check: Boolean, onRestart: () -> Unit, onCheck: () -> Unit, onPath: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("Actions for {0}", label)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(text = { Text(tr("Restart")) }, enabled = restart, onClick = {
                open = false
                onRestart()
            })
            DropdownMenuItem(text = { Text(tr("Check now")) }, enabled = check, onClick = {
                open = false
                onCheck()
            })
            DropdownMenuItem(text = { Text(tr("Show path")) }, onClick = {
                open = false
                onPath()
            })
        }
    }
}
