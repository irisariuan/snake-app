package com.ariuan.snake.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.DnsLists
import com.ariuan.snake.DnsListsDraft
import com.ariuan.snake.Editing
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.tr
import kotlinx.coroutines.launch

/** A layout as high as more lines than this cannot be made. */
private const val EDIT_MOST_LINES = 2_000

/** The lists of encrypted DNS servers, and of the names that turn encrypted DNS off. */
@Composable
internal fun DnsListsEditor(model: AppModel, config: Config, snackbar: SnackbarHostState, onDone: () -> Unit) {
    var draft by rememberDraft<DnsListsDraft?>(model.drafts, "dns-lists") { null }
    var kind by rememberDraft(model.drafts, "dns-lists.kind") { DnsLists.Kind.Names }
    var complaint by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) {
        if (draft != null) return@LaunchedEffect
        outcomeOf { model.presetDnsLists() }
            .onSuccess { draft = DnsListsDraft.of(config.dnsLists, it) }
            .onFailure { complaint = it.message }
    }
    val save: () -> Unit = save@{
        val changed = draft?.changed ?: return@save
        if (changed.isEmpty) return@save onDone()
        saving = true
        complaint = null
        scope.launch {
            // The core says at once what is wrong with a line, while it can
            // still be corrected here.
            outcomeOf { model.checkDnsLists(changed) }.onSuccess {
                val c = model.config.value
                // Shown at once; a refusal undoes it with a message (AppModel.save).
                model.save(c.copy(dnsLists = c.dnsLists.with(it, changed)), edit = Editing.OfDnsLists)
                onDone()
            }.onFailure { complaint = it.message }
            saving = false
        }
    }
    EditorPage(title = tr("Blocked DNS servers"), snackbar = snackbar, canSave = draft != null && !saving, onSave = save, onBack = leaving(model.drafts, "dns-lists", { listOf(draft?.changed?.isEmpty == false) }, onDone)) {
        complaint?.let { WarningLine(it) }
        val d = draft ?: return@EditorPage
        Choice(
            listOf(
                DnsLists.Kind.Names to tr("Server names"),
                DnsLists.Kind.Addresses to tr("Server addresses"),
                DnsLists.Kind.Canary to tr("Turn-off names"),
            ),
            kind,
        ) { kind = it }
        Note(
            when (kind) {
                DnsLists.Kind.Names -> tr("Host names of DNS over HTTPS servers, one per line. Names below them count too.")
                DnsLists.Kind.Addresses -> tr("Addresses and ranges of servers that answer DNS over HTTPS, one per line, such as 1.1.1.1 or 9.9.9.0/24. Do not add addresses that websites use as well: they would stop working.")
                DnsLists.Kind.Canary -> tr("Browsers and systems turn their own encrypted DNS off when these names do not exist. They are answered \u201cno such name\u201d while that switch is on. One per line.")
            },
        )
        val text = d.text(kind)
        if (remember(text) { text.count { it == '\n' } } > EDIT_MOST_LINES) {
            Note(tr("This list is too long to edit here."))
        } else {
            OutlinedTextField(
                value = text,
                onValueChange = { draft = d.with(kind, it) },
                // What is typed during the check would be lost.
                enabled = !saving,
                minLines = 10,
                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii),
                modifier = Modifier.fillMaxWidth().padding(top = 12.dp).heightIn(max = 480.dp),
            )
        }
        val n = remember(text) { d.count(kind) }
        Note(if (d.isPreset(kind)) tr("Built-in list. Entries: {0}", n) else tr("Your own list. Entries: {0}", n))
        TextButton(onClick = { draft = d.withPreset(kind) }, enabled = !saving && !d.isPreset(kind)) { Text(tr("Use the built-in list")) }
        Note(tr("A line that starts with # is off. The built-in list is updated with Snake; a list you changed stays as you wrote it."))
    }
}
