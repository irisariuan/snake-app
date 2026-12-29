package com.ariuan.snake.ui

import android.app.Activity
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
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
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.PairAnswer
import com.ariuan.snake.PairEntry
import com.ariuan.snake.PairJoin
import com.ariuan.snake.PairPick
import com.ariuan.snake.PairServer
import com.ariuan.snake.SNAKEY_PAIR_PREFIX
import com.ariuan.snake.SNAKE_CONTROL_PREFIX
import com.ariuan.snake.Snake
import com.ariuan.snake.TYPE_SNAKEY
import com.ariuan.snake.mark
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
// waits for a device and enter the 5 icons on its screen, each in its colour.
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

/**
 * Icons that belong together, as every screen that offers them shows them
 * (snakey-protocol pair.IconGroups; nothing on the wire depends on it).
 */
class PairingGroup(val name: String, val icons: List<Int>) {
    companion object {
        val all = listOf(
            PairingGroup(mark("Snakes and Faces"), listOf(0, 1, 2, 3, 4, 7, 60, 63)),
            PairingGroup(mark("Tunnels"), listOf(10, 11, 12, 13, 5, 14, 15, 39)),
            PairingGroup(mark("Network"), listOf(16, 17, 9, 20, 22, 23, 21, 24)),
            PairingGroup(mark("Security"), listOf(6, 27, 28, 25, 26, 8, 29, 61)),
            PairingGroup(mark("Devices"), listOf(30, 31, 34, 33, 35, 36, 32, 37)),
            PairingGroup(mark("Travel"), listOf(38, 40, 41, 42, 43, 44, 45, 53)),
            PairingGroup(mark("Status"), listOf(46, 50, 52, 47, 19, 48, 49, 51)),
            PairingGroup(mark("Things"), listOf(56, 57, 55, 58, 59, 18, 54, 62)),
        )

        fun of(icon: Int): PairingGroup? = all.firstOrNull { icon in it.icons }
    }
}

/**
 * A colour of the icons to enter: of the tile, and of what is drawn on it.
 * mark: a shape of its own, for people who cannot tell the colours apart;
 * its name is the colour's, for screen readers, and like the icons' names
 * always in English, as two devices may show different languages.
 */
class PairColor(name: String, val tile: Color, val ink: Color, path: String) {
    val mark = PairingIcon(name, listOf(PairShape(PairPaint.NON_ZERO, 0f, path)))
}

/** By the number the handshake uses (snakey-protocol pair.ColorNames): never change the order. */
val PAIR_COLORS = listOf(
    PairColor("Red", Color(0xFFD63A3A), Color.White, "M29.44 16C29.44 23.422 23.422 29.44 16 29.44C8.578 29.44 2.56 23.422 2.56 16C2.56 8.578 8.578 2.56 16 2.56C23.422 2.56 29.44 8.578 29.44 16Z"),
    PairColor("Yellow", Color(0xFFF2BD1D), Color(0xFF2A2200), "M16 2.56L30.72 28.8L1.28 28.8Z"),
    PairColor("Green", Color(0xFF1C8A50), Color.White, "M3.2 3.2L28.8 3.2L28.8 28.8L3.2 28.8Z"),
    PairColor("Blue", Color(0xFF2A74DC), Color.White, "M16 0L32 16L16 32L0 16Z"),
    PairColor("Purple", Color(0xFF9250CF), Color.White, "M10.88 0L21.12 0L21.12 10.88L32 10.88L32 21.12L21.12 21.12L21.12 32L10.88 32L10.88 21.12L0 21.12L0 10.88L10.88 10.88Z"),
)

/** "Red Key", for screen readers. */
internal val PairPick.label: String
    get() = listOfNotNull(color?.let(PAIR_COLORS::getOrNull)?.mark?.name, PairingIcon.number(n)?.name).joinToString(" ")

/** An icon on its tile, as wide as there is room: in its colour, with that colour's mark in the corner, or without a colour. */
@Composable
private fun PairingTile(n: Int, color: Int?, modifier: Modifier = Modifier) {
    val paint = color?.let(PAIR_COLORS::getOrNull)
    val ink = paint?.ink ?: MaterialTheme.colorScheme.onSurface
    Box(modifier.aspectRatio(1f).background(paint?.tile ?: MaterialTheme.colorScheme.surfaceVariant, RoundedCornerShape(20))) {
        val place = if (paint == null) Alignment.Center else BiasAlignment(-0.53f, -0.65f)
        val icon = PairingIcon.number(n)
        if (icon != null) {
            Icon(icon.vector, contentDescription = null, tint = ink, modifier = Modifier.fillMaxSize(if (paint == null) 0.72f else 0.66f).align(place))
        } else {
            Text("?", color = ink, modifier = Modifier.align(place))
        }
        if (paint != null) Icon(paint.mark.vector, contentDescription = null, tint = ink, modifier = Modifier.fillMaxSize(0.24f).align(BiasAlignment(0.82f, 0.82f)))
    }
}

/**
 * Icons to look at, in one row, so that their order is clear: to enter on
 * another device, or to compare. finding: shows the group that each is
 * found in there. Icons to compare have no colour and show
 * their names: snakey's command line writes only the names of those.
 */
@Composable
fun PairingIconRow(icons: List<PairJoin.Icon>, finding: Boolean = false) {
    val below = icons.map { icon ->
        if (finding) PairingGroup.of(icon.n)?.let { tr(it.name) } else icon.name.takeIf { icon.color == null }
    }
    val label = icons.withIndex().joinToString("; ") { (i, icon) -> if (finding) listOfNotNull(icon.name, below[i]).joinToString(", ") else icon.name }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clearAndSetSemantics { contentDescription = label },
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
    ) {
        icons.forEachIndexed { i, icon ->
            Column(Modifier.weight(1f, fill = false).widthIn(max = 72.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                PairingTile(icon.n, icon.color)
                below[i]?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
    }
}

/**
 * Takes the icons the other side shows (entry.count of them): the ones
 * tapped so far, and below them the colours, if they have any, and all 64
 * icons in their groups to tap, which scroll by themselves so that the
 * others stay in sight. action: the text of the button that
 * sends them. sent: what to say while the other side answers, or null.
 * onChange gets the change and not its result, so that of two quick taps
 * none is lost. around: the height, in dp, of what is on the screen
 * beside the 64 icons.
 */
@Composable
internal fun IconEntry(prompt: String, entry: PairEntry, action: String, sent: String?, onChange: ((PairEntry) -> PairEntry) -> Unit, around: Int = 420, onSend: () -> Unit) {
    Note(prompt)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp)
            .clearAndSetSemantics {
                contentDescription = tr("Entered {0} of {1}", entry.picks.size, entry.count) + ": " + entry.picks.joinToString(", ") { it.label }
                liveRegion = LiveRegionMode.Polite
            },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        repeat(entry.count) { i ->
            val slot = Modifier.weight(1f, fill = false).widthIn(max = 48.dp).fillMaxWidth()
            val pick = entry.picks.getOrNull(i)
            if (pick != null) {
                PairingTile(pick.n, pick.color, slot)
            } else {
                val next = i == entry.picks.size
                Box(slot.aspectRatio(1f).border(if (next) 2.dp else 1.dp, if (next) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(20)))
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
            OutlinedButton(onClick = { onChange { it.undo() } }, enabled = entry.picks.isNotEmpty()) { Text(tr("Undo")) }
            Button(onClick = onSend, enabled = entry.isFull) { Text(action) }
        }
    }
    val open = sent == null && !entry.isFull
    if (entry.color != null) {
        Row(Modifier.padding(top = 8.dp).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            PAIR_COLORS.forEachIndexed { c, color ->
                val chosen = entry.color == c
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .selectable(selected = chosen, enabled = open, role = Role.RadioButton) { onChange { it.copy(color = c) } }
                        .semantics { contentDescription = color.mark.name }
                        .border(2.5.dp, if (chosen) MaterialTheme.colorScheme.onSurface else Color.Transparent, CircleShape)
                        .padding(5.dp)
                        .background(color.tile, CircleShape),
                ) { Icon(color.mark.vector, contentDescription = null, tint = color.ink, modifier = Modifier.size(15.dp)) }
            }
        }
    }
    Spacer(Modifier.height(8.dp))
    LazyVerticalGrid(
        columns = GridCells.Adaptive(290.dp),
        horizontalArrangement = Arrangement.spacedBy(24.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        // What the rest of the page leaves; on a low screen the page scrolls too.
        modifier = Modifier
            .fillMaxWidth()
            .height((LocalConfiguration.current.screenHeightDp - around).coerceAtLeast(200).dp)
            .alpha(if (open) 1f else 0.5f),
    ) {
        items(PairingGroup.all) { group ->
            Column {
                Text(tr(group.name), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(Modifier.padding(top = 4.dp).widthIn(max = 420.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    group.icons.forEach { n ->
                        PairingTile(
                            n,
                            entry.color,
                            Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(20))
                                .clickable(enabled = open, role = Role.Button) { onChange { it.add(n) } }
                                .semantics { contentDescription = PairPick(n, entry.color).label },
                        )
                    }
                }
            }
        }
    }
}

/**
 * Reads a QR code with the camera. Google code scanner: Google Play services
 * does the camera work, so the app asks for no camera permission.
 */
internal fun scanQr(context: Context, onFailed: (String) -> Unit, onCode: (String?) -> Unit) {
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
    GmsBarcodeScanning.getClient(context, options).startScan()
        .addOnSuccessListener { onCode(it.rawValue) }
        .addOnFailureListener { onFailed(tr("Could not scan: {0}", it.message ?: it)) }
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
    var entry by rememberDraft(model.drafts, "pair.entry") { PairEntry.ofServer() }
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
                        entry = PairEntry.ofServer()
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

    fun scan() = scanQr(context, onFailed = { complaint = it }) { text ->
        val target = text?.let(::targetOf)
        if (target != null && target.startsWith(prefix)) {
            connect(target)
        } else {
            complaint = if (toManage) tr("That QR code is not the code of a device that waits to be managed.") else tr("That QR code is not a Snakey server's pairing code.")
        }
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
                    tr("On the other device, first open Devices in Snake (Computers in an older one), switch on that other devices may manage it, and pair a device there. A router does this on its Snake page. On Linux: “snake control on”, then “snake control pair”.")
                } else {
                    tr("On the server, start pairing first: \"Pair a device\" on the router's Snakey server, or \"snakey device pair\" on a computer.")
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
                    prompt = tr("Enter the five icons the {0} shows, in the same order: first the color, then the icon. The same icon can come more than once.", other),
                    entry = entry,
                    action = tr("Pair"),
                    sent = if (s is PairStep.Confirming) tr("Pairing…") else null,
                    onChange = { change -> entry = change(entry) },
                ) { answer(join, PairAnswer.Entered(entry.picks)) }
                return
            }
            SectionTitle(tr("Do these match the {0}'s icons?", other))
            Spacer(Modifier.height(8.dp))
            PairingIconRow(join.icons)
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
            Note(tr("One side has an older version, or the connection was cut once, so the icons are compared and not entered. If the {0} shows icons to enter, first choose there to compare them instead.", other))
        }
    }
}
