package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Exchange
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.RequestDraft
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.tr
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

// What the person does with a request of the Activity page: pause it, change
// it, send it again, take it along.

/** Which requests wait for the person. */
@Composable
internal fun PauseControl(state: LiveState, scope: CoroutineScope) {
    var typed by rememberSaveable { mutableStateOf("") }
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        if (state.holding.isEmpty()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = typed,
                    onValueChange = { typed = it },
                    label = { Text(tr("Sites to Pause")) },
                    placeholder = { Text(tr("example.com, or * for all")) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { scope.launch { state.hold(LiveTraffic.sites(typed)) } }, enabled = LiveTraffic.sites(typed).isNotEmpty()) { Text(tr("Pause Requests")) }
            }
            Hint(tr("New requests to these sites wait until you send, change or stop them."))
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    when (state.waiting) {
                        0 -> tr("Requests to {0} are paused.", if (state.holding == listOf("*")) tr("all sites") else state.holding.joinToString(", "))
                        1 -> tr("1 request waits for you.")
                        else -> tr("{0} requests wait for you.", state.waiting)
                    },
                    color = if (state.waiting == 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.tertiary,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { scope.launch { state.hold(emptyList()) } }) { Text(tr("Stop Pausing")) }
            }
            Hint(tr("They go on by themselves after 5 minutes, or 2 minutes after you leave this page. So you can use the app that makes them."))
        }
    }
}

@Composable
private fun Hint(text: String) = Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** What can be done with one request. done: how it goes on has to be read. */
@Composable
internal fun RequestActions(model: AppModel, e: Exchange, kept: Boolean, done: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var editing by remember(e.id) { mutableStateOf<Pair<RequestDraft, Boolean>?>(null) } // and whether it is a waiting one
    var saving by remember(e.id) { mutableStateOf(false) }
    var note by remember(e.id) { mutableStateOf<String?>(null) }
    var problem by remember(e.id) { mutableStateOf<String?>(null) }
    var answered by remember(e.id) { mutableStateOf(false) } // the list does not show it yet
    val waits = e.isWaiting && !answered

    fun answer(stop: Boolean) {
        answered = true
        problem = null
        scope.launch {
            outcomeOf { model.mitm("POST", "/live/${e.id}/go?quiet=1", JSONObject().put("stop", stop)) }
                .onSuccess { done() }
                .onFailure {
                    answered = false
                    problem = it.reason
                }
        }
    }

    fun edit(held: Boolean) {
        problem = null
        scope.launch {
            outcomeOf { withContext(Dispatchers.Default) { RequestDraft.parse(model.mitm("GET", "/live/${e.id}/request")) } }
                .onSuccess { editing = it to held }
                .onFailure { problem = it.reason }
        }
    }

    fun copy() {
        problem = null
        scope.launch {
            outcomeOf { JSONObject(model.mitm("GET", "/live/${e.id}/curl")).also { copySecret(context, "cURL", it.optString("text")) } }
                .onSuccess {
                    note = if (it.optBoolean("loses")) tr("Copied, but the command does not hold all of the request. It can hold passwords and what keeps you logged in.")
                    else tr("Copied. The command can hold passwords and what keeps you logged in.")
                }
                .onFailure { problem = it.reason }
        }
    }

    Column(Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
        Text(
            if (waits) tr("This Request Waits for You") else tr("Use This Request"),
            style = MaterialTheme.typography.labelMedium,
            color = if (waits) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        FlowRow {
            if (waits) {
                TextButton(onClick = { answer(stop = false) }, enabled = kept) { Text(tr("Send As It Is")) }
                TextButton(onClick = { edit(held = true) }, enabled = kept) { Text(tr("Change and Send\u2026")) }
                TextButton(onClick = { answer(stop = true) }, enabled = kept) { Text(tr("Stop It")) }
            } else {
                TextButton(onClick = { edit(held = false) }, enabled = kept) { Text(tr("Send Again\u2026")) }
            }
            TextButton(onClick = ::copy, enabled = kept) { Text(tr("Copy as cURL")) }
            TextButton(onClick = { saving = true }, enabled = kept) { Text(tr("Save as HAR\u2026")) }
        }
        if (!kept) Hint(tr("Switch live traffic on to use this request."))
        problem?.let { WarningLine(it) }
        note?.let { Hint(it) }
    }
    SavesHAR(model, saving, e.id, onDone = { saving = false }) { problem = it }
    editing?.let { (draft, held) ->
        RequestEditor(draft, held, onClose = { editing = null }) { typed ->
            if (held) {
                model.mitm("POST", "/live/${e.id}/go?quiet=1", JSONObject().put("draft", typed.toJson()))
                answered = true
            } else {
                model.mitm("POST", "/send", typed.toJson())
                note = tr("It was sent. The answer is at the top of the list.")
            }
            done()
        }
    }
}

/** A request to be changed and sent. send throws why it was not. */
@Composable
private fun RequestEditor(from: RequestDraft, held: Boolean, onClose: () -> Unit, send: suspend (RequestDraft) -> Unit) {
    var draft by remember(from) { mutableStateOf(from) }
    var headers by remember(from) { mutableStateOf(from.headerText) }
    var problem by remember(from) { mutableStateOf<String?>(null) }
    var sending by remember(from) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = {}, // what was typed is not lost to a touch beside it
        title = { Text(if (held) tr("Change Request") else tr("Send Again")) },
        dismissButton = { TextButton(onClick = onClose) { Text(tr("Cancel")) } },
        confirmButton = {
            TextButton(
                enabled = !sending && draft.url.isNotEmpty() && draft.method.isNotEmpty(),
                onClick = {
                    sending = true
                    problem = null
                    scope.launch {
                        outcomeOf { send(draft.withHeaders(headers)) }.onSuccess { onClose() }.onFailure { problem = it.reason }
                        sending = false
                    }
                },
            ) { Text(tr("Send")) }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                problem?.let { WarningLine(it) }
                Raw(tr("Method"), draft.method) { draft = draft.copy(method = it) }
                Raw(tr("Address"), draft.url, lines = 2) { draft = draft.copy(url = it) }
                Hint(
                    if (held) tr("A paused request can only go to the site it was made for.")
                    else tr("It goes the way that this app\u2019s own requests go now, by your policies. Content rules do not change it."),
                )
                Raw(tr("Headers"), headers, lines = 4) { headers = it }
                Hint(tr("One per line, as Name: value. Snake adds the site and the length of the body."))
                if (!draft.isBodyFixed) Raw(tr("Body"), draft.body, lines = 4) { draft = draft.copy(body = it) }
                draft.bodyNote?.let { Hint(it) }
            }
        },
    )
}

/** A box for text that is sent as it is typed. */
@Composable
private fun Raw(label: String, value: String, lines: Int = 1, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        singleLine = lines == 1,
        minLines = lines,
        maxLines = if (lines == 1) 1 else 10,
        textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
    )
}

/** While asking: what may be in a HAR file, and then where it goes. id 0: all requests. */
@Composable
internal fun SavesHAR(model: AppModel, asking: Boolean, id: Long, onDone: () -> Unit, failed: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var har by remember { mutableStateOf<String?>(null) }
    // "application/octet-stream": Android then keeps the name's .har.
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val text = har
        har = null
        if (uri != null) scope.launch {
            outcomeOf {
                withContext(Dispatchers.IO) {
                    // null: Android ended the app while the person chose.
                    checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(checkNotNull(text).toByteArray()) }
                }
            }.onFailure { failed(tr("The file was not saved: {0}", it.reason)) }
        }
    }

    fun make(logins: Boolean) {
        onDone()
        val choice = listOfNotNull(if (id == 0L) null else "id=$id", if (logins) "logins=1" else null).joinToString("&")
        scope.launch {
            outcomeOf {
                har = model.mitm("GET", "/har" + if (choice.isEmpty()) "" else "?$choice")
                saver.launch("Snake.har")
            }.onFailure {
                har = null
                failed(if (it is ActivityNotFoundException) tr("This device has no app that picks files.") else it.reason)
            }
        }
    }
    if (asking) AlertDialog(
        onDismissRequest = onDone,
        title = { Text(tr("Save as a HAR file?")) },
        text = { Text(tr("Browsers and other tools can open the file. Without logins, Snake leaves out cookies, login headers and what looks like a login in addresses. Bodies stay as they are, and can hold passwords.")) },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                TextButton(onClick = { make(logins = false) }) { Text(tr("Save Without Logins")) }
                TextButton(onClick = { make(logins = true) }) { Text(tr("Save With Cookies and Logins")) }
                TextButton(onClick = onDone) { Text(tr("Cancel")) }
            }
        },
    )
}

/** Copies a text that can hold passwords: Android does not show it. */
private fun copySecret(context: Context, label: String, text: String) {
    val clip = ClipData.newPlainText(label, text)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    }
    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}
