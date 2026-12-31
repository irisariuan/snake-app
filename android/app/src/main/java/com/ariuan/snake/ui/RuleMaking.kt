package com.ariuan.snake.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.ContentRule
import com.ariuan.snake.Exchange
import com.ariuan.snake.FakeForm
import com.ariuan.snake.FakeResponse
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.MadeRule
import com.ariuan.snake.MessageChange
import com.ariuan.snake.Policy
import com.ariuan.snake.RuleForm
import com.ariuan.snake.RuleTrial
import com.ariuan.snake.addingRule
import com.ariuan.snake.controlsShown
import com.ariuan.snake.makeRule
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.said
import com.ariuan.snake.tr
import com.ariuan.snake.isHiss
import com.ariuan.snake.mitmLines
import com.ariuan.snake.tryRules
import com.ariuan.snake.writeFake
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

// A rule made from a request, rules tried on one, and what rules changed.

/** What was changed of a message, part by part. */
internal fun LazyListScope.changes(list: List<MessageChange>, dark: Boolean) {
    list.forEach { c ->
        item { Text(tr("Changed: {0}", c.title), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 12.dp, bottom = 4.dp)) }
        items(c.lines) { ChangedLine(it, dark) }
        if (c.cut) item { Note(tr("Only the start of the body is known, so more of it may have changed.")) }
    }
}

/** Red with − is what came, green with + what was passed on. */
@Composable
private fun ChangedLine(line: MessageChange.Line, dark: Boolean) {
    val note = when (line.kind) {
        MessageChange.SKIP -> if (line.n == 1) tr("1 line is the same") else tr("{0} lines are the same", line.n)
        MessageChange.MORE -> tr("There are more changes than can be shown.")
        else -> null
    }
    if (note != null) {
        Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 4.dp))
        return
    }
    val old = line.kind == MessageChange.OLD
    val tint = if (old) Color(0xFFE53935) else if (line.kind == MessageChange.NEW) Color(0xFF43A047) else null
    val says = if (tint == null) "" else if (old) tr("Before") else tr("After")
    val mono = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
    Row(Modifier.fillMaxWidth().background(tint?.copy(alpha = 0.12f) ?: Color.Transparent).padding(horizontal = 4.dp, vertical = 1.dp)) {
        Text(
            if (tint == null) " " else if (old) "\u2212" else "+",
            style = mono,
            modifier = Modifier.width(14.dp).semantics { if (says.isNotEmpty()) contentDescription = says },
        )
        Text(
            remember(line, dark) {
                buildAnnotatedString {
                    line.pieces.forEach { p ->
                        if (p.changed && tint != null) withStyle(SpanStyle(background = tint.copy(alpha = if (dark) 0.5f else 0.35f))) { append(p.text) } else append(p.text)
                    }
                }
            },
            style = mono,
        )
    }
}

/**
 * What rules would have done with a request. texts are the lines they were
 * tried as, content the content rules. only: this line alone is spoken of
 * (null: all that are about the request).
 */
private fun LazyListScope.trial(t: RuleTrial, texts: List<String>, content: List<ContentRule>, only: Int?, dark: Boolean) {
    item {
        Text(
            t.outcome,
            style = MaterialTheme.typography.titleMedium,
            color = if (t.blocked.isNotEmpty()) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(top = 12.dp, bottom = 4.dp),
        )
    }
    val said = texts.zip(t.lines).filterIndexed { i, (_, l) -> if (only == null) l.counts else i == only } +
        if (only == null) content.map { it.title }.zip(t.content).filter { it.second.counts } else emptyList()
    items(said) { (text, l) ->
        Column(Modifier.padding(vertical = 4.dp)) {
            Text(text.take(200).controlsShown(), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace), maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(l.words, style = MaterialTheme.typography.bodySmall, color = if (l.isWrong) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    changes(t.changes, dark)
    items(t.notes + tr("This is worked out here from what was kept. Nothing is sent.")) {
        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
    }
}

/** A choice from a list that can be long. */
@Composable
private fun <T> Pick(shown: String, options: List<Pair<T, String>>, onPick: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    OutlinedButton(onClick = { open = true }, modifier = Modifier.fillMaxWidth()) { Text(shown, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
        options.forEach { (value, text) ->
            DropdownMenuItem(text = { Text(text, maxLines = 2, overflow = TextOverflow.Ellipsis) }, onClick = {
                open = false
                onPick(value)
            })
        }
    }
}

/** What was tried, and which of its lines is the new one. */
private class Tried(val trial: RuleTrial, val lines: List<String>, val new: Int)

/**
 * A rule made from a request, with what it would have done with it. policy
 * took the connection (null: none, or not known any more). saved gets the name
 * of the policy it is in, and null if the core then refuses it.
 */
@Composable
internal fun NewRuleDialog(model: AppModel, e: Exchange, policy: Int?, onClose: () -> Unit, saved: (String?) -> Unit) {
    val config by model.config.collectAsStateWithLifecycle()
    var form by remember { mutableStateOf(RuleForm()) }
    var chosen by remember { mutableStateOf((policy ?: config.policies.singleOrNull()?.id)?.takeUnless { id -> config.policies.any { it.id == id && it.isHiss } }) }
    var made by remember { mutableStateOf(MadeRule()) }
    // What made answers: until it is asked again after a change, it is not to be saved.
    var madeFor by remember { mutableStateOf<Triple<RuleForm, Int?, FakeResponse?>?>(null) }
    var tried by remember { mutableStateOf<Tried?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    // The answer that the person wrote for a fake: line.
    var answer by remember { mutableStateOf<FakeResponse?>(null) }
    var editing by remember { mutableStateOf<FakeForm?>(null) }
    val snackbar = remember { SnackbarHostState() }
    val dark = isSystemInDarkTheme()
    val into = config.policies.firstOrNull { it.id == chosen }

    // The person's answer, for the address as it is chosen now.
    fun answered(from: FakeResponse) = answer?.copy(site = from.site, methods = from.methods) ?: from

    val question = Triple(form, chosen, answer)
    LaunchedEffect(question) {
        delay(250) // while the person types nothing is asked
        if (form.isIncomplete) {
            made = MadeRule()
            tried = null
            problem = null
            return@LaunchedEffect
        }
        outcomeOf {
            var m = model.makeRule(e.id, form)
            m.fake?.let { from -> m = outcomeOf { model.writeFake(answered(from)) }.fold({ m.copy(line = it) }, { m.copy(error = it.reason) }) }
            ensureActive() // a failure that comes after a change ends here, as an outdated answer does
            made = m
            madeFor = question
            problem = null
            tried = if (m.line.isEmpty()) null else {
                val own = addingRule(m.line, into?.mitm.orEmpty())
                val lines = own + config.mitmLines(into?.mitmLists.orEmpty())
                // Without a test the rule can still be saved.
                outcomeOf { Tried(model.tryRules(e.id, lines, into), lines, if (own.first() == m.line) 0 else own.lastIndex) }
                    .onFailure {
                        ensureActive()
                        problem = it.reason
                    }.getOrNull()
            }
        }.onFailure {
            ensureActive()
            made = MadeRule()
            tried = null
            problem = it.reason
        }
    }

    val save: () -> Unit = save@{
        if (madeFor != question) return@save
        val new = config.addingRule(made.line, into?.id ?: return@save) ?: return@save
        saved(into.name)
        model.save(new) { ok -> if (!ok) saved(null) }
        onClose()
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        RowsPage(tr("New rule"), snackbar, onBack = onClose, actions = { TextButton(onClick = save, enabled = made.line.isNotEmpty() && into != null && madeFor == question) { Text(tr("Save")) } }) {
            item { Column {
            Choice(RuleForm.kinds, form.kind) { form = form.copy(kind = it) }
            Note(
                when (form.kind) {
                    RuleForm.BLOCK -> tr("The app gets an answer from Snake that says so, and the site gets nothing.")
                    RuleForm.CHANGE -> tr("Something in what the app sends or the site answers becomes something else.")
                    else -> tr("Snake answers in place of the site. You begin with the site\u2019s own answer, if it was kept.")
                },
            )
            SectionTitle(tr("Which requests"))
            Text("${e.method} ${e.address.take(500)}".controlsShown(), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace), maxLines = 3, overflow = TextOverflow.Ellipsis)
            Choice(listOf(false to tr("This address"), true to tr("The whole site")), form.whole) { form = form.copy(whole = it) }
            if (!form.whole) Note(
                if (made.wider) tr("A rule cannot name this address exactly, so it is also for others that begin the same.")
                else tr("Also for the addresses below it, and whatever stands after the ? in it."),
            )
            SwitchRow(tr("Only {0} requests", e.method.controlsShown()), tr("Requests of other methods are left as they are."), form.method.isNotEmpty()) { form = form.copy(method = if (it) e.method else "") }

            if (form.kind == RuleForm.CHANGE) ChangeForm(form) { form = it }
            if (form.kind == RuleForm.FAKE) {
                SectionTitle(tr("Answer"))
                val from = made.fake?.let(::answered)
                from?.let { f -> Note(listOf(f.status.toString(), f.type).filter { it.isNotEmpty() }.joinToString(" \u00b7 ").controlsShown()) }
                OutlinedButton(enabled = from != null, onClick = {
                    model.drafts.remove("fake.first") // of one that a rotation closed
                    editing = from?.let { FakeForm.of(it) }
                }) { Text(tr("Edit the answer\u2026")) }
            }

            SectionTitle(tr("Save in"))
            Pick(into?.name ?: tr("Choose a policy"), config.policies.filterNot { it.isHiss }.map { it.id to it.name }) { chosen = it }
            config.policies.firstOrNull { it.id == policy && it.isHiss }?.let {
                Note(tr("The connection of this request was taken by \u201c{0}\u201d. HTTPS interception does not work yet for a policy whose rules are in version 2.", it.name))
            }
            if (into?.mitmHeld == true) Note(tr("The rules of this policy wait for your yes in its MITM tab, and this one waits with them."))
            if (chosen != null && chosen != policy) Note(tr("Another policy, or none, took the connection of this request. A rule counts only for the connections that its policy takes."))
            if (made.line.isNotEmpty()) SelectionContainer {
                Text(made.line.take(500).controlsShown(), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace), maxLines = 6, modifier = Modifier.padding(vertical = 8.dp))
            }
            if (made.warning.isNotEmpty()) WarningLine(said(made.warning))
            (if (made.error.isNotEmpty()) said(made.error) else problem)?.let { WarningLine(it) }
            } }
            tried?.let { t ->
                item { SectionTitle(tr("Test")) }
                trial(t.trial, t.lines, emptyList(), t.new, dark)
            }
        }
    }
    editing?.let { f ->
        Dialog(onDismissRequest = { editing = null }, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
            // Its line is made again here: the address may still change.
            FakeResponseEditor(model, f, set = { editing = it }, onDone = { editing = null }, onlyAnswer = true) { _, wrote -> answer = wrote }
        }
    }
}

/** What a rule changes. */
@Composable
private fun ChangeForm(form: RuleForm, set: (RuleForm) -> Unit) {
    SectionTitle(tr("Look at"))
    Choice(ContentRule.directions.reversed().map { it to ContentRule.directionText(it) }, form.direction) { set(form.copy(direction = it)) }
    SectionTitle(tr("Change"))
    Choice(RuleForm.whats, form.what) { set(form.copy(what = it)) }
    when (form.what) {
        RuleForm.HEADER -> TypedField(tr("Name of the header"), form.name, "User-Agent") { set(form.copy(name = it)) }
        RuleForm.FIELD -> {
            TypedField(tr("Field"), form.find, "user.name") { set(form.copy(find = it)) }
            Note(tr("Name a field in a field with a dot, as in user.name."))
        }
        else -> TypedField(tr("Text to look for"), form.find) { set(form.copy(find = it)) }
    }
    SwitchRow(tr("Take it out"), tr("Nothing is put in its place."), form.remove) { set(form.copy(remove = it)) }
    if (!form.remove) TypedField(if (form.what == RuleForm.HEADER) tr("New value") else tr("Replace with"), form.to) { set(form.copy(to = it)) }
}

/** Tries all rules of a policy, as they stand in its MITM tab (saved or not) and in the lists it uses (shared), on a request that is kept. */
@Composable
internal fun TryRules(model: AppModel, text: String, shared: List<String>, policy: Policy) {
    var open by remember { mutableStateOf(false) }
    OutlinedButton(onClick = { open = true }, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Test on a request\u2026")) }
    Note(tr("See what these rules would have done with a request that you already have in Activity. Nothing is sent."))
    if (open) RuleTester(model, text.split("\n") + shared, policy) { open = false }
}

@Composable
private fun RuleTester(model: AppModel, lines: List<String>, policy: Policy, onClose: () -> Unit) {
    var kept by remember { mutableStateOf<List<Exchange>?>(null) } // null: not read yet
    var chosen by remember { mutableStateOf<Exchange?>(null) }
    var trial by remember { mutableStateOf<RuleTrial?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    val dark = isSystemInDarkTheme()
    LaunchedEffect(Unit) {
        outcomeOf { withContext(Dispatchers.Default) { LiveTraffic.parse(model.mitm("GET", "/live?quiet=1&after=0")) } }
            .onSuccess { t ->
                kept = t.events.filter { it.hasContent && !it.again }.asReversed()
                chosen = kept?.firstOrNull()
            }
            .onFailure { problem = it.reason }
    }
    LaunchedEffect(chosen?.id) {
        val id = chosen?.id ?: return@LaunchedEffect
        outcomeOf { model.tryRules(id, lines, policy) }
            .onSuccess {
                trial = it
                problem = null
            }
            .onFailure {
                ensureActive()
                trial = null
                problem = it.reason
            }
    }
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
        title = { Text(tr("Test rules")) },
        text = {
            LazyColumn(Modifier.fillMaxWidth()) {
                item {
                    val all = kept
                    val e = chosen
                    when {
                        all != null && e != null -> Pick(e.shown, all.map { it to it.shown }) { chosen = it }
                        all != null -> Text(tr("There is no request to test with. Switch live traffic on in Activity and open a page of the site."))
                        problem == null -> CircularProgressIndicator()
                    }
                }
                problem?.let { item { WarningLine(it) } }
                trial?.let { trial(it, lines, policy.content, null, dark) }
            }
        },
    )
}

private val Exchange.shown: String get() = "$method $host$path".take(120).controlsShown()
