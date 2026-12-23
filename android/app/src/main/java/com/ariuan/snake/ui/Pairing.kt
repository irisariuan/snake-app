@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import android.app.Activity
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.PairAnswer
import com.ariuan.snake.PairEntry
import com.ariuan.snake.PairJoin
import com.ariuan.snake.PairServer
import com.ariuan.snake.SNAKEY_PAIR_PREFIX
import com.ariuan.snake.SNAKE_CONTROL_PREFIX
import com.ariuan.snake.Snake
import com.ariuan.snake.TYPE_SNAKEY
import com.ariuan.snake.reason
import com.ariuan.snake.snakeControlTarget
import com.ariuan.snake.snakeyPairTarget
import com.ariuan.snake.withSnakey
import com.ariuan.snake.tr
import com.ariuan.snake.said
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import kotlinx.coroutines.launch

// Pairing with a snakey server by icons, as on the Mac: find the server that
// waits for a device and tap the 7 of the person's 64 icons on its screen.
// Wrong icons end the server's wait. With an older server or helper both
// show 7 icons, and the person says on both whether they match. The core
// does the handshake (POST /v1/snakey/pair/join, .../answer); the app takes
// the icons and adds the tunnel, as after an invite.

/** How a shape of a pairing icon is painted. */
enum class PairPaint { EVEN_ODD, NON_ZERO, STROKE }

/** One shape: SVG path data (M L C Q Z) in a 32 x 32 box; width is the line width of a stroke. */
data class PairShape(val paint: PairPaint, val width: Float, val path: String)

/** One of the 64 pairing icons: the person's own drawing (PairingIconData.kt). */
data class PairingIcon(val name: String, val shapes: List<PairShape>) {
    /**
     * Drawn black; Icon() tints the whole picture with LocalContentColor, so
     * it follows light and dark theme like the protocol icons.
     */
    val vector: ImageVector by lazy {
        ImageVector.Builder(name = name, defaultWidth = 32.dp, defaultHeight = 32.dp, viewportWidth = 32f, viewportHeight = 32f).apply {
            for (s in shapes) {
                val nodes = addPathNodes(s.path)
                when (s.paint) {
                    PairPaint.STROKE -> addPath(
                        nodes,
                        stroke = SolidColor(Color.Black),
                        strokeLineWidth = s.width,
                        strokeLineCap = StrokeCap.Round,
                        strokeLineJoin = StrokeJoin.Round,
                    )
                    PairPaint.EVEN_ODD -> addPath(nodes, pathFillType = PathFillType.EvenOdd, fill = SolidColor(Color.Black))
                    PairPaint.NON_ZERO -> addPath(nodes, pathFillType = PathFillType.NonZero, fill = SolidColor(Color.Black))
                }
            }
        }.build()
    }

    companion object {
        /** The icon the handshake calls number n (0..63). */
        fun number(n: Int): PairingIcon? = PAIRING_ICONS.getOrNull(n)
    }
}

/** The 7 icons of a pairing in reading order, each with its number and name under it. */
@Composable
fun PairingIconGrid(icons: List<PairJoin.Icon>, size: Dp = 44.dp) {
    FlowRow(
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentDescription = icons.joinToString(", ") { it.name } },
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        icons.forEachIndexed { i, icon ->
            Column(Modifier.width(size + 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                val drawn = PairingIcon.number(icon.n)
                if (drawn != null) {
                    Icon(drawn.vector, contentDescription = null, modifier = Modifier.size(size))
                } else {
                    Text("?", style = MaterialTheme.typography.headlineMedium)
                }
                Text("${i + 1}. ${icon.name}", style = MaterialTheme.typography.labelSmall, textAlign = TextAlign.Center, maxLines = 2)
            }
        }
    }
}

/**
 * Takes the icons the other side shows (entry.count of them): the ones
 * tapped so far, and below them all 64 to tap, which scroll by themselves
 * so that the others stay in sight. action: the text of the button that
 * sends them. sent: what to say while the other side answers, or null.
 * onChange gets the change and not its result, so that of two quick taps
 * none is lost. around: the height, in dp, of what is on the screen
 * beside the 64 icons.
 */
@Composable
internal fun IconEntry(prompt: String, entry: PairEntry, action: String, sent: String?, onChange: ((PairEntry) -> PairEntry) -> Unit, around: Int = 360, onSend: () -> Unit) {
    Note(prompt)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp)
            .clearAndSetSemantics {
                contentDescription = tr("Entered {0} of {1}", entry.numbers.size, entry.count) + ": " + entry.numbers.joinToString(", ") { PAIRING_ICONS[it].name }
                liveRegion = LiveRegionMode.Polite
            },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        repeat(entry.count) { i ->
            val next = i == entry.numbers.size
            Surface(
                shape = RoundedCornerShape(8.dp),
                border = BorderStroke(if (next) 2.dp else 1.dp, if (next) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant),
                modifier = Modifier.weight(1f, fill = false).widthIn(max = 48.dp).fillMaxWidth().height(44.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    val icon = entry.numbers.getOrNull(i)?.let(PairingIcon::number)
                    if (icon != null) {
                        Icon(icon.vector, contentDescription = null, modifier = Modifier.size(30.dp))
                    } else {
                        Text("${i + 1}", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
    if (sent != null) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.height(48.dp)) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            Spacer(Modifier.width(10.dp))
            Text(sent)
        }
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(onClick = { onChange { it.undo() } }, enabled = entry.numbers.isNotEmpty()) { Text(tr("Undo")) }
            Button(onClick = onSend, enabled = entry.isFull) { Text(action) }
        }
    }
    Spacer(Modifier.height(8.dp))
    val open = sent == null && !entry.isFull
    LazyVerticalGrid(
        columns = GridCells.Adaptive(56.dp),
        // What the rest of the page leaves; on a low screen the page scrolls too.
        modifier = Modifier
            .fillMaxWidth()
            .height((LocalConfiguration.current.screenHeightDp - around).coerceAtLeast(200).dp)
            .alpha(if (open) 1f else 0.5f),
    ) {
        items(PAIRING_ICONS.size) { n ->
            val icon = PAIRING_ICONS[n]
            Column(
                Modifier
                    .clickable(enabled = open, role = Role.Button) { onChange { it.add(n) } }
                    .padding(vertical = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Icon(icon.vector, contentDescription = null, modifier = Modifier.size(32.dp))
                Text(icon.name, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Which join is the current one, and whether the form is gone. */
private class Attempts {
    @Volatile var current = 0
    @Volatile var gone = false
}

private sealed interface PairStep {
    data object Choose : PairStep
    data class Connecting(val where: String) : PairStep

    /** The person enters the icons, or compares them (PairJoin.enter). */
    data class Icons(val join: PairJoin) : PairStep

    /** The person has answered; waiting for the server's side. */
    data class Confirming(val join: PairJoin) : PairStep
}

/**
 * Makes a snakey tunnel by pairing with a server that waits for a device,
 * saves it and opens its page. connectAtOnce: connect to this address at
 * once (pictures in CI). toManage: the same with a computer whose Snake
 * this phone then manages.
 */
@Composable
internal fun SnakeyPairForm(
    model: AppModel,
    config: Config,
    connectAtOnce: String?,
    onAdded: (String) -> Unit,
    /** True while a pairing runs (the page should not offer to switch away). */
    onBusy: (Boolean) -> Unit = {},
    /** Not a tunnel: a computer this phone may then manage. onAdded gets its id. */
    toManage: Boolean = false,
) {
    val other = if (toManage) tr("computer") else tr("server")
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // The pairing itself lives in model.drafts: a rotation keeps it going
    // (the join id and icons stay out of the saved-instance Bundle).
    var step by rememberDraft<PairStep>(model.drafts, "pair.step") { PairStep.Choose }
    var name by rememberDraft(model.drafts, "pair.name") { config.freeTunnelName("Snakey", TYPE_SNAKEY) }
    val taken = !toManage && config.tunnelNameTaken(name, TYPE_SNAKEY)
    var device by rememberDraft(model.drafts, "pair.device") { deviceName(model, context) }
    var address by rememberDraft(model.drafts, "pair.address") { "" }
    var nearby by remember { mutableStateOf<List<PairServer>>(emptyList()) }
    var looking by remember { mutableStateOf(false) }
    var entry by rememberDraft(model.drafts, "pair.entry") { PairEntry() }
    var complaint by rememberDraft<String?>(model.drafts, "pair.complaint") { null }
    var done by rememberDraft(model.drafts, "pair.done") { false }
    // Outlives the form: a join that comes back after the person moved on
    // (cancelled, left the page, connected elsewhere) is told no, so the
    // server is not left holding its one chance.
    val attempts = model.drafts.state("pair.attempts") { Attempts() }.value
    // The new tunnel's id, opened by whichever form shows when the save
    // lands: before or after a rotation.
    var addedId by rememberDraft<String?>(model.drafts, "pair.added") { null }
    LaunchedEffect(addedId) {
        addedId?.let {
            addedId = null
            onAdded(it)
        }
    }
    val activity = context as? Activity
    LaunchedEffect(step) { onBusy(step !is PairStep.Choose) }
    val namesOk = (toManage || name.isNotBlank()) && device.isNotBlank() && !taken
    val prefix = if (toManage) SNAKE_CONTROL_PREFIX else SNAKEY_PAIR_PREFIX
    fun targetOf(text: String) = if (toManage) snakeControlTarget(text) else snakeyPairTarget(text)

    // Not in the screen's scope: a late "no" must still go out.
    fun refuse(join: PairJoin) {
        Snake.scope.launch { if (toManage) model.computers.answer(join.id, PairAnswer.Stop) else model.pairAnswer(join.id, PairAnswer.Stop) }
    }

    fun look() {
        looking = true
        scope.launch {
            model.pairNearby(toManage).fold(
                onSuccess = { nearby = it },
                onFailure = { if (step is PairStep.Choose) complaint = said(it.message ?: it.toString()) },
            )
            looking = false
        }
    }

    fun connect(target: String) {
        // At once: the page moves on; it comes back with a message if this fails.
        complaint = null
        step = PairStep.Connecting(if (target.startsWith(prefix)) tr("the {0}", other) else target)
        val mine = ++attempts.current
        val who = device.trim()
        // Not in the screen's scope: the answer to a late join must still go out
        // after the page is gone.
        Snake.scope.launch {
            val result = if (toManage) model.computers.join(target, who) else model.pairJoin(target, who)
            val current = !attempts.gone && attempts.current == mine && step is PairStep.Connecting
            result.fold(
                onSuccess = { join ->
                    if (current) {
                        entry = PairEntry()
                        step = PairStep.Icons(join)
                    } else {
                        refuse(join)
                    }
                },
                onFailure = {
                    if (current) {
                        step = PairStep.Choose
                        complaint = tr("Could not pair: {0}", said(it.message ?: it.toString()))
                    }
                },
            )
        }
    }

    fun answer(join: PairJoin, answer: PairAnswer) {
        // Tapped twice: the first counts.
        if (step !is PairStep.Icons) return
        if (answer == PairAnswer.Stop) {
            // At once: nothing is shared, back to the start.
            step = PairStep.Choose
            complaint = tr("Stopped: the icons differed, so nothing was shared. Start pairing again on the {0}.", other)
            refuse(join)
            return
        }
        step = PairStep.Confirming(join)
        val called = name.trim()
        if (toManage) {
            Snake.scope.launch {
                model.computers.answer(join.id, answer).fold(
                    onSuccess = { made ->
                        done = true
                        // On the list also when the page was left meanwhile.
                        model.computers.added(made)
                        if (!attempts.gone) addedId = made.id
                    },
                    onFailure = {
                        step = PairStep.Choose
                        complaint = tr("Not paired. {0}", it.reason)
                    },
                )
            }
            return
        }
        // Not in the model's scope: once the server has added this device,
        // the tunnel is saved even if the page or the whole screen is gone.
        (model.there?.scope ?: Snake.scope).launch {
            model.pairAnswer(join.id, answer).fold(
                onSuccess = { made ->
                    done = true
                    model.addPaired(called, made) { id ->
                        if (id != null) {
                            if (!attempts.gone) addedId = id
                        } else {
                            done = false
                            step = PairStep.Choose
                            complaint = tr("Paired, but the tunnel could not be saved.")
                        }
                    }
                },
                onFailure = {
                    step = PairStep.Choose
                    complaint = tr("Not paired: {0}.", said(it.message ?: it.toString()))
                },
            )
        }
    }

    fun scan() {
        // Google code scanner: Google Play services does the camera work, so
        // the app asks for no camera permission.
        val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
        GmsBarcodeScanning.getClient(context, options).startScan()
            .addOnSuccessListener { code ->
                val target = code.rawValue?.let(::targetOf)
                if (target != null && target.startsWith(prefix)) {
                    connect(target)
                } else {
                    complaint = if (toManage) tr("That QR code is not the code of a computer waiting under Computers.") else tr("That QR code is not a snakey server's pairing code.")
                }
            }
            .addOnFailureListener { complaint = tr("Could not scan: {0}", it.message ?: it) }
    }

    LaunchedEffect(Unit) {
        look()
        // After a rotation the pairing carries on where it was.
        if (step is PairStep.Choose) connectAtOnce?.let { connect(it) }
    }
    // Left while the server waits for an answer: tell it no.
    DisposableEffect(Unit) {
        onDispose {
            onBusy(false)
            // A rotation: the same pairing shows again in a moment.
            if (activity?.isChangingConfigurations == true) return@onDispose
            attempts.gone = true
            val s = step
            if (!done && s is PairStep.Icons) refuse(s.join)
            // Coming back to pairing starts afresh; a late result writes
            // into the old states, which nothing shows any more.
            listOf("pair.step", "pair.entry", "pair.complaint", "pair.done", "pair.attempts", "pair.added").forEach(model.drafts::remove)
        }
    }

    // First, so that it is in sight.
    complaint?.let {
        Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(vertical = 8.dp))
    }
    when (val s = step) {
        PairStep.Choose -> {
            SectionTitle(if (toManage) tr("Computers waiting nearby") else tr("Servers waiting nearby"))
            if (nearby.isEmpty()) {
                if (looking) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 8.dp)) {
                        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(10.dp))
                        Text(if (model.there == null) tr("Looking on this network…") else tr("{0} looks on its network…", model.here.replaceFirstChar { it.uppercase() }), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                } else {
                    Note(tr("No {0} is waiting on {1}.", other, if (model.there == null) tr("this network") else tr("the network of {0}", model.here)))
                }
            }
            nearby.forEach { server ->
                ListItem(
                    headlineContent = { Text(server.name) },
                    supportingContent = { Text(server.addr, fontFamily = FontFamily.Monospace) },
                    trailingContent = {
                        TextButton(onClick = { connect(server.addr) }, enabled = namesOk) { Text(tr("Pair")) }
                    },
                )
            }
            OutlinedButton(onClick = { look() }, enabled = !looking) { Text(tr("Look again")) }
            Note(
                if (toManage) {
                    tr("On the computer, first open Computers in Snake, switch on that other devices may manage it and choose Pair a Device. On Linux: \"snake control on\", then \"snake control pair\".")
                } else {
                    tr("On the server, start pairing first: \"Pair a device\" on the router's snakey server, or \"snakey device pair\" on a computer.")
                },
            )

            SectionTitle(tr("Or scan its QR code"))
            FilledTonalButton(onClick = { scan() }, enabled = namesOk) { Text(tr("Scan the {0}'s QR code", other)) }

            SectionTitle(tr("Or enter its address"))
            OutlinedTextField(
                value = address,
                onValueChange = { address = it; complaint = null },
                label = { Text(tr("Address")) },
                placeholder = { Text(if (toManage) "192.168.1.20" else tr("example.com or 203.0.113.7")) },
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { targetOf(address)?.takeIf { namesOk }?.let(::connect) }),
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(8.dp))
            FilledTonalButton(onClick = { targetOf(address)?.let(::connect) }, enabled = targetOf(address) != null && namesOk) { Text(tr("Connect")) }
            Note(
                if (toManage) {
                    tr("The computer shows it under its QR code. Both must be on the same network.")
                } else {
                    tr("Away from the server's network: its public address or name. The server shows it under its QR code; a \"snakey-pair:\" line works too.")
                },
            )

            SectionTitle(tr("Names"))
            if (!toManage) OutlinedTextField(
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
            Note(tr("Snake makes a new key for {0}. The key stays there; the {1} gets only its public part, once the icons are right.", model.here, other))
        }
        is PairStep.Connecting -> {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 16.dp)) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Spacer(Modifier.width(12.dp))
                Text(tr("Connecting to {0}…", s.where))
            }
            Note(tr("The icons show up here in a moment."))
            // The join's late answer is told no (see attempts).
            TextButton(onClick = { attempts.current++; step = PairStep.Choose }) { Text(tr("Cancel")) }
        }
        is PairStep.Icons, is PairStep.Confirming -> {
            val join = if (s is PairStep.Icons) s.join else (s as PairStep.Confirming).join
            if (join.enter) {
                IconEntry(
                    prompt = tr("Tap the seven icons the {0} shows, in the same order. The same icon can come more than once.", other),
                    entry = entry,
                    action = tr("Pair"),
                    sent = if (s is PairStep.Confirming) tr("Pairing…") else null,
                    onChange = { change -> entry = change(entry) },
                ) { answer(join, PairAnswer.Icons(entry.numbers)) }
                return
            }
            SectionTitle(tr("Do these match the {0}'s icons?", other))
            Spacer(Modifier.height(8.dp))
            PairingIconGrid(join.icons)
            Spacer(Modifier.height(16.dp))
            if (s is PairStep.Confirming) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text(tr("They match here. Waiting for the {0}'s side…", other))
                }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = { answer(join, PairAnswer.Stop) }) { Text(tr("They differ")) }
                    Button(onClick = { answer(join, PairAnswer.Match) }) { Text(tr("They match")) }
                }
            }
            Note(tr("Compare all seven, in this order, with the {0}'s screen. If any differ, someone may be in between: tap \"They differ\" and nothing is shared.", other))
            Note(tr("One side runs an older version, so the icons are compared and not entered. If the {0} shows icons to enter, first choose there to compare them instead.", other))
        }
    }
}
