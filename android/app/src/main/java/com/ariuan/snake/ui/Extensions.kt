@file:OptIn(ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.Exchange
import com.ariuan.snake.ExtensionCode
import com.ariuan.snake.ExtensionGrant
import com.ariuan.snake.ExtensionInfo
import com.ariuan.snake.ExtensionLogLine
import com.ariuan.snake.ExtensionSave
import com.ariuan.snake.ExtensionStorage
import com.ariuan.snake.ExtensionTrial
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.Record
import com.ariuan.snake.ShownCode
import com.ariuan.snake.ShownLine
import com.ariuan.snake.controlsShown
import com.ariuan.snake.extension
import com.ariuan.snake.lineRange
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.policiesAsking
import com.ariuan.snake.readUpTo
import com.ariuan.snake.reason
import com.ariuan.snake.routerName
import com.ariuan.snake.said
import com.ariuan.snake.sentence
import com.ariuan.snake.tr
import com.ariuan.snake.withExtension
import com.ariuan.snake.withoutExtension
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/** Runs again every two seconds while the page can be seen. */
@Composable
private fun WhileShown(key: Any?, read: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(key, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                read()
                delay(2000)
            }
        }
    }
}

/** The extensions: what each does here, and a new one. */
@Composable
internal fun ExtensionsPage(model: AppModel, config: Config, snackbar: SnackbarHostState, open: (Editing) -> Unit, onDone: () -> Unit) {
    val work = model.extensions
    val list by work.list.collectAsStateWithLifecycle()
    val problem by work.problem.collectAsStateWithLifecycle()
    var refused by remember { mutableStateOf<String?>(null) }
    var logOf by rememberSaveable { mutableStateOf<String?>(null) }
    var storageOf by rememberSaveable { mutableStateOf<String?>(null) }
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    val watchable = knows(model, "extensions_watch")
    WhileShown(work) { work.read() }

    EditorPage(title = tr("Extensions"), snackbar = snackbar, canSave = false, onSave = null, onBack = onDone) {
        if (config.extensions.isEmpty()) {
            Note(tr("An extension is a small script in JavaScript that you write. A rule asks it whether a policy takes a connection, or lets it change the requests, answers and WebSocket messages of a site. It can also run by itself every few minutes."))
        }
        problem?.let { WarningLine(it) }
        refused?.let { WarningLine(it) }
        Group {
            config.extensions.forEachIndexed { i, x ->
                // Saved here, and not in the core yet: nothing is said of it.
                val info = list.firstOrNull { it.code == x.code && ExtensionCode.key(it.name) == ExtensionCode.key(x.name) }
                GroupItem(
                    index = i,
                    count = config.extensions.size,
                    title = x.name,
                    supporting = details(config, x, info),
                    // A router's is only looked at, once the core has it.
                    onClick = {
                        if (x.from == null) open(Editing.OfExtension(x.name)) else if (info != null) open(Editing.OfExtensionYes(x.name))
                    },
                    trailing = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (info?.allowed == false) TextButton(onClick = { open(Editing.OfExtensionYes(x.name)) }) { Text(tr("Allow…")) }
                            ExtensionMenu(
                                x.name,
                                info,
                                watchable,
                                onPermissions = { open(Editing.OfExtensionYes(x.name)) },
                                onStorage = { storageOf = x.name },
                                onLog = { logOf = x.name },
                                onStop = {
                                    refused = null
                                    model.scope.launch { refused = work.allow(x.name, null) }
                                },
                                onDelete = if (x.from == null) ({ deleting = x.name }) else null,
                            )
                        }
                    },
                )
            }
        }
        Note(tr("Use one with the rule extension:NAME in a policy, or with extension:example.com;run:NAME in its MITM tab. An extension has no access to files. What else it needs, such as a storage or the network, its code asks for, and you switch each on by itself. It runs only after you have allowed its code on this device, and again after each change."))
        Note(tr("In version 2 of the rules, write extension(\"NAME\") as a condition in a policy, or example.com -> run(\"NAME\") in its MITM tab."))
        FilledTonalButton(onClick = { open(Editing.OfExtension(null)) }, modifier = Modifier.padding(top = 12.dp)) { Text(tr("New extension")) }
    }

    logOf?.let { ExtensionLog(model, it) { logOf = null } }
    storageOf?.let { ExtensionStorages(model, it) { storageOf = null } }
    deleting?.let { name ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(tr("Delete the extension “{0}”?", name)) },
            text = config.policiesAsking(name).firstOrNull()?.let { p -> { Text(tr("The policy “{0}” asks it. Its rule then gets no answer.", p.name)) } },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null
                    model.save(model.config.value.withoutExtension(name))
                }) { Text(tr("Delete")) }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(tr("Cancel")) } },
        )
    }
}

private fun details(config: Config, x: ExtensionCode, info: ExtensionInfo?): String {
    val users = config.policiesAsking(x.name)
    val state = when {
        info == null -> null
        !info.allowed -> if (info.changed) tr("Does not run: its code changed since you allowed it") else tr("Does not run: you have not allowed it here yet")
        info.paused -> tr("Paused: it failed several times")
        info.watch -> tr("Only watches: its log says what it would do")
        else -> tr("Allowed")
    }
    val used = when (users.size) {
        0 -> tr("no policy uses it")
        1 -> tr("used by “{0}”", users[0].name)
        else -> tr("used by {0} policies", users.size)
    }
    val why = info?.takeIf { it.allowed && it.problem.isNotEmpty() }?.let { sentence(it.problem.controlsShown()) }
    val closed = info?.takeIf { it.closed }?.let { tr("It could know more by now than you were told, so it reaches no site and changes no page. Look at its permissions again.") }
    val from = x.from?.let { tr("From the router \u201c{0}\u201d: it can be changed on the router only.", config.routerName(it)) }
    return listOfNotNull(from, listOfNotNull(state, used).joinToString(" · "), closed, why).joinToString("\n")
}

@Composable
private fun ExtensionMenu(name: String, info: ExtensionInfo?, watchable: Boolean, onPermissions: () -> Unit, onStorage: () -> Unit, onLog: () -> Unit, onStop: () -> Unit, onDelete: (() -> Unit)?) {
    var open by remember { mutableStateOf(false) }

    @Composable
    fun item(text: String, action: () -> Unit) = DropdownMenuItem(text = { Text(text) }, onClick = {
        open = false
        action()
    })
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("More for {0}", name)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (info?.allowed == true && (watchable || info.hasSwitches)) item(tr("Permissions…"), onPermissions)
            if (info?.hasStorage == true) item(tr("Storage…"), onStorage)
            item(tr("Log"), onLog)
            if (info?.allowed == true) item(tr("Do not allow any more"), onStop)
            onDelete?.let { item(tr("Delete"), it) }
        }
    }
}

/** Lines of code or of a message. Nothing is cut: long ones go on below. */
private fun LazyListScope.shownLines(lines: List<ShownLine>) = items(lines) { l ->
    val scheme = MaterialTheme.colorScheme
    val back = when {
        l.kind == "+" -> Color(0xFF2E9E4F).copy(alpha = 0.18f)
        l.kind == "-" -> scheme.error.copy(alpha = 0.18f)
        l.odd -> Color(0xFFE08A00).copy(alpha = 0.22f)
        else -> Color.Transparent
    }
    val style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
    Row(Modifier.fillMaxWidth().background(back), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            if (l.number > 0) l.number.toString() else "",
            style = style,
            color = scheme.onSurfaceVariant,
            textAlign = TextAlign.End,
            modifier = Modifier.widthIn(min = 34.dp).clearAndSetSemantics {},
        )
        val kind = if (l.kind == "+") tr("New line") else if (l.kind == "-") tr("Removed line") else ""
        Text(l.kind.ifEmpty { " " }, style = style, modifier = Modifier.semantics { if (kind.isNotEmpty()) contentDescription = kind })
        Text(l.text, style = style, modifier = Modifier.weight(1f))
    }
}

/** Asks whether an extension may run on this phone, or only shows its code. */
@Composable
internal fun ExtensionQuestion(model: AppModel, name: String, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val work = model.extensions
    val gone = remember { AtomicBoolean() }
    DisposableEffect(gone) { onDispose { gone.set(true) } }
    var shown by remember { mutableStateOf<ShownCode?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var refusal by remember { mutableStateOf<String?>(null) }
    var onlyChanges by remember { mutableStateOf(false) }
    // It may run already: there is nothing to ask unless it changes.
    val before = remember { work.list.value.firstOrNull { ExtensionCode.key(it.name) == ExtensionCode.key(name) } }
    val allowed = before?.allowed == true
    val asks = !allowed || shown?.changed == true
    var asking by remember { mutableStateOf(false) }
    // The doors that are switched on.
    var open by remember { mutableStateOf(emptySet<String>()) }
    val watchable = knows(model, "extensions_watch")
    // It is to change nothing. null: as the core has it. What the person chose
    // outlives a refusal and a turn of the phone, or the next tap would allow more.
    var watch by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val watches = watchable && (watch ?: shown?.watch ?: false)
    // Counts the readings: the code can change while it is looked at.
    var turn by remember { mutableIntStateOf(0) }
    LaunchedEffect(turn) {
        outcomeOf {
            val s = work.code(name)
            shown = s
            open = s.wishes.filter { it.open }.mapTo(HashSet()) { it.door }
            work.check(s.code).error?.let { problem = tr("The code does not run yet. {0}", it) }
        }.onFailure { problem = it.reason }
    }
    val lines = remember(shown, onlyChanges) {
        val only = onlyChanges && shown?.changed == true
        ShownLine.pieces(shown?.lines.orEmpty().filter { !only || it.kind.isNotEmpty() })
    }

    RowsPage(
        title = if (asks) tr("Allow “{0}”?", name) else name,
        snackbar = snackbar,
        onBack = onDone,
        actions = {
            if (asks || watchable || shown?.hasSwitches == true) TextButton(
                enabled = shown != null && !asking,
                onClick = {
                    val s = shown ?: return@TextButton
                    val grant = ExtensionGrant(s.wishes.map { it.door }.filter { it in open }, s.knows, watches)
                    asking = true
                    // The model's: the answer counts also when this page is left.
                    model.scope.launch {
                        val why = work.allow(name, s.code, grant)
                        if (gone.get()) {
                            if (why != null) model.extensionRefused(name, why)
                            return@launch
                        }
                        if (why == null) return@launch onDone()
                        // The code may be another one now. It is read again
                        // from its top, where the reason is too.
                        shown = null
                        problem = null
                        onlyChanges = false
                        refusal = why
                        asking = false
                        turn++
                    }
                },
            ) { Text(if (asks) tr("Allow") else tr("Save")) }
        },
    ) {
        item {
            Column(Modifier.padding(bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                refusal?.let { WarningLine(it) }
                val s = shown
                if (s != null) {
                    Text(
                        if (!asks) tr("You have allowed this code on this device.")
                        else if (s.changed) tr("Its code changed since you allowed it on this device. Read what is new before you allow it again.")
                        else tr("Read the code before you allow it. It runs on this device only, and Snake asks again when the code changes."),
                    )
                    // Always all that it may see: which functions the code has is
                    // known only from running it, and it can have others the next time.
                    listOf(
                        tr("It learns the site, address and app of each connection that a rule asks it about."),
                        tr("It can read and change all of the requests, answers and WebSocket messages that a MITM rule gives it, also passwords and what keeps you logged in."),
                        if (s.hasSwitches) tr("It has no access to files, nor to anything it does not ask for here.") else tr("It has no access to files or the network."),
                    ).forEach { Text("• $it", style = MaterialTheme.typography.bodyMedium) }
                    if (watchable) {
                        Row(
                            Modifier.fillMaxWidth().toggleable(value = watches, enabled = !asking, role = Role.Switch) { watch = it },
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(tr("Only watch: it runs, but changes nothing. Its log says what it would have done."), Modifier.weight(1f))
                            Switch(checked = watches, onCheckedChange = null, enabled = !asking)
                        }
                    }
                    if (s.hasSwitches) Wishes(s, open, enabled = !asking) { door, on -> open = if (on) open + door else open - door }
                    if (!asks && before?.closed == true) Text(tr("It is closed off for now, as it could know more than you were told. Save to allow it with what is listed here."), style = MaterialTheme.typography.titleSmall)
                    if (s.odd) WarningLine(tr("The code has characters that cannot be seen, or that change how others look. They are written as \\u{…} below. Allow it only if you know why they are there."))
                    if (s.changed) {
                        Row(
                            Modifier.fillMaxWidth().toggleable(value = onlyChanges, role = Role.Switch) { onlyChanges = it },
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(tr("Show only what changed"), Modifier.weight(1f))
                            Switch(checked = onlyChanges, onCheckedChange = null)
                        }
                    }
                } else if (problem == null) {
                    Waiting(tr("Reading the code…"))
                }
                problem?.let { WarningLine(it) }
            }
        }
        shownLines(lines)
    }
}

/** What the code asks for, off unless it was on before, and what could go out through it. */
@Composable
private fun Wishes(s: ShownCode, open: Set<String>, enabled: Boolean, onChange: (door: String, on: Boolean) -> Unit) {
    Text(tr("It also asks for this. It runs without it too, so switch on only what you want:"), style = MaterialTheme.typography.titleSmall)
    for (w in s.wishes) {
        val text = said(w.text).controlsShown()
        if (!w.hasSwitch) {
            Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
            continue
        }
        Row(
            Modifier.fillMaxWidth().toggleable(value = w.door in open, enabled = enabled, role = Role.Switch) { onChange(w.door, it) },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text, Modifier.weight(1f))
            Switch(checked = w.door in open, onCheckedChange = null, enabled = enabled)
        }
    }
    if (s.say.isNotEmpty()) {
        WarningLine(s.warning)
        s.say.forEach { Text("• " + said(it).controlsShown(), style = MaterialTheme.typography.bodyMedium) }
    }
}

/** What an extension stored, its own and what it shares. */
@Composable
private fun ExtensionStorages(model: AppModel, name: String, onClose: () -> Unit) {
    val work = model.extensions
    val gone = remember(name) { AtomicBoolean(false) }
    DisposableEffect(name) { onDispose { gone.set(true) } }
    var all by remember(name) { mutableStateOf<List<ExtensionStorage>?>(null) }
    // As they were before they were emptied, until that is done.
    val before = remember(name) { HashMap<String, ExtensionStorage>() }
    var turn by remember(name) { mutableIntStateOf(0) }
    var problem by remember(name) { mutableStateOf<String?>(null) }
    var emptying by remember(name) { mutableStateOf<ExtensionStorage?>(null) }
    LaunchedEffect(name) { outcomeOf { work.storage(name) }.onSuccess { if (turn == 0) all = it }.onFailure { problem = it.reason } }

    fun put(s: ExtensionStorage) {
        all = all?.map { if (it.area == s.area) s else it }
    }

    // Shown at once; one that the core did not empty comes back.
    fun empty(s: ExtensionStorage) {
        val mine = ++turn
        problem = null
        before.putIfAbsent(s.area, s)
        put(s.emptied())
        // The model's: it goes on when this is closed.
        model.scope.launch {
            outcomeOf { work.empty(name, s.area) }.onSuccess { now ->
                before.remove(s.area)
                // What is still being emptied may not be in this answer.
                if (mine == turn) all = now.map { if (it.area in before) it.emptied() else it }
            }.onFailure {
                before.remove(s.area)?.let(::put)
                if (gone.get()) model.storageKept(name, it.reason)
                problem = it.reason
            }
        }
    }

    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Storage of “{0}”", name)) },
        text = {
            LazyColumn(Modifier.heightIn(max = 460.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                problem?.let { item { WarningLine(it) } }
                if (all == null && problem == null) item { Waiting(tr("Reading…")) }
                for (s in all.orEmpty()) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(s.title, style = MaterialTheme.typography.titleSmall)
                                Text(s.detail, style = MaterialTheme.typography.bodySmall)
                            }
                            TextButton(enabled = s.count > 0 || s.holds.isNotEmpty(), onClick = { emptying = s }) { Text(tr("Empty")) }
                        }
                    }
                    if (s.holds.isNotEmpty()) item { Text((listOf(tr("It can hold:")) + s.holds.map { "• " + said(it).controlsShown() }).joinToString("\n")) }
                    items(s.values) { v ->
                        Text(
                            v.name.controlsShown() + "\n" + v.value.controlsShown() + if (v.cut) "…" else "",
                            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        )
                    }
                    if (s.count > s.values.size) item { Text(tr("Only the first {0} are shown.", s.values.size), style = MaterialTheme.typography.bodySmall) }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Done")) } },
    )
    emptying?.let { s ->
        AlertDialog(
            onDismissRequest = { emptying = null },
            title = { Text(tr("Delete everything in this storage?")) },
            text = { Text(s.title) },
            confirmButton = {
                TextButton(onClick = {
                    emptying = null
                    empty(s)
                }) { Text(tr("Empty")) }
            },
            dismissButton = { TextButton(onClick = { emptying = null }) { Text(tr("Cancel")) } },
        )
    }
}

/** What a script wrote, and why answers of it are missing. */
@Composable
private fun ExtensionLog(model: AppModel, name: String, onClose: () -> Unit) {
    val work = model.extensions
    val scope = rememberCoroutineScope()
    var lines by remember(name) { mutableStateOf<List<ExtensionLogLine>?>(null) }
    var problem by remember(name) { mutableStateOf<String?>(null) }
    // Counts the clearings: an answer from before one is old.
    var turn by remember(name) { mutableIntStateOf(0) }
    WhileShown(name) {
        val mine = turn
        outcomeOf { work.log(name) }.onSuccess {
            if (mine == turn) {
                lines = it
                problem = null
            }
        }.onFailure { if (mine == turn) problem = it.reason }
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Log of “{0}”", name)) },
        text = {
            LazyColumn(Modifier.heightIn(max = 420.dp)) {
                problem?.let { item { WarningLine(it) } }
                if (lines?.isEmpty() == true) item { Text(tr("Nothing yet. A script writes here with log(\"text\"). What it writes is not saved.")) }
                items(lines.orEmpty().asReversed()) { l ->
                    Text(
                        listOfNotNull(l.time?.clock(), (if (l.problem) sentence(l.text) else if (l.would) said(l.text) else l.text).controlsShown()).joinToString("  "),
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        color = if (l.problem) MaterialTheme.colorScheme.error else Color.Unspecified,
                        modifier = Modifier.padding(vertical = 2.dp),
                    )
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Done")) } },
        dismissButton = {
            TextButton(
                enabled = lines?.isNotEmpty() == true,
                onClick = {
                    val was = lines
                    lines = emptyList()
                    turn++
                    scope.launch {
                        outcomeOf { work.clearLog(name) }.onFailure {
                            lines = was
                            problem = it.reason
                        }
                        turn++
                    }
                },
            ) { Text(tr("Clear")) }
        },
    )
}

/** More characters than this are not put in a text box: it would hold up the page at each key. */
private const val EDIT_MOST = 60_000
private const val EDIT_MOST_LINES = 2_000

private fun tooLongToEdit(code: String) = code.length > EDIT_MOST || code.count { it == '\n' } > EDIT_MOST_LINES

/** Marks the line of an error. */
private class BadLine(private val line: Int, private val color: Color) : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val at = lineRange(text.text, line) ?: return TransformedText(text, OffsetMapping.Identity)
        val marked = AnnotatedString.Builder(text).apply { addStyle(SpanStyle(background = color), at.first, at.last + 1) }.toAnnotatedString()
        return TransformedText(marked, OffsetMapping.Identity)
    }

    override fun equals(other: Any?) = other is BadLine && other.line == line && other.color == color
    override fun hashCode() = 31 * line + color.hashCode()
}

/** The name and code of an extension. name null: a new one. */
@Composable
internal fun ExtensionEditor(model: AppModel, config: Config, name: String?, snackbar: SnackbarHostState, startTrying: Boolean, onDone: () -> Unit) {
    val original = name?.let { config.extension(it) }
    val base = rememberDraft(model.drafts, "extension.base") { original }
    var draft by rememberDraft(model.drafts, "extension") { original ?: ExtensionCode("", ExtensionCode.START) }
    var checked by remember { mutableStateOf<ExtensionTrial?>(null) }
    var checkProblem by remember { mutableStateOf<String?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    var trying by rememberSaveable { mutableStateOf(startTrying) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    // Once nothing was typed for a moment.
    LaunchedEffect(draft.code) {
        if (checked != null || checkProblem != null) delay(600)
        outcomeOf { model.extensions.check(draft.code) }.onSuccess {
            checked = it
            checkProblem = null
        }.onFailure {
            checked = null
            checkProblem = it.reason
        }
    }

    if (trying) {
        ExtensionTry(model, draft.code, checked?.functions.orEmpty(), snackbar) { trying = false }
        return
    }

    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            complaint = null
            outcomeOf { withContext(Dispatchers.IO) { codeOf(context, uri) } }.onSuccess { (file, code) ->
                draft = draft.copy(name = draft.name.ifEmpty { ExtensionCode.nameOf(file) }, code = code)
            }.onFailure { complaint = it.reason }
        }
    }
    val save: () -> Unit = save@{
        val c = model.config.value
        val has = base.value?.let { c.extension(it.name) }
        if (!model.unchanged(base, has)) return@save
        when (val new = c.withExtension(draft, has?.name)) {
            is ExtensionSave.Refused -> complaint = new.why
            is ExtensionSave.Changed -> {
                // Shown at once; a refusal undoes it with a message (AppModel.save).
                model.save(new.config, edit = Editing.OfExtension(has?.name))
                onDone()
            }
        }
    }

    EditorPage(
        title = if (name == null) tr("New extension") else tr("Extension"),
        snackbar = snackbar,
        canSave = draft.name.isNotBlank(),
        onSave = save,
        onBack = leaving(model.drafts, "extension", { listOf(draft) }, onDone),
    ) {
        complaint?.let { WarningLine(it) }
        OutlinedTextField(
            value = draft.name,
            onValueChange = { draft = draft.copy(name = it) },
            label = { Text(tr("Name")) },
            placeholder = { Text("work-hours") },
            singleLine = true,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
            modifier = Modifier.fillMaxWidth(),
        )
        val starts = listOfNotNull(
            ExtensionCode.START to tr("Choosing connections"),
            ExtensionCode.START_MESSAGES to tr("Changing requests and answers"),
            (ExtensionCode.START_SOCKET to tr("Changing the messages of a WebSocket")).takeIf { knows(model, "extensions_websocket") },
            (ExtensionCode.START_TIMER to tr("Running every few minutes")).takeIf { knows(model, "extensions_timer") },
        )
        if (name == null && (draft.code.isEmpty() || starts.any { it.first == draft.code })) {
            SectionTitle(tr("Begin with"))
            Choice(
                starts,
                draft.code,
            ) { draft = draft.copy(code = it) }
        }
        if (remember(draft.code) { tooLongToEdit(draft.code) }) {
            Note(tr("The code is too long to edit here. Open a file to replace it."))
        } else {
            val error = checked?.errorLine ?: 0
            val mark = MaterialTheme.colorScheme.errorContainer
            OutlinedTextField(
                value = draft.code,
                onValueChange = {
                    // The box would go away with what was typed.
                    if (tooLongToEdit(it)) complaint = tr("This is too long to edit here. Open it as a file.") else draft = draft.copy(code = it)
                },
                label = { Text(tr("The code")) },
                isError = error > 0,
                minLines = 10,
                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                // Ascii: a keyboard then offers no words and changes no quotes.
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii),
                visualTransformation = remember(error, mark) { if (error > 0) BadLine(error, mark) else VisualTransformation.None },
                // A limit: a layout as high as thousands of lines cannot be made.
                modifier = Modifier.fillMaxWidth().padding(top = 12.dp).heightIn(max = 480.dp),
            )
        }
        CheckResult(checked, checkProblem)
        FlowRow(modifier = Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = { trying = true }, enabled = checked?.canTry == true) { Text(tr("Try it")) }
            OutlinedButton(onClick = {
                try {
                    pick.launch(arrayOf("*/*"))
                } catch (e: ActivityNotFoundException) {
                    complaint = tr("This device has no app that picks files.")
                }
            }) { Text(tr("Open a file")) }
        }
        Note(tr("“Try it” asks the code about a connection or request that was there. That changes no real traffic."))
    }
}

@Composable
private fun CheckResult(checked: ExtensionTrial?, problem: String?) {
    val functions = checked?.functions
    when {
        checked?.error != null -> WarningLine(checked.error)
        functions?.isEmpty() == true -> WarningLine(tr("The code runs, but it has none of the functions that Snake calls."))
        functions != null -> Note(tr("The code runs. It has: {0}.", functions.joinToString(", ")))
        problem != null -> WarningLine(problem)
        else -> Note(tr("Checking the code…"))
    }
}

/** The name and text of a file. */
private fun codeOf(context: Context, uri: Uri): Pair<String, String> {
    val input = context.contentResolver.openInputStream(uri) ?: throw Exception(tr("the file cannot be opened"))
    // One byte more than is taken says that it is too long.
    val bytes = input.use { it.readUpTo(ExtensionCode.MOST + 1) }
    if (bytes.size > ExtensionCode.MOST) throw Exception(tr("The file is too long: 256 KB are the most."))
    val text = try {
        Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
    } catch (e: java.nio.charset.CharacterCodingException) {
        throw Exception(tr("The file is not text."))
    }
    return fileName(context, uri) to text
}

/** What code is asked about: a question for the core, and whether it is a request or an answer. */
private class Sample(val question: JSONObject, val message: Boolean)

/** Asks code about a connection or request that the person picks. */
@Composable
private fun ExtensionTry(model: AppModel, code: String, functions: List<String>, snackbar: SnackbarHostState, onBack: () -> Unit) {
    val records by model.records.collectAsStateWithLifecycle()
    val activityProblem by model.activityProblem.collectAsStateWithLifecycle()
    var requests by remember { mutableStateOf<List<Exchange>>(emptyList()) }
    var read by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var picked by rememberDraft<Sample?>(model.drafts, "extension.sample") { null }
    val connections = "connection" in functions
    val messages = "request" in functions || "answer" in functions
    LaunchedEffect(connections, messages) {
        outcomeOf {
            if (connections) model.readActivity()
            if (messages) {
                // quiet: only an older helper reads it.
                // A newer one notes the requests while they are asked for.
                requests = withContext(Dispatchers.Default) {
                    LiveTraffic.parse(model.mitm("GET", "/live?quiet=1&after=0")).events.filter { it.hasContent && !it.webSocket }.sortedByDescending { it.id }.take(50)
                }
            }
            read = connections || messages
        }.onFailure { problem = it.reason }
    }
    picked?.let {
        TrialResult(model, it, snackbar) { picked = null }
        return
    }
    // As they were when the page opened: rows do not move under a finger.
    val shown = remember(read) { records.take(50) }

    RowsPage(title = tr("Try it"), snackbar = snackbar, onBack = onBack) {
        (problem ?: activityProblem.takeIf { connections })?.let { item { WarningLine(it) } }
        if (connections) {
            item { SectionTitle(tr("Connections")) }
            if (read && shown.isEmpty()) item { Note(tr("No connections yet. Open a site, then come back.")) }
            items(shown) { r -> ConnectionRow(model, r) { picked = Sample(ExtensionTrial.question(code, r), false) } }
        }
        if (messages) {
            item { SectionTitle(tr("Requests")) }
            if (read && requests.isEmpty()) {
                item { Note(tr("No requests are kept. Switch on Live traffic on the Activity page and open an intercepted site, then come back.")) }
            }
            items(requests) { e ->
                val request = { picked = Sample(ExtensionTrial.question(code, e.id, answer = false), true) }
                val answer = { picked = Sample(ExtensionTrial.question(code, e.id, answer = true), true) }
                val answered = "answer" in functions && e.status > 0
                Column {
                    RequestRow(e, model, onClick = if ("request" in functions) request else if (answered) answer else ({}))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(start = 56.dp)) {
                        if ("request" in functions) TextButton(onClick = request) { Text(tr("Try the request")) }
                        if (answered) TextButton(onClick = answer) { Text(tr("Try the answer")) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ConnectionRow(model: AppModel, r: Record, onClick: () -> Unit) {
    Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 8.dp)) {
        Text(r.name.ifEmpty { r.reverseName }.ifEmpty { r.dst }, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(
            listOf(if (r.lookup) tr("Name lookup") else r.dst, model.label(r)).joinToString(" · "),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun TrialResult(model: AppModel, sample: Sample, snackbar: SnackbarHostState, onBack: () -> Unit) {
    var trial by remember(sample) { mutableStateOf<ExtensionTrial?>(null) }
    var problem by remember(sample) { mutableStateOf<String?>(null) }
    LaunchedEffect(sample) {
        outcomeOf { model.extensions.trial(sample.question) }.onSuccess { trial = it }.onFailure { problem = it.reason }
    }
    val lines = remember(trial) { ShownLine.pieces(trial?.lines.orEmpty()) }
    RowsPage(title = tr("Try it"), snackbar = snackbar, onBack = onBack) {
        item {
            Column(Modifier.padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val t = trial
                if (t != null) {
                    t.error?.let { WarningLine(it) }
                    t.outcome?.let { Text(it, style = MaterialTheme.typography.titleMedium) }
                    t.bodyNote?.let { Note(it) }
                    if (t.edited) Note(tr("Snake had already changed this message before it was kept, maybe with this extension."))
                    if (t.log.isNotEmpty()) {
                        SectionTitle(tr("Log"))
                        t.log.forEach { Text(it.controlsShown(), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)) }
                    }
                    SectionTitle(if (!sample.message) tr("What it was told") else if (t.reply) tr("Its answer") else tr("The message"))
                } else {
                    problem?.let { WarningLine(it) } ?: Waiting(tr("Asking the code…"))
                }
            }
        }
        shownLines(lines)
    }
}
