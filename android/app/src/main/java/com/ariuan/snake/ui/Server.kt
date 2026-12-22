package com.ariuan.snake.ui

import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.graphics.createBitmap
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.ComputerModel
import com.ariuan.snake.ComputerPlace
import com.ariuan.snake.ComputersModel
import com.ariuan.snake.GatewayDevice
import com.ariuan.snake.PASSTHROUGH_NOTE
import com.ariuan.snake.PartStatus
import com.ariuan.snake.ServerConfig
import com.ariuan.snake.ServerPairing
import com.ariuan.snake.ServerSettings
import com.ariuan.snake.ServerView
import com.ariuan.snake.ServerVpn
import com.ariuan.snake.Snake
import com.ariuan.snake.SnakeyProtocol
import com.ariuan.snake.VpnClient
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.serverDeviceIn
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// A computer as a server for other devices, as a router is: a snakey
// server, gateway mode for devices without an app, and an OpenVPN and a
// WireGuard server. The same page as the Mac's
// (mac/Sources/Snake/ServerPage.swift and ServerSheets.swift).

/** What the person is asked about before it is removed. */
private data class Removing(val name: String, val text: String, val remove: () -> Unit)

@Composable
internal fun ServerPage(computers: ComputersModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val computer by there.computer.collectAsStateWithLifecycle()
    val status by there.status.collectAsStateWithLifecycle()
    val server by there.server.collectAsStateWithLifecycle()
    val problem by there.serverProblem.collectAsStateWithLifecycle()
    val newClient by there.newClient.collectAsStateWithLifecycle()
    var removing by remember { mutableStateOf<Removing?>(null) }
    // A profile that is not saved yet, and whose page is gone: it exists nowhere else.
    LaunchedEffect(newClient) { newClient?.let { computers.open(ComputerPlace.Client(computer.id, it.vpn)) } }
    EditorPage("Server on ${computer.name}", snackbar, canSave = false, onSave = null, onBack = onBack) {
        val view = server
        val why = problem
        when {
            status == null -> ComputerMissing(there)
            status?.running == false -> Note("Snake is off. ${there.here} serves other devices only while Snake routes.")
            view != null -> Parts(computers, there, view) { removing = it }
            why != null -> WarningLine(why)
            else -> Waiting("Reading its server\u2026")
        }
    }
    removing?.let { r -> Confirm("Remove \u201c${r.name}\u201d?", r.text, "Remove", { removing = null }, r.remove) }
}

@Composable
private fun Parts(computers: ComputersModel, there: ComputerModel, view: ServerView, ask: (Removing) -> Unit) {
    val id = there.computer.value.id
    val here = there.here
    val c = view.config ?: ServerConfig()
    // With a damaged setup the helper refuses every change.
    val usable = view.fileError.isEmpty()
    if (!usable) WarningLine("The server's settings file cannot be read, so nothing can be changed here: ${view.fileError}")

    @Composable
    fun Flag(title: String, checked: Boolean, what: String, change: (ServerConfig, Boolean) -> ServerConfig) = Group {
        GroupItem(
            index = 0, count = 1, title = title,
            trailing = {
                Switch(
                    checked = checked, enabled = usable,
                    onCheckedChange = { on -> there.changeServer("Turning $what ${if (on) "on" else "off"}") { change(it, on) } },
                )
            },
        )
    }

    fun settings() = computers.open(ComputerPlace.Settings(id, ServerSettings(c)))
    FilledTonalButton(onClick = ::settings, enabled = usable, modifier = Modifier.padding(top = 4.dp)) { Text("Server settings") }

    SectionTitle("Snakey server")
    Flag("Let devices connect to $here", c.on, "the snakey server") { s, on -> s.copy(on = on) }
    if (c.on) {
        PartState(view.status, c.on)
        Line("Address for devices", c.host.ifEmpty { "Not set: only on its own network" })
        c.protocols.forEach { (p, port) -> Line(p.title, port, p) }
    }
    Note(
        if (c.on) {
            "To connect from outside your home, forward these ports to $here on your router: ${c.protocols.joinToString(", ") { it.second }}. The server runs while Snake routes there."
        } else {
            "Devices with Snake connect to $here from anywhere, and their connections go through its policies."
        },
    )

    if (c.on || c.devices.isNotEmpty()) {
        SectionTitle("Devices")
        if (c.devices.isEmpty()) Note("No device yet.")
        Group {
            c.devices.forEachIndexed { i, d ->
                val over = view.sessions[d.name]?.let { "Connected over " + (SnakeyProtocol.of(it)?.title ?: it) } ?: "Not connected"
                Entry(i, c.devices.size, d.name, listOf(over, d.address).filter { it.isNotEmpty() }.joinToString(" \u00b7 "), usable, protocolNamedIn(over)) {
                    ask(Removing(d.name, "It is disconnected and can no longer connect to $here, until you pair it again.") {
                        there.changeServer("Removing \u201c${d.name}\u201d") { s -> s.copy(devices = s.devices.filter { it.pin != d.pin }) }
                    })
                }
            }
        }
        // The helper pairs only while its server is on.
        val ready = usable && c.on && view.status.on
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 8.dp)) {
            FilledTonalButton(onClick = { computers.open(ComputerPlace.Pair(id)) }, enabled = ready) { Text("Pair a device") }
            OutlinedButton(onClick = { computers.open(ComputerPlace.Invite(id)) }, enabled = ready) { Text("Other ways") }
        }
        Note("To choose what one device does, add its name to a policy's apps, such as \u201cdevice:${c.devices.firstOrNull()?.name ?: "Phone"}\u201d.")
    }

    SectionTitle("Gateway")
    Flag("Be the router for devices without an app", c.gatewayOn, "gateway mode") { s, on -> s.copy(gatewayOn = on) }
    if (c.gatewayOn) {
        PartState(view.gateway, c.gatewayOn)
        if (view.gateway.on && view.gatewayAddress.isNotEmpty()) Line("Router (gateway)", view.gatewayAddress)
        if (view.gateway.on && view.gatewayDns.isNotEmpty()) Line("DNS server", view.gatewayDns)
        Group {
            c.gatewayDevices.forEachIndexed { i, d ->
                Entry(i, c.gatewayDevices.size, d.name, d.address, usable) {
                    ask(Removing(d.name, "Only its name goes. The device can still use $here as its router.") {
                        there.changeServer("Removing \u201c${d.name}\u201d") { s -> s.copy(gatewayDevices = s.gatewayDevices.filter { it.address != d.address }) }
                    })
                }
            }
        }
        FilledTonalButton(onClick = { computers.open(ComputerPlace.Gateway(id)) }, enabled = usable, modifier = Modifier.padding(top = 8.dp)) { Text("Name a device") }
    }
    Note(
        if (c.gatewayOn) {
            "In the network settings of a TV or a games console, enter these two by hand. Any device on that network may use them. " +
                if (c.gatewayInterface.isEmpty()) {
                    "On another network this pauses by itself."
                } else {
                    "On another network this pauses only while \u201c${c.gatewayInterface}\u201d is the interface $here is online with."
                }
        } else {
            "For a TV or a games console: it uses $here as its router, and its connections go through the policies there."
        },
    )

    @Composable
    fun Vpn(vpn: ServerVpn, status: PartStatus, connected: Set<String>, change: (ServerConfig, Boolean) -> ServerConfig) {
        val on = c.isOn(vpn)
        SectionTitle("${vpn.title} server")
        Flag("Let ${vpn.title} apps connect", on, "the ${vpn.title} server", change)
        if (on) {
            PartState(status, on)
            Line("Port", c.portText(vpn))
        }
        val clients = c.clients(vpn)
        Group {
            clients.forEachIndexed { i, client: VpnClient ->
                Entry(i, clients.size, client.name, (if (client.name in connected) "Connected" else "Not connected") + " \u00b7 ${client.address}", usable) {
                    ask(Removing(client.name, "Its profile stops working for good. To let it in again, add it again and give it the new profile.") { there.removeClient(client) })
                }
            }
        }
        if (on) {
            FilledTonalButton(onClick = { computers.open(ComputerPlace.Client(id, vpn)) }, enabled = usable, modifier = Modifier.padding(top = 8.dp)) { Text("Add a client") }
        }
        Note(
            if (on) {
                "Each client gets a profile of its own for its ${vpn.title} app. From outside your home, forward ${c.portText(vpn)} to $here on your router."
            } else {
                "For devices that have ${if (vpn == ServerVpn.OPENVPN) "an OpenVPN" else "a WireGuard"} app but not Snake."
            },
        )
    }
    Vpn(ServerVpn.OPENVPN, view.openVpn, view.openVpnConnected) { s, on -> s.copy(openVpnOn = on) }
    view.wireGuard?.let { w -> Vpn(ServerVpn.WIREGUARD, w, view.wireGuardConnected) { s, on -> s.copy(wireGuardOn = on) } }

    SectionTitle("While serving")
    Flag("Keep $here awake", !c.allowSleep, "\u201cKeep $here awake\u201d") { s, on -> s.copy(allowSleep = !on) }
    if (c.servesAny && !c.allowSleep && view.awakeError.isNotEmpty()) WarningLine("$here may fall asleep: ${view.awakeError}")
    if (view.firewallError.isNotEmpty()) WarningLine(view.firewallError)
    Note("Devices cannot reach a computer that sleeps. The display still turns off, and closing the lid can still put $here to sleep.")
}

/** How a part goes, or what is wrong in red. */
@Composable
private fun PartState(status: PartStatus, wanted: Boolean) {
    if (status.on && status.error.isNotEmpty()) WarningLine(status.error) else Line("State", status.text(wanted))
}

/** A name with its value at the other end. */
@Composable
private fun Line(name: String, value: String, protocol: SnakeyProtocol? = null) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
    ) {
        if (protocol != null) ProtocolIcon(protocol)
        Text(name, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        SelectionContainer { Text(value, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

/** A device or client with its Remove button. */
@Composable
private fun Entry(index: Int, count: Int, name: String, text: String, enabled: Boolean, protocol: SnakeyProtocol? = null, onRemove: () -> Unit) = GroupItem(
    index = index, count = count, title = name, supporting = text,
    supportingIcon = protocolIconSlot(protocol, 16.dp),
    trailing = { IconButton(onClick = onRemove, enabled = enabled) { Icon(Icons.Filled.Close, contentDescription = "Remove $name") } },
)

/** The server's address, protocols, ports and networks. */
@Composable
internal fun ServerSettingsPage(model: AppModel, there: ComputerModel, place: ComputerPlace.Settings, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val server by there.server.collectAsStateWithLifecycle()
    var s by rememberDraft(model.drafts, "server.settings.${there.computer.value.id}") { place.draft }
    val here = there.here
    val problem = s.problem
    EditorPage(
        "Server settings", snackbar, canSave = problem == null,
        onSave = {
            val typed = s
            there.changeServer("Saving the server's settings", again = {
                model.computers.show(listOf(ComputerPlace.Of(place.id), ComputerPlace.Server(place.id), place.copy(draft = typed)))
            }) { typed.applyTo(it) }
            onBack()
        },
        onBack = onBack,
    ) {
        problem?.let { WarningLine(it) }
        SectionTitle("For devices away from home")
        Field("Address", s.host, "home.example.org or 203.0.113.7", KeyboardType.Uri) { s = s.copy(host = it) }
        Note("The name or public address devices reach $here at, without a port. Leave it empty when they only connect on your own network: a device you pair then uses the address of $here there.")

        SectionTitle("Snakey protocols")
        SwitchRow("Mamba", SnakeyProtocol.MAMBA.summary, s.mamba) { s = s.copy(mamba = it) }
        if (s.mamba) PortField("Mamba port (UDP)", s.mambaPort) { s = s.copy(mambaPort = it) }
        SwitchRow("Viper", SnakeyProtocol.VIPER.summary, s.viper) { s = s.copy(viper = it) }
        SwitchRow("Boa", SnakeyProtocol.BOA.summary, s.boa) { s = s.copy(boa = it) }
        if (s.viper || s.boa) {
            PortField(if (!s.boa) "Viper port (UDP)" else if (s.viper) "Viper (UDP) and Boa (TCP) port" else "Boa port (TCP)", s.port) { s = s.copy(port = it) }
        }
        SwitchRow("Cobra", SnakeyProtocol.COBRA.summary, s.cobra) { s = s.copy(cobra = it) }
        if (s.cobra) PortField("Cobra port (TCP)", s.cobraPort) { s = s.copy(cobraPort = it) }

        SectionTitle("Snakey traffic")
        Field("Networks", s.routes, "Everything") { s = s.copy(routes = it) }
        Note("What devices send through $here. Empty: everything. Or some networks, separated by commas, such as 192.168.1.0/24.")
        Field("Tunnel network", s.address, ServerConfig.ADDRESS) { s = s.copy(address = it) }
        PortField("Packet size (MTU)", s.mtu, "Default") { s = s.copy(mtu = it) }
        SwitchRow("Pace Viper with BBR", "Another way to choose the speed Viper sends with", s.bbr) { s = s.copy(bbr = it) }
        SwitchRow("Passthrough", PASSTHROUGH_NOTE.removePrefix("Passthrough: ").replaceFirstChar { it.uppercase() }.replace("this phone", "the computer").replace("saves battery and CPU", "saves CPU"), s.passthrough) { s = s.copy(passthrough = it) }

        SectionTitle("Gateway")
        Field("Network interface", s.gatewayInterface, "Automatic") { s = s.copy(gatewayInterface = it) }

        SectionTitle("OpenVPN server")
        Choice(listOf(false to "UDP", true to "TCP"), s.openVpnTcp, Modifier.padding(horizontal = 16.dp)) { s = s.copy(openVpnTcp = it) }
        PortField("Port", s.openVpnPort) { s = s.copy(openVpnPort = it) }
        Field("Clients' network", s.openVpnNetwork, ServerConfig.OPENVPN_NETWORK) { s = s.copy(openVpnNetwork = it) }
        if (server?.config?.openVpnClients?.isNotEmpty() == true) {
            Note("The port and UDP or TCP are written into each client's profile. After a change here, the profiles handed out before stop working: remove those clients and add them again.")
        }

        if (server?.wireGuard != null) {
            SectionTitle("WireGuard server")
            PortField("Port (UDP)", s.wireGuardPort) { s = s.copy(wireGuardPort = it) }
            Field("Clients' network", s.wireGuardNetwork, ServerConfig.WIREGUARD_NETWORK) { s = s.copy(wireGuardNetwork = it) }
            if (server?.config?.wireGuardClients?.isNotEmpty() == true) {
                Note("The port is written into each client's profile. After a change here, the profiles handed out before stop working: remove those clients and add them again. The network can change only while there are no clients.")
            }
        }
        // Again beside the last fields: the top of the page is off the screen there.
        problem?.let { WarningLine(it) }
    }
}

@Composable
private fun PortField(label: String, value: String, placeholder: String = "", onChange: (String) -> Unit) = Field(label, value, placeholder, KeyboardType.Number, onChange = onChange)

/** Shows seven icons and waits for the device they are entered on. */
@Composable
internal fun ServerPairPage(computers: ComputersModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val wait = there.pairing
    val state by wait.state.collectAsStateWithLifecycle()
    val complaint by wait.complaint.collectAsStateWithLifecycle()
    val comparing by wait.comparing.collectAsStateWithLifecycle()
    val matched by wait.matched.collectAsStateWithLifecycle()
    val here = there.here
    val activity = LocalContext.current as? Activity
    DisposableEffect(wait) {
        wait.open()
        // A rotation: the same wait shows again in a moment.
        onDispose { if (activity?.isChangingConfigurations != true) wait.close() }
    }
    EditorPage("Pair a device", snackbar, canSave = false, onSave = null, onBack = onBack) {
        val p = state
        val why = complaint
        val compared = p?.compared(comparing)
        when {
            why != null -> {
                WarningLine(why)
                FilledTonalButton(onClick = { wait.again() }) { Text("Try again") }
            }
            p == null -> Waiting("Getting ready\u2026")
            p.state == ServerPairing.DONE -> {
                Text("\u201c${p.device.ifEmpty { "The device" }}\u201d can now connect to $here.", modifier = Modifier.padding(16.dp))
                Button(onClick = onBack) { Text("Done") }
            }
            compared == null -> {
                if (p.enter.isNotEmpty()) {
                    SectionTitle("Enter these icons on the device")
                    Spacer(Modifier.height(8.dp))
                    PairingIconGrid(p.enter)
                    Note("In this order. Only a device with the right icons is added; wrong ones end the wait, and new icons are needed.")
                }
                val older = p.older
                if (older != null) {
                    WarningLine("A device with an older version connected from ${older.from}. It cannot take these icons, but you can compare its own.")
                    FilledTonalButton(onClick = { wait.comparing.value = true }) { Text("Compare icons instead") }
                } else if (comparing) {
                    WarningLine("The older device left or said the icons differ. Nothing was shared with it. To compare with it again, start again.")
                    FilledTonalButton(onClick = { wait.again() }) { Text("Start again") }
                } else if (p.olderRefused) {
                    WarningLine("A device with an older version tried to connect. To compare icons with it, start again.")
                    FilledTonalButton(onClick = { wait.again() }) { Text("Start again") }
                }
                Waiting("Waiting for a device\u2026")
                if (p.qr.isNotEmpty()) QrCode(p.qr, "QR code with the address of $here", 200.dp)
                Note(
                    "On the other device, open Snake, add a snakey tunnel and choose to pair." +
                        if (p.nearby) " On this network it finds $here by itself. A phone can scan the code too." else "",
                )
                if (p.addresses.isNotEmpty()) {
                    SectionTitle("Or enter this address there")
                    p.addresses.forEach { a -> SelectionContainer { Text(a, fontFamily = FontFamily.Monospace, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) } }
                }
                OutlinedButton(
                    onClick = { computers.show(computers.pages.value.dropLast(1) + ComputerPlace.Invite(there.computer.value.id)) },
                    modifier = Modifier.padding(top = 12.dp),
                ) { Text("Other ways") }
            }
            else -> {
                SectionTitle("Do these match the device's icons?")
                Spacer(Modifier.height(8.dp))
                PairingIconGrid(compared)
                Spacer(Modifier.height(16.dp))
                if (matched || p.state == ServerPairing.OTHER) {
                    Waiting("They match here. Waiting for the device's side\u2026")
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick = { wait.answer(false) }) { Text("They differ") }
                        Button(onClick = { wait.answer(true) }) { Text("They match") }
                    }
                }
                Note("Compare all seven, in this order, with the device's screen. If any differ, someone may be in between: tap \"They differ\" and nothing is shared.")
            }
        }
    }
}

/** A QR code, drawn once for its text: dark on light, also in dark mode. */
@Composable
private fun QrCode(text: String, label: String, size: Dp) {
    val picture = remember(text) { qrPicture(text) } ?: return
    Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
        // One pixel per module, drawn larger without smoothing.
        Image(
            picture, contentDescription = label, filterQuality = FilterQuality.None,
            modifier = Modifier.background(Color.White, RoundedCornerShape(8.dp)).padding(4.dp).size(size),
        )
    }
}

/** One pixel per module, with the empty border a scanner needs; null: too long for a code. */
private fun qrPicture(text: String): ImageBitmap? = runCatching {
    val hints = buildMap<EncodeHintType, Any> {
        put(EncodeHintType.ERROR_CORRECTION, ErrorCorrectionLevel.M)
        if (text.any { it.code > 126 }) put(EncodeHintType.CHARACTER_SET, "UTF-8")
    }
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, hints)
    val dots = IntArray(m.width * m.height) { i -> if (m.get(i % m.width, i / m.width)) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
    createBitmap(m.width, m.height).apply { setPixels(dots, 0, m.width, 0, 0, m.width, m.height) }.asImageBitmap()
}.getOrNull()

/** Without icons: the computer's invite goes to the device, and the device's code comes back. */
@Composable
internal fun ServerInvitePage(model: AppModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val context = LocalContext.current
    val view = there.server.collectAsStateWithLifecycle().value ?: ServerView()
    val config = view.config ?: ServerConfig()
    val working by model.computers.working.collectAsStateWithLifecycle()
    val complaint by model.computers.complaint.collectAsStateWithLifecycle()
    var code by rememberDraft(model.drafts, "invite.code.${there.computer.value.id}") { "" }
    var name by rememberDraft(model.drafts, "invite.name.${there.computer.value.id}") { "" }
    val device = remember(code) { serverDeviceIn(code) }
    val chosen = name.trim().ifEmpty { device?.name?.trim() ?: "" }
    val problem = when {
        working || device == null -> null
        config.devices.any { it.pin == device.pin } -> "This device is on the list already."
        config.nameTaken(chosen) -> "Another device has this name. Choose another one."
        else -> null
    }
    EditorPage("Add a device by code", snackbar, canSave = false, onSave = null, onBack = onBack) {
        SectionTitle("1. Give the device this invite")
        if (view.invite.isNotEmpty()) {
            Text(
                view.invite, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall,
                maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 16.dp),
            )
            FilledTonalButton(onClick = { copySecret(context, view.invite) }, modifier = Modifier.padding(top = 8.dp)) { Text("Copy invite") }
        } else if (config.host.isEmpty()) {
            Note("An invite holds the address of ${there.here}. Enter it in Server settings first.")
        } else {
            WarningLine(view.inviteError.ifEmpty { "The server is not running yet." })
        }
        Note("Send it privately: whoever has it can see that a server answers there, but only a device you add below can connect.")

        SectionTitle("2. Add the device")
        OutlinedTextField(
            value = code, onValueChange = { code = it },
            label = { Text("Device code") }, placeholder = { Text("snakey-device:\u2026") },
            minLines = 2, maxLines = 5, enabled = !working,
            textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.fillMaxWidth(),
        )
        Field("Name", name, device?.name?.ifEmpty { null } ?: "Phone", enabled = !working) { name = it }
        Note("The device shows its code, or its pin (sha256:\u2026), after it took the invite. With a pin alone it cannot use Mamba or Cobra.")
        (complaint ?: problem)?.let { WarningLine(it) }
        Button(
            onClick = {
                val added = device?.copy(name = chosen) ?: return@Button
                model.computers.saveFromPage(there, "Adding \u201c$chosen\u201d") { c ->
                    if (c.devices.any { it.pin == added.pin }) c else c.copy(devices = c.devices + added)
                }
            },
            enabled = !working && device != null && chosen.isNotEmpty() && problem == null,
        ) { Text(if (working) "Adding\u2026" else "Add device") }
    }
}

/** The invite holds the server's knock key: the clipboard's preview hides it (Android 13 and later). */
private fun copySecret(context: Context, text: String) {
    val clip = ClipData.newPlainText("Snakey invite", text)
    // ClipDescription.EXTRA_IS_SENSITIVE by its value, which older versions ignore.
    clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
}

/** Gives a device of gateway mode a name, by its address. */
@Composable
internal fun GatewayDevicePage(model: AppModel, there: ComputerModel, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val config = there.server.collectAsStateWithLifecycle().value?.config ?: ServerConfig()
    val working by model.computers.working.collectAsStateWithLifecycle()
    val complaint by model.computers.complaint.collectAsStateWithLifecycle()
    var name by rememberDraft(model.drafts, "gateway.name.${there.computer.value.id}") { "" }
    var address by rememberDraft(model.drafts, "gateway.address.${there.computer.value.id}") { "" }
    val taken = !working && config.nameTaken(name)
    EditorPage("Name a device", snackbar, canSave = false, onSave = null, onBack = onBack) {
        Field("Name", name, "Living Room TV", enabled = !working) { name = it }
        Field("Address", address, "192.168.1.31", KeyboardType.Uri, enabled = !working) { address = it }
        Note("The address the device has on that network; its network settings show it. Rules and the Activity page then use the name.")
        (complaint ?: if (taken) "Another device has this name. Choose another one." else null)?.let { WarningLine(it) }
        Button(
            onClick = {
                val d = GatewayDevice(name.trim(), address.trim())
                model.computers.saveFromPage(there, "Naming \u201c${d.name}\u201d") { c ->
                    c.copy(gatewayDevices = c.gatewayDevices.filter { it.address != d.address } + d)
                }
            },
            enabled = !working && name.isNotBlank() && address.isNotBlank() && !taken,
        ) { Text(if (working) "Adding\u2026" else "Add name") }
    }
}

/**
 * Adds a client of the OpenVPN or the WireGuard server and hands out its
 * profile, which exists only here: the computer does not keep the
 * client's key.
 */
@Composable
internal fun VpnClientPage(model: AppModel, there: ComputerModel, asked: ServerVpn, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val context = LocalContext.current
    val config = there.server.collectAsStateWithLifecycle().value?.config ?: ServerConfig()
    val new by there.newClient.collectAsStateWithLifecycle()
    val complaint by model.computers.complaint.collectAsStateWithLifecycle()
    // A profile not saved yet comes first, also the other server's.
    val vpn = new?.vpn ?: asked
    val made = new?.profile
    val working = new != null && made == null
    var name by rememberDraft(model.drafts, "client.name.${there.computer.value.id}") { "" }
    var host by rememberDraft(model.drafts, "client.host.${there.computer.value.id}") { config.host }
    var saveTrouble by rememberDraft<String?>(model.drafts, "client.trouble.${there.computer.value.id}") { null }
    // The code holds the device's key: shown only when asked for.
    var codeShown by rememberDraft(model.drafts, "client.code.${there.computer.value.id}") { false }
    var leaving by rememberSaveable { mutableStateOf(false) }

    fun finish() {
        there.newClient.value = null
        onBack()
    }

    fun leave() {
        when {
            // The answer holds the only copy of the profile.
            working -> {}
            made != null && new?.saved != true -> leaving = true
            made != null -> finish()
            else -> onBack()
        }
    }

    // "application/octet-stream": Android then keeps the name's .conf or .ovpn.
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val profile = there.newClient.value?.profile
        if (uri == null || profile == null) return@rememberLauncherForActivityResult
        val app = context.applicationContext
        // It ends also when the screen goes meanwhile.
        Snake.scope.launch {
            outcomeOf {
                withContext(Dispatchers.IO) {
                    // "wt": a file that was there before is emptied first.
                    val out = app.contentResolver.openOutputStream(uri, "wt") ?: throw java.io.IOException("the file cannot be opened")
                    out.use { it.write(profile.profile.toByteArray()) }
                }
            }.onSuccess {
                saveTrouble = null
                val now = there.newClient.value
                if (now?.profile == profile) there.newClient.value = now.copy(saved = true)
            }.onFailure { saveTrouble = "Could not save the profile. ${it.reason}" }
        }
    }

    EditorPage(if (vpn == ServerVpn.OPENVPN) "Add an OpenVPN client" else "Add a WireGuard client", snackbar, canSave = false, onSave = null, onBack = ::leave) {
        if (made != null) {
            Text("\u201c${made.name}\u201d was added.", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(16.dp))
            Button(onClick = { saver.launch(made.fileName) }) { Text(if (new?.saved == true) "Save again" else "Save profile") }
            Note("Open the file in the device's ${vpn.title} app. It holds the device's key, so move it privately and delete it afterwards. Snake does not keep a copy: save it now.")
            saveTrouble?.let { WarningLine(it) }
            // The WireGuard phone apps scan a .conf as it is.
            if (vpn == ServerVpn.WIREGUARD) {
                if (codeShown) {
                    SecretScreen()
                    QrCode(made.profile, "QR code with the profile of \u201c${made.name}\u201d", 280.dp)
                } else {
                    OutlinedButton(onClick = { codeShown = true }) { Text("Show QR code") }
                }
                Note("Or scan this in a phone's WireGuard app. Whoever sees the code can connect as this device.")
            }
            FilledTonalButton(onClick = ::leave) { Text("Done") }
        } else {
            Field("Name", name, "Tablet", enabled = !working) { name = it }
            Field("Address", host, "home.example.org or 203.0.113.7", KeyboardType.Uri, enabled = !working) { host = it }
            Note("The name or address the device reaches ${there.here} at. It is written into the profile.")
            val problem = when {
                working -> null
                config.nameTaken(name) -> "Another device has this name. Choose another one."
                else -> ServerSettings.hostProblem(host)
            }
            (complaint ?: problem)?.let { WarningLine(it) }
            Button(
                onClick = { model.computers.addClient(there, vpn, name.trim(), host.trim()) },
                enabled = !working && name.isNotBlank() && host.isNotBlank() && problem == null,
            ) { Text(if (working) "Adding\u2026" else "Add client") }
        }
    }
    if (leaving) {
        Confirm(
            "Close without saving the profile?",
            (if (codeShown) "Close it only if the device has scanned the code. " else "") +
                "The profile cannot be shown again. You would have to remove the client and add it again.",
            "Close", { leaving = false }, ::finish,
        )
    }
}

/** While this shows, the screen stays out of screenshots, recordings and the list of recent apps. */
@Composable
private fun SecretScreen() {
    val window = (LocalContext.current as? Activity)?.window ?: return
    DisposableEffect(window) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onDispose { window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }
    }
}
