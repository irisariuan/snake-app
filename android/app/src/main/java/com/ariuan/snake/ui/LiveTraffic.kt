package com.ariuan.snake.ui

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Exchange
import com.ariuan.snake.FEATURE_TRY
import com.ariuan.snake.SocketMessage
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.bytesText
import com.ariuan.snake.controlsShown
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.sentence
import com.ariuan.snake.tr
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/** The requests in intercepted connections, for the Activity page. They are read while it is open. Main thread only. */
internal class LiveState(private val model: AppModel) {
    var live by mutableStateOf(LiveTraffic())
        private set
    var problem by mutableStateOf<String?>(null)
        private set

    /** What the person chose and the core has not answered yet. */
    private var wanted by mutableStateOf<Boolean?>(null)
    private var sending = false

    /** Counts what the person did: an answer asked for before is dropped. */
    private var turn = 0

    /** A choice of [hold] is on its way: what is read meanwhile may not have it yet. */
    private var holds = 0

    /** The requests are looked at, and kept with their contents. */
    val on: Boolean get() = wanted ?: live.content

    // quiet: the requests are looked at only while they are kept with their
    // contents, so that opening the Activity page alone starts nothing.
    suspend fun read() {
        val mine = turn
        val after = live.seq
        outcomeOf { withContext(Dispatchers.Default) { LiveTraffic.parse(model.mitm("GET", "/live?quiet=1&after=$after")) } }
            .onSuccess {
                if (mine == turn && holds == 0) {
                    live = live.adding(it, after)
                    problem = null
                }
            }
            .onFailure { if (mine == turn) problem = it.reason }
    }

    /** Empties the list at once; it comes back with a message when the core refuses. */
    suspend fun clear() {
        turn++
        val was = live
        live = was.copy(events = emptyList())
        outcomeOf { LiveTraffic.parse(model.mitm("DELETE", "/live?quiet=1")) }
            .onSuccess { live = live.copy(seq = maxOf(live.seq, it.seq)) }
            .onFailure {
                live = live.copy(events = was.events)
                model.message.value = it.reason
            }
        turn++
    }

    /** Has what these sites are asked or answer (LiveTraffic.holdWhat) wait, in place of what waited before (none: nothing waits). */
    suspend fun hold(sites: List<String>, what: String = LiveTraffic.REQUESTS) {
        val mine = ++turn
        val was = live
        live = live.copy(hold = sites, holdWhat = what)
        holds++
        val got = try {
            outcomeOf { LiveTraffic.parse(model.mitm("PUT", "/hold?quiet=1", JSONObject().put("sites", JSONArray(sites)).put("what", what))) }
        } finally {
            holds--
        }
        got.onFailure { model.message.value = it.reason }
        if (mine == turn) {
            turn++
            val now = got.getOrNull() ?: was
            live = live.copy(hold = now.hold, holdWhat = now.holdWhat)
        }
    }

    /** Of several quick choices the last counts. */
    suspend fun keepContent(on: Boolean) {
        wanted = on
        if (sending) return
        sending = true
        try {
            while (true) {
                val w = wanted ?: break
                val got = outcomeOf { LiveTraffic.parse(model.mitm("PUT", "/live?quiet=1", JSONObject().put("content", w))) }
                turn++
                got.onSuccess { live = live.switched(it.content) }.onFailure { model.message.value = it.reason }
                if (got.isFailure || wanted == w) break
            }
        } finally {
            wanted = null
            sending = false
        }
    }
}

/**
 * The switch above the Activity list. Without it only what a content rule
 * recorded is there. scope is the page's: the bar comes and goes with the list.
 */
@Composable
internal fun LiveTrafficBar(state: LiveState, routing: Boolean, scope: CoroutineScope, onSave: () -> Unit) {
    Column(Modifier.padding(horizontal = 16.dp)) {
        SwitchRow(
            tr("Live traffic"),
            if (!routing) tr("Requests can be seen while Snake is on.")
            else tr("Shows the requests in connections that Snake opens from now on, with their contents, while this page is open. They stay on this device until you switch this off, and can hold passwords."),
            state.on,
            enabled = routing || state.on, // what is kept can always be dropped
        ) { on -> scope.launch { state.keepContent(on) } }
        if (routing) state.problem?.let { WarningLine(it) }
        if (routing && state.on) PauseControl(state, scope)
        if (state.live.events.isNotEmpty()) FlowRow {
            TextButton(onClick = { scope.launch { state.clear() } }) { Text(tr("Clear the requests")) }
            TextButton(onClick = onSave) { Text(tr("Save as HAR\u2026")) }
        }
    }
}

/** A request in the Activity list. */
@Composable
internal fun RequestRow(e: Exchange, model: AppModel, onClick: () -> Unit) {
    val label = if (e.app.isEmpty()) tr("Unknown app") else model.label(e.app)
    ListItem(
        headlineContent = { Text("${e.host}${e.path}".controlsShown().take(300), maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingContent = { AppIcon(if (e.app.isEmpty()) null else model.icon(e.app), label) },
        overlineContent = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Text(
                listOfNotNull(e.method.controlsShown(), e.detail(""), e.time?.clock()).joinToString(" \u00b7 "),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                color = if (e.isWaiting) MaterialTheme.colorScheme.tertiary else if (e.failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.clickable(onClick = onClick),
    )
}

private const val LIVE_PREFS = "live"
private const val SHOW_RAW = "raw"

/**
 * One request and its answer. connection is where the connection it came on
 * went, when that is still in the list, onConnection opens it, and policy took
 * it (null: none, or not known any more). kept:
 * contents are kept, so that the request can be used. onSave saves it as a
 * HAR file, saveProblem is why it was not.
 */
@Composable
internal fun ExchangeDetails(model: AppModel, from: Exchange, kept: Boolean, connection: String?, policy: Int?, testRule: Boolean = false, onConnection: () -> Unit, onSave: () -> Unit, saveProblem: String?, onClose: () -> Unit) {
    var e by remember(from.id) { mutableStateOf(from) }
    var problem by remember(from.id) { mutableStateOf<String?>(null) }
    var read by remember(from.id) { mutableStateOf(false) } // e is more than the list's
    // The list has no headers and bodies; and it may not be over.
    var turn by remember(from.id) { mutableIntStateOf(0) } // counts what was done with it: then it is read again
    val scope = rememberCoroutineScope()
    val use = remember(from.id) { RequestUse(model, from.id, scope) { turn++ } }
    val rules = knows(model, FEATURE_TRY)
    LaunchedEffect(testRule) { if (testRule) use.making = true }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(from.id, owner, turn) {
        var over = false
        var last = e.done // the last of an answer is there shortly after its end
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (!over) {
                outcomeOf { withContext(Dispatchers.Default) { Exchange.parse(model.mitm("GET", "/live/${from.id}?parsed=1")) } }
                    .onSuccess {
                        e = it
                        read = true
                        over = it.done && last
                        last = it.done
                        problem = null
                    }
                    .onFailure {
                        problem = it.reason
                        // These stay open for long: one failure does not end them.
                        if (!e.staysOpen) return@repeatOnLifecycle
                    }
                if (!over) delay(1000)
            }
        }
    }
    val messages = remember(from.id) { MessagesShown() }
    LaunchedEffect(from.id, messages.open) {
        val n = messages.open
        if (n == 0L) return@LaunchedEffect
        outcomeOf { withContext(Dispatchers.Default) { SocketMessage.whole(model.mitm("GET", "/live/${from.id}/messages/$n")) } }
            .onSuccess {
                if (messages.open != n) return@onSuccess
                messages.whole = it
                if (it == null) messages.problem = tr("This message cannot be shown.")
            }
            .onFailure { if (messages.open == n) messages.problem = it.reason }
    }
    val rows = buildList {
        add(tr("Address") to "${e.method} ${e.address}".controlsShown())
        if (e.app.isNotEmpty()) add(tr("App") to model.label(e.app))
        e.time?.let { add(tr("Time") to it.clock()) }
        add(tr("Answer") to e.progress)
        if (e.error.isNotEmpty()) add(tr("Problem") to sentence(e.error).controlsShown())
        add(tr("Sent") to bytesText(e.sent))
        add(tr("Received") to bytesText(e.received))
        if (e.matches.isNotEmpty()) add(tr("Content rules") to e.matches.joinToString("\n") { it.rule + " \u00b7 " + if (it.count == 1) tr("1 match") else tr("{0} matches", it.count) })
        add(tr("Connection") to (connection ?: tr("It is no longer in the list.")))
    }
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(LIVE_PREFS, Context.MODE_PRIVATE) }
    var raw by remember { mutableStateOf(prefs.getBoolean(SHOW_RAW, false)) }
    val dark = isSystemInDarkTheme()
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
        dismissButton = if (connection == null) null else ({ TextButton(onClick = onConnection) { Text(tr("Show the connection")) } }),
        title = { Text(e.host.controlsShown(), maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = {
            SelectionContainer {
                // Lazy: a body can have thousands of lines.
                LazyColumn(Modifier.fillMaxWidth()) {
                    problem?.let { item { WarningLine(it) } }
                    items(rows) { (title, value) -> NamedText(title) { Text(value, style = MaterialTheme.typography.bodyMedium) } }
                    item { DisableSelection { RequestActions(e, use, kept, rules, onSave, saveProblem) } }
                    if (read) items(e.missing) { Text(it, Modifier.padding(vertical = 8.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    exchangeContents(e, model, read, dark, raw, messages) {
                        raw = it
                        prefs.edit { putBoolean(SHOW_RAW, it) }
                    }
                }
            }
        },
    )
    RequestDialogs(use, model, e, policy)
}
