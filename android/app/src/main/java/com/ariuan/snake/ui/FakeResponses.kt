package com.ariuan.snake.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.ariuan.snake.AppModel
import com.ariuan.snake.CONTENT_UPLOAD
import com.ariuan.snake.ContentRule
import com.ariuan.snake.FakeForm
import com.ariuan.snake.FakeResponse
import com.ariuan.snake.RULES_APPS
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.controlsShown
import com.ariuan.snake.addingToOneText
import com.ariuan.snake.addingToTab
import com.ariuan.snake.fakeLines
import com.ariuan.snake.inHiss
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.puttingFake
import com.ariuan.snake.readFake
import com.ariuan.snake.reason
import com.ariuan.snake.tr
import com.ariuan.snake.writeFake
import kotlinx.coroutines.launch

/** The fake: lines of the MITM tab's box, to add and change in a form. hiss: it is in version 2, where they are only added, as the app does not read the language. oneText: in version 2.1, among the policy's other rules. */
@Composable
internal fun FakeResponses(model: AppModel, text: String, hiss: Boolean, locked: Boolean, oneText: Boolean = false, onChange: (String) -> Unit) {
    val known = knows(model, "fake")
    val scope = rememberCoroutineScope()
    var form by rememberDraft<FakeForm?>(model.drafts, "policy.fake") { null }
    var problem by remember { mutableStateOf<String?>(null) }
    SectionTitle(tr("Fake responses"))
    fakeLines(text).forEach { e ->
        Text(
            e.line.take(200).controlsShown(), // the start of it: a body can be long
            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .clickable(enabled = known && !locked) {
                    problem = null
                    scope.launch {
                        outcomeOf { model.readFake(e.line) }
                            .onSuccess { f -> if (f == null) problem = tr("This line cannot be read. Correct it in the box above.") else form = FakeForm.of(f, e) }
                            .onFailure { problem = it.reason }
                    }
                }
                .padding(vertical = 12.dp),
        )
    }
    OutlinedButton(enabled = known && !locked, onClick = { form = FakeForm.of() }) { Text(tr("Add a fake response")) }
    problem?.let { WarningLine(it) }
    if (hiss && known) Note(tr("The form writes the rule for you. To change it later, edit it in the box above."))
    Note(if (known) tr("Snake answers these requests itself, also when the site is down or does not exist. Only secure pages (https) can be answered.") else olderText())
    form?.let { f ->
        Dialog(onDismissRequest = { form = null }, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
            FakeResponseEditor(model, f, set = { form = it }, onDone = { form = null }, hiss = hiss, oneText = oneText) { line, _ ->
                onChange(
                    if (oneText) addingToOneText(line, text.split("\n")).joinToString("\n")
                    else if (hiss) addingToTab(line, text.split("\n")).joinToString("\n")
                    else puttingFake(line, f.old, text),
                )
            }
        }
    }
}

/** The form of a fake response. It gives back a line for the box, and what the line says. onlyAnswer: which requests it is for is chosen elsewhere. hiss: the line is for a tab in version 2. */
@Composable
internal fun FakeResponseEditor(model: AppModel, form: FakeForm, set: (FakeForm) -> Unit, onDone: () -> Unit, onlyAnswer: Boolean = false, hiss: Boolean = false, oneText: Boolean = false, put: (String, FakeResponse) -> Unit) {
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    var asking by remember { mutableStateOf(false) }
    val fake = form.fake
    val leave: () -> Unit = {
        model.drafts.remove("fake.first")
        onDone()
    }
    val save: () -> Unit = save@{
        val (read, problem) = form.read()
        complaint = rulesProblem(tr("Apps"), RULES_APPS, form.apps, check) ?: problem
        if (read == null || complaint != null) return@save
        asking = true
        scope.launch {
            outcomeOf { model.writeFake(read).let { if (hiss) model.inHiss(it, oneText) else it } }
                .onSuccess {
                    put(it, read)
                    leave()
                }
                .onFailure { complaint = it.reason }
            asking = false
        }
    }
    EditorPage(if (form.old == null) tr("New fake response") else tr("Fake response"), snackbar, canSave = fake.site.isNotBlank() && !asking, onSave = save, onBack = leaving(model.drafts, "fake", { listOf(form) }, leave)) {
        complaint?.let { WarningLine(it) }
        if (!onlyAnswer) {
            SectionTitle(tr("Which requests"))
            TypedField(tr("Site"), fake.site, "example.com/api") { set(form.copy(fake = fake.copy(site = it))) }
            TypedField(tr("Methods (empty: all)"), form.methods, "GET") { set(form.copy(methods = it)) }
            TypedField(tr("Text to look for (optional)"), fake.text) { set(form.copy(fake = fake.copy(text = it))) }
            if (fake.text.isNotEmpty()) {
                Choice(listOf("" to tr("Anywhere")) + ContentRule.places(CONTENT_UPLOAD).map { it to ContentRule.whereText(it) }, fake.part) { set(form.copy(fake = fake.copy(part = it))) }
                SwitchRow(
                    tr("Regular expression"),
                    if (fake.regex) tr("As in Go (RE2). (?i) at the start ignores upper and lower case.") else tr("Upper and lower case count the same."),
                    fake.regex,
                ) { set(form.copy(fake = fake.copy(regex = it))) }
            }
            Note(tr("With a path, only the addresses below it. Methods are such as GET, POST. With a text, only the requests that contain it."))

            if (knows(model, "mitm_where")) {
                TypedField(tr("URL parameters (optional)"), form.params, "id=1", lines = 2) { set(form.copy(params = it)) }
                Note(tr("One per line, as in {0}. With only the name any value will do, and * is any text. A request needs all of them.", "id=1"))
                TypedField(tr("Request headers (optional)"), form.reqHeaders, "X-Test: 1", lines = 2) { set(form.copy(reqHeaders = it)) }
                Note(tr("One per line, as in {0}. With only the name any value will do, and * is any text. A request needs all of them.", "X-Test: 1"))
            }
        }

        SectionTitle(tr("Answer"))
        TypedField(tr("Status"), form.status, "200") { set(form.copy(status = it)) }
        TypedField(tr("Content type (empty: automatic)"), fake.type, "text/html") { set(form.copy(fake = fake.copy(type = it))) }
        TypedField(tr("Delay in seconds"), form.delay, "0") { set(form.copy(delay = it)) }
        TypedField(tr("Headers"), form.headers, "X-Test: 1", lines = 2) { set(form.copy(headers = it)) }
        Note(tr("One per line, as in X-Test: 1."))
        TypedField(tr("Body"), fake.body, lines = 4, colours = codeColours(model, fake.body, fake.type.takeUnless { fake.binary })) { set(form.copy(fake = fake.copy(body = it))) }
        SwitchRow(tr("The body is base64"), tr("For pictures and other files that are not text."), fake.binary) { set(form.copy(fake = fake.copy(binary = it))) }
        SwitchRow(
            tr("Fill in parts of the request"),
            tr("{0} in the headers and the body become those of the request.", "{url}, {host}, {path}, {query}, {method}"),
            fake.vars,
        ) { set(form.copy(fake = fake.copy(vars = it))) }

        SectionTitle(tr("Apps"))
        RuleEditor(model = model, text = form.apps, onChange = { set(form.copy(apps = it)) }, mode = RULES_APPS, label = tr("Apps"), placeholder = "app:id:com.example.app", onCheck = { check = it })
        Note(tr("One app: rule per line, as in a policy. Empty: every app."))
    }
}
