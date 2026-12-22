@file:OptIn(ExperimentalMaterial3Api::class)

package com.ariuan.snake.ui

import android.content.Intent
import android.icu.text.IDNA
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.HelperLog
import com.ariuan.snake.LookupAnswer
import com.ariuan.snake.LookupQuestion
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.tr
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Asks DNS about a name, and shows what the core reported lately. */
@Composable
internal fun DiagnosticsPage(model: AppModel, config: Config, snackbar: SnackbarHostState, onDone: () -> Unit) {
    var log by remember { mutableStateOf(HelperLog()) }
    // Why the log cannot be read.
    var problem by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val after = log.last
                outcomeOf { model.logs(after) }
                    .onSuccess {
                        log = log.adding(it, after)
                        problem = null
                    }
                    .onFailure { problem = it.reason }
                delay(2000)
            }
        }
    }
    // Not the list's: it lets go of what is scrolled away.
    val scope = rememberCoroutineScope()
    val asking = remember { mutableStateOf<Job?>(null) }
    val newest = remember(log) { log.lines.asReversed() }

    BackHandler { onDone() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(model.title(tr("Diagnostics"))) },
                navigationIcon = { IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) } },
                actions = {
                    IconButton(
                        onClick = {
                            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, log.shareText)
                            try {
                                context.startActivity(Intent.createChooser(send, null))
                            } catch (e: RuntimeException) {
                                model.message.value = tr("Could not share the log")
                            }
                        },
                        enabled = log.lines.isNotEmpty(),
                    ) { Icon(Icons.Filled.Share, contentDescription = tr("Share log")) }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        LazyColumn(
            modifier = Modifier.padding(padding).imePadding().fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 32.dp),
        ) {
            item(key = "lookup") { Lookup(model, config, scope, asking) }
            item(key = "log") {
                Column {
                    SectionTitle(tr("Log"))
                    Note(
                        if (model.there == null) tr("What Snake did since the VPN was turned on, the newest first. It is kept in memory only. Read it before you share it: it can name your tunnels, servers, policies and devices, and addresses.")
                        else tr("What the helper did lately, the newest first. It is kept in memory only. Read it before you share it: it can name your tunnels, servers, policies and devices, and addresses."),
                    )
                    val why = problem
                    if (why != null) WarningLine(why) else if (newest.isEmpty()) Note(tr("Nothing yet."))
                }
            }
            items(newest, key = { it.seq }) { line ->
                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
                    SelectionContainer { Text(line.shown, style = MaterialTheme.typography.bodyMedium) }
                    Text(remember(line) { line.timeText() }, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

/** The question for DNS and its answer. */
@Composable
private fun Lookup(model: AppModel, config: Config, scope: CoroutineScope, waiting: MutableState<Job?>) {
    var asking by waiting
    var question by rememberDraft(model.drafts, "lookup") { LookupQuestion() }
    var answer by rememberDraft<LookupAnswer?>(model.drafts, "lookup.answer") { null }
    var complaint by rememberDraft<String?>(model.drafts, "lookup.complaint") { null }

    /** An answer is about what was asked: another question drops it. */
    fun ask(q: LookupQuestion) {
        asking?.cancel()
        asking = null
        answer = null
        complaint = null
        question = q
    }

    fun run() {
        val q = question.trimmed(::asciiName)
        if (q.name.isEmpty() || asking != null) return
        ask(question)
        asking = scope.launch {
            outcomeOf { model.lookup(q) }
                .onSuccess { answer = it }
                .onFailure {
                    complaint = when {
                        it.message?.contains("routing is stopped") != true -> it.reason
                        model.there == null -> tr("Snake is off, so nothing can be looked up. Turn it on first.")
                        else -> tr("Routing is stopped, so nothing can be looked up. Start it first.")
                    }
                }
            asking = null
        }
    }

    // The tunnel asked through may be gone.
    LaunchedEffect(config.tunnels) {
        if (question.via != LookupQuestion.DIRECT && question.via.isNotEmpty() && config.tunnel(question.via) == null) ask(question.copy(via = ""))
    }

    Column {
        SectionTitle(tr("Look up a name"))
        LookupField(tr("Name or address"), question.name, "example.com", KeyboardType.Uri, ::run) { ask(question.copy(name = it)) }
        SectionTitle(tr("Type"))
        Choice(LookupQuestion.TYPES.map { it to it }, question.type) { ask(question.copy(type = it)) }
        SectionTitle(tr("Send it"))
        Choice(
            listOf("" to tr("Where your policies say"), LookupQuestion.DIRECT to tr("Directly")) + config.tunnels.map { it.id to tr("Through \u201c{0}\u201d", config.tunnelName(it.id)) },
            question.via,
        ) { ask(question.copy(via = it)) }
        LookupField(tr("DNS server (automatic)"), question.server, "1.1.1.1", KeyboardType.Ascii, ::run) { ask(question.copy(server = it)) }
        Note(question.footer + " " + tr("An address gives the name it belongs to. The DNS server is an address; left empty, it is the network\u2019s, or through a tunnel the tunnel\u2019s."))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(onClick = ::run, enabled = asking == null && question.name.isNotBlank()) { Text(tr("Look up")) }
            if (asking != null) CircularProgressIndicator(Modifier.size(24.dp))
        }
        complaint?.let { WarningLine(it) }
        answer?.let { a ->
            SectionTitle(tr("Answer"))
            a.problem?.let { WarningLine(it) }
            Records(a.answers)
            if (a.cut && a.problem == null) Note(tr("The answer has more than this."))
            Note(a.way(config::tunnelName))
            if (a.others.isNotEmpty()) {
                SectionTitle(tr("Who is responsible"))
                Records(a.others)
                Note(tr("Records about the servers that know the names there. They do not answer the question."))
            }
        }
    }
}

/**
 * A name in other letters as DNS knows it, as browsers do it (UTS #46,
 * nontransitional: java.net.IDN would ask for fass.de instead of faß.de).
 */
private fun asciiName(name: String): String? {
    val info = IDNA.Info()
    val out = IDNA.getUTS46Instance(IDNA.NONTRANSITIONAL_TO_ASCII).nameToASCII(name, StringBuilder(), info)
    return out.toString().takeIf { !info.hasErrors() }
}

@Composable
private fun Records(list: List<LookupAnswer.Entry>) {
    SelectionContainer {
        Group { list.forEachIndexed { i, r -> GroupItem(index = i, count = list.size, title = r.title, supporting = r.detail) } }
    }
}

@Composable
private fun LookupField(label: String, value: String, example: String, keyboard: KeyboardType, onSearch: () -> Unit, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = { Text(example) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = keyboard, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
    )
}
