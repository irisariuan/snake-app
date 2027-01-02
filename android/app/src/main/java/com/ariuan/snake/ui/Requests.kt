package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.provider.DocumentsContract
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
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.ariuan.snake.AnswerDraft
import com.ariuan.snake.AppModel
import com.ariuan.snake.CodeColours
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

/** Which requests and answers wait for the person. */
@Composable
internal fun PauseControl(state: LiveState, scope: CoroutineScope) {
    var typed by rememberSaveable { mutableStateOf("") }
    var what by rememberSaveable { mutableStateOf(LiveTraffic.REQUESTS) }
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        if (state.live.hold.isEmpty()) {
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
                TextButton(onClick = { scope.launch { state.hold(LiveTraffic.sites(typed), what) } }, enabled = LiveTraffic.sites(typed).isNotEmpty()) { Text(tr("Pause")) }
            }
            Choice(listOf(LiveTraffic.REQUESTS to tr("Requests"), LiveTraffic.ANSWERS to tr("Answers"), LiveTraffic.BOTH to tr("Requests and Answers")), what) { what = it }
            Hint(
                when (what) {
                    LiveTraffic.ANSWERS -> tr("What these sites answer waits until you pass it on, change it or stop it.")
                    LiveTraffic.BOTH -> tr("New requests to these sites, and then their answers, wait until you let them go, change them or stop them.")
                    else -> tr("New requests to these sites wait until you send, change or stop them.")
                },
            )
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    state.live.waitingText,
                    color = if (state.live.waiting == 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.tertiary,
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

/**
 * What the person does with one request. It belongs to the page, not to a row
 * of a list: that forgets when it moves or is scrolled away. done: how the
 * request goes on has to be read.
 */
internal class RequestUse(private val model: AppModel, val id: Long, private val scope: CoroutineScope, private val done: () -> Unit) {
    var editing by mutableStateOf<Pair<RequestDraft, Boolean>?>(null) // and whether it is a waiting one
    var note by mutableStateOf<String?>(null)
    var problem by mutableStateOf<String?>(null)
    var making by mutableStateOf(false) // a rule from it
    var answer by mutableStateOf<AnswerDraft?>(null) // being changed

    /** What the person let go or stopped, and the list does not show yet: a request, and then maybe its answer. */
    private var decided by mutableStateOf<String?>(null)

    /** Which of the two waits for the person; null: neither. */
    fun waits(e: Exchange): String? = (if (e.answerWaits) LiveTraffic.ANSWERS else if (e.isWaiting) LiveTraffic.REQUESTS else null).takeIf { it != decided }

    fun decide(what: String, stop: Boolean) {
        val before = decided
        decided = what
        problem = null
        scope.launch {
            outcomeOf { model.mitm("POST", "/live/$id/${if (what == LiveTraffic.ANSWERS) "answer" else "go"}?quiet=1", JSONObject().put("stop", stop)) }
                .onSuccess { done() }
                .onFailure {
                    if (decided == what) decided = before
                    problem = it.reason
                }
        }
    }

    fun editAnswer() {
        problem = null
        scope.launch {
            outcomeOf { withContext(Dispatchers.Default) { AnswerDraft.parse(model.mitm("GET", "/live/$id/answer")) } }
                .onSuccess { answer = it }
                .onFailure { problem = it.reason }
        }
    }

    /** Throws why it was not passed on. */
    suspend fun passOn(typed: AnswerDraft) {
        model.mitm("POST", "/live/$id/answer?quiet=1", JSONObject().put("answer", typed.toJson()))
        decided = LiveTraffic.ANSWERS
        done()
    }

    fun edit(held: Boolean) {
        problem = null
        scope.launch {
            outcomeOf { withContext(Dispatchers.Default) { RequestDraft.parse(model.mitm("GET", "/live/$id/request")) } }
                .onSuccess { editing = it to held }
                .onFailure { problem = it.reason }
        }
    }

    fun copy(context: Context) {
        problem = null
        scope.launch {
            outcomeOf { JSONObject(model.mitm("GET", "/live/$id/curl")).also { copySecret(context, "cURL", it.optString("text")) } }
                .onSuccess {
                    note = if (it.optBoolean("loses")) tr("Copied, but the command does not hold all of the request. It can hold passwords and what keeps you logged in.")
                    else tr("Copied. The command can hold passwords and what keeps you logged in.")
                }
                .onFailure { problem = it.reason }
        }
    }

    /** Throws why it was not sent. */
    suspend fun send(typed: RequestDraft, held: Boolean) {
        if (held) {
            model.mitm("POST", "/live/$id/go?quiet=1", JSONObject().put("draft", typed.toJson()))
            decided = LiveTraffic.REQUESTS
        } else {
            model.mitm("POST", "/send", typed.toJson())
            note = tr("It was sent. The answer is at the top of the list.")
        }
        done()
    }
}

/** What can be done with one request. rules: also a rule made from it. */
@Composable
internal fun RequestActions(e: Exchange, use: RequestUse, kept: Boolean, rules: Boolean, onSave: () -> Unit, saveProblem: String?) {
    val context = LocalContext.current
    val waits = use.waits(e)
    Column(Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
        Text(
            if (waits == LiveTraffic.ANSWERS) tr("This Answer Waits for You") else if (waits != null) tr("This Request Waits for You") else tr("Use This Request"),
            style = MaterialTheme.typography.labelMedium,
            color = if (waits != null) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        FlowRow {
            if (waits == LiveTraffic.ANSWERS) {
                TextButton(onClick = { use.decide(waits, stop = false) }, enabled = kept) { Text(tr("Pass On As It Is")) }
                TextButton(onClick = { use.editAnswer() }, enabled = kept) { Text(tr("Change and Pass On\u2026")) }
                TextButton(onClick = { use.decide(waits, stop = true) }, enabled = kept) { Text(tr("Stop It")) }
            } else if (waits != null) {
                TextButton(onClick = { use.decide(waits, stop = false) }, enabled = kept) { Text(tr("Send As It Is")) }
                TextButton(onClick = { use.edit(held = true) }, enabled = kept) { Text(tr("Change and Send\u2026")) }
                TextButton(onClick = { use.decide(waits, stop = true) }, enabled = kept) { Text(tr("Stop It")) }
            } else if (!e.webSocket) { // it would go as a plain request
                TextButton(onClick = { use.edit(held = false) }, enabled = kept) { Text(tr("Send Again\u2026")) }
            }
            TextButton(onClick = { use.copy(context) }, enabled = kept) { Text(tr("Copy as cURL")) }
            TextButton(onClick = onSave, enabled = kept) { Text(tr("Save as HAR\u2026")) }
            if (rules) TextButton(onClick = { use.making = true }, enabled = kept) { Text(tr("New rule\u2026")) }
        }
        if (!kept) Hint(tr("Switch live traffic on to use this request."))
        use.problem?.let { WarningLine(it) }
        saveProblem?.let { WarningLine(it) }
        use.note?.let { Hint(it) }
    }
}

/** What RequestActions opens. */
@Composable
internal fun RequestDialogs(use: RequestUse, model: AppModel, e: Exchange, policy: Int?) {
    if (use.making) NewRuleDialog(model, e, policy, onClose = { use.making = false }) { name -> use.note = name?.let { tr("The rule is among the MITM rules of \u201c{0}\u201d.", it) } }
    use.editing?.let { (draft, held) -> RequestEditor(model, draft, held, onClose = { use.editing = null }) { use.send(it, held) } }
    use.answer?.let { draft -> AnswerEditor(model, draft, onClose = { use.answer = null }) { use.passOn(it) } }
}

/** The answer of a site, to be changed and passed on to the app. send throws why it was not. */
@Composable
private fun AnswerEditor(model: AppModel, from: AnswerDraft, onClose: () -> Unit, send: suspend (AnswerDraft) -> Unit) {
    var status by remember(from) { mutableStateOf(from.status.toString()) }
    var headers by remember(from) { mutableStateOf(from.headers.joinToString("\n")) }
    var body by remember(from) { mutableStateOf(from.body) }
    var problem by remember(from) { mutableStateOf<String?>(null) }
    var sending by remember(from) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = onClose,
        properties = DialogProperties(dismissOnClickOutside = false), // what was typed is not lost to a touch beside it
        title = { Text(tr("Change Answer")) },
        dismissButton = { TextButton(onClick = onClose) { Text(tr("Cancel")) } },
        confirmButton = {
            TextButton(
                enabled = !sending && status.trim().toIntOrNull() != null,
                onClick = {
                    sending = true
                    problem = null
                    val typed = from.copy(status = status.trim().toIntOrNull() ?: from.status, headers = headers.lines().filter { it.isNotEmpty() }, body = body)
                    scope.launch {
                        outcomeOf { send(typed) }.onSuccess { onClose() }.onFailure { problem = it.reason }
                        sending = false
                    }
                },
            ) { Text(tr("Pass On")) }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                problem?.let { WarningLine(it) }
                Raw(tr("Status"), status) { status = it }
                Hint(tr("The app gets what is written here, not what the site sent."))
                Raw(tr("Headers"), headers, lines = 4) { headers = it }
                Hint(tr("One per line, as Name: value. Snake adds the length of the body."))
                if (!from.isBodyFixed) Raw(tr("Body"), body, lines = 6, codeColours(model, body, CodeColours.type(headers.lines(), from.bodyFormat))) { body = it }
                from.bodyNote?.let { Hint(it) }
            }
        },
    )
}

/** A request to be changed and sent. send throws why it was not. */
@Composable
private fun RequestEditor(model: AppModel, from: RequestDraft, held: Boolean, onClose: () -> Unit, send: suspend (RequestDraft) -> Unit) {
    var draft by remember(from) { mutableStateOf(from) }
    var headers by remember(from) { mutableStateOf(from.headerText) }
    var problem by remember(from) { mutableStateOf<String?>(null) }
    var sending by remember(from) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = onClose,
        properties = DialogProperties(dismissOnClickOutside = false), // what was typed is not lost to a touch beside it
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
                if (!draft.isBodyFixed) Raw(tr("Body"), draft.body, lines = 4, codeColours(model, draft.body, CodeColours.type(headers.lines(), from.bodyFormat))) { draft = draft.copy(body = it) }
                draft.bodyNote?.let { Hint(it) }
            }
        },
    )
}

/** A box for text that is sent as it is typed. */
@Composable
private fun Raw(label: String, value: String, lines: Int = 1, colours: VisualTransformation = VisualTransformation.None, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        singleLine = lines == 1,
        minLines = lines,
        maxLines = if (lines == 1) 1 else 10,
        visualTransformation = colours,
        textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
    )
}

/**
 * Asks what may be in a HAR file of the request id (0: of all), and then where
 * it goes. null: nothing is asked. It stays in the page also then: the page can
 * be made again (rotation, dark theme) while the person looks for a place, and
 * the answer comes only to what is there from the start.
 */
@Composable
internal fun SavesHAR(model: AppModel, id: Long?, onDone: () -> Unit, failed: (id: Long, String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // What was chosen, also when Android ends the app while the person looks
    // for a place. Not the file itself: it can hold passwords.
    var choice by rememberSaveable { mutableStateOf("") }
    var chosen by rememberSaveable { mutableLongStateOf(0) } // the id
    // "application/octet-stream": Android then keeps the name's .har.
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val (of, how) = chosen to choice
        if (uri != null) scope.launch {
            // The system has made the file. One that holds something was
            // there before.
            var fresh = false
            outcomeOf {
                fresh = withContext(Dispatchers.IO) { runCatching { context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize == 0L } }.getOrNull() == true }
                val text = model.mitm("GET", "/har$how")
                withContext(Dispatchers.IO) {
                    checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(text.toByteArray()) }
                }
            }.onFailure {
                if (fresh) withContext(Dispatchers.IO) { runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) } }
                failed(of, tr("The file was not saved: {0}", it.reason))
            }
        }
    }

    fun make(id: Long, logins: Boolean) {
        onDone()
        chosen = id
        val parts = listOfNotNull(if (id == 0L) null else "id=$id", if (logins) "logins=1" else null)
        choice = if (parts.isEmpty()) "" else "?" + parts.joinToString("&")
        try {
            saver.launch("Snake.har")
        } catch (_: ActivityNotFoundException) {
            failed(id, tr("This device has no app that picks files."))
        }
    }
    if (id != null) AlertDialog(
        onDismissRequest = onDone,
        title = { Text(tr("Save as a HAR file?")) },
        text = { Text(tr("Browsers and other tools can open the file. Without logins, Snake leaves out cookies, login headers and what looks like a login in addresses. Bodies stay as they are, and can hold passwords.")) },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                TextButton(onClick = { make(id, logins = false) }) { Text(tr("Save Without Logins")) }
                TextButton(onClick = { make(id, logins = true) }) { Text(tr("Save With Cookies and Logins")) }
                TextButton(onClick = onDone) { Text(tr("Cancel")) }
            }
        },
    )
}
