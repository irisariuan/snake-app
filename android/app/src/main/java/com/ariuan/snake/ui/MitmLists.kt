@file:OptIn(ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.MitmChanges
import com.ariuan.snake.MitmList
import com.ariuan.snake.MitmListDraft
import com.ariuan.snake.Policy
import com.ariuan.snake.RULES_INTERCEPT
import com.ariuan.snake.inHiss
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.controlsShown
import com.ariuan.snake.mitmList
import com.ariuan.snake.mitmListProblem
import com.ariuan.snake.policiesUsingMitm
import com.ariuan.snake.shownListName
import com.ariuan.snake.tr
import com.ariuan.snake.usingMitm
import com.ariuan.snake.withMitmList

/** The MITM rule lists on the Rule lists page. asks hears whether a question of this section is open. */
@Composable
internal fun MitmListsSection(model: AppModel, config: Config, open: (Editing) -> Unit, asks: (Boolean) -> Unit) {
    val work = model.mitmLists
    val reading by work.reading.collectAsStateWithLifecycle()
    val refreshing by work.refreshing.collectAsStateWithLifecycle()
    val said by work.said.collectAsStateWithLifecycle()
    var asking by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    val known = knows(model, "mitm_lists")
    // Another computer takes these only from itself.
    val may = known && model.there == null
    LaunchedEffect(asking, deleting) { asks(asking || deleting != null) }

    SectionTitle(tr("MITM rule lists"))
    if (!known) Note(olderText()) else if (!may) Note(tr("These rules can be changed only on {0} itself.", model.here))
    val count = config.mitmLists.size + reading.size
    Group {
        config.mitmLists.forEachIndexed { i, list ->
            GroupItem(
                index = i,
                count = count,
                title = list.shownName,
                supporting = listOfNotNull(
                    details(config, list),
                    if (list.name in refreshing) tr("Refreshing\u2026") else said[list.name],
                    if (list.waiting != null) tr("A new version waits for your yes.") else null,
                ).joinToString("\n"),
                onClick = if (may) ({ open(if (list.waiting != null) Editing.OfMitmUpdate(list.name) else Editing.OfMitmList(list.name)) }) else null,
                trailing = if (may) ({
                    ListMenu(
                        list,
                        refresh = list.name !in refreshing,
                        delete = config.policiesUsingMitm(list.name).isEmpty(),
                        onEdit = { open(Editing.OfMitmList(list.name)) },
                        onRefresh = { work.refresh(list) },
                        onDelete = { deleting = list.name },
                    )
                }) else null,
            )
        }
        reading.entries.sortedBy { it.key }.forEachIndexed { i, (_, what) ->
            GroupItem(index = config.mitmLists.size + i, count = count, title = tr("Reading {0}\u2026", what))
        }
    }
    Note(tr("Rules for the MITM tab that several policies can use. Choose them in that tab. A list with a web address is looked at about once a day while this app is open. A new version waits for your yes, unless you accept incoming MITM rules in the settings."))
    FlowRow(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FilledTonalButton(enabled = may, onClick = {
            work.open(null)
            open(Editing.OfMitmList(null))
        }) { Text(tr("New MITM rule list")) }
        OutlinedButton(enabled = may, onClick = { asking = true }) { Text(tr("Add from the web")) }
    }

    if (asking) {
        AddressDialog(onDismiss = { asking = false }, explained = tr("The address of a text with one MITM rule per line. You see the rules before they are saved.")) {
            asking = false
            work.download(it)
        }
    }
    deleting?.let { name ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(tr("Delete the rule list \u201c{0}\u201d?", shownListName(name))) },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null
                    work.delete(name)
                }) { Text(tr("Delete")) }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(tr("Cancel")) } },
        )
    }
}

private fun details(config: Config, list: MitmList): String {
    val users = config.policiesUsingMitm(list.name)
    return listOfNotNull(
        rulesText(list.count),
        when (users.size) {
            0 -> tr("no policy uses it")
            1 -> tr("used by \u201c{0}\u201d", users[0].name)
            else -> tr("used by {0} policies", users.size)
        },
        list.site?.let { tr("from {0}", it) },
    ).joinToString(" \u00b7 ")
}

@Composable
private fun ListMenu(list: MitmList, refresh: Boolean, delete: Boolean, onEdit: () -> Unit, onRefresh: () -> Unit, onDelete: () -> Unit) {
    var open by remember { mutableStateOf(false) }

    @Composable
    fun item(text: String, enabled: Boolean, act: () -> Unit) = DropdownMenuItem(text = { Text(text) }, enabled = enabled, onClick = {
        open = false
        act()
    })
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("More for {0}", list.shownName)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            item(tr("Edit"), true, onEdit)
            if (list.site != null) item(tr("Refresh"), refresh, onRefresh)
            item(tr("Delete"), delete, onDelete)
        }
    }
}

/** What a list's new version changes, for the person's yes. */
@Composable
internal fun MitmUpdatePage(model: AppModel, config: Config, name: String, snackbar: SnackbarHostState, onDone: () -> Unit) {
    // What the page showed first: the answer is to that, also when another version comes meanwhile.
    val list = remember { config.mitmList(name) }
    val new = list?.waiting
    if (new == null) {
        LaunchedEffect(Unit) { onDone() }
        return
    }
    val changes = remember { MitmChanges(list.lines, new.lines) }
    val answer: (Boolean) -> Unit = {
        model.mitmLists.answer(name, new.mark, it)
        onDone()
    }
    RowsPage(title = list.shownName, snackbar = snackbar, onBack = onDone) {
        item {
            Note(tr("Snake uses the version you have until you choose. The rules decide whose secure traffic Snake can read and change."))
            if (changes.opened > 0) WarningLine(tr("It no longer leaves everything alone that your version does: see the removed lines with !."))
            if (changes.reordered) Note(tr("The order of the rules is different, or how often one is there: see the whole new version below."))
            FlowRow(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { answer(true) }) { Text(tr("Use new version")) }
                OutlinedButton(onClick = { answer(false) }) { Text(tr("Keep mine")) }
            }
        }
        lines(tr("Added lines"), changes.added, "+ ")
        lines(tr("Removed lines"), changes.removed, "\u2212 ")
        if (changes.reordered) lines(tr("Rules"), new.lines, "")
    }
}

/** Lines whole, however long: this is what the person says yes to. */
private fun LazyListScope.lines(title: String, lines: List<String>, mark: String) {
    if (lines.isEmpty()) return
    item { SectionTitle("$title (${lines.size})") }
    items(lines.size) { i -> ListLine(mark + lines[i].controlsShown()) }
}

@Composable
private fun ListLine(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp))
}

/** A MITM rule list's name, address and rules. name null: a new one. */
@Composable
internal fun MitmListEditor(model: AppModel, config: Config, name: String?, snackbar: SnackbarHostState, onDone: () -> Unit) {
    // What waits is not edited here, and may come meanwhile.
    fun part(l: MitmList?) = l?.copy(waiting = null, skipped = "")
    val base = rememberDraft(model.drafts, "mitmList.base") { part(name?.let { config.mitmList(it) }) }
    var draft by rememberDraft(model.drafts, "mitmList") { base.value?.let { MitmListDraft(it) } ?: model.mitmLists.take() }
    // null: too many rules to edit here, so they stay as they are.
    var rules by rememberDraft(model.drafts, "mitmList.rules") { draft.list.takeIf { !it.tooLongToEdit }?.text }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    var showsAll by rememberDraft(model.drafts, "mitmList.all") { false }

    if (showsAll) {
        val lines = draft.list.lines
        RowsPage(title = draft.list.shownName, snackbar = snackbar, onBack = { showsAll = false }) {
            items(lines.size) { i -> ListLine(lines[i].controlsShown()) }
        }
        return
    }

    val save: () -> Unit = save@{
        val c = model.config.value
        val has = base.value?.let { c.mitmList(it.name) }
        if (!model.unchanged(base, part(has))) return@save
        val text = rules
        complaint = text?.let { rulesProblem(tr("Rules"), RULES_INTERCEPT, it, check) }
        if (complaint != null) return@save
        val list = if (text == null) draft.list else draft.list.copy(lines = text.lines().map { it.trim() }.filter { it.isNotEmpty() })
        complaint = c.mitmListProblem(list, has?.name)
        if (complaint != null) return@save
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        has?.let { model.mitmLists.said.value -= it.name } // of its old name or address
        model.save(c.withMitmList(list, has?.name), edit = Editing.OfMitmList(has?.name))
        onDone()
    }

    EditorPage(
        title = if (name == null) tr("New MITM rule list") else tr("MITM rule list"),
        snackbar = snackbar,
        canSave = draft.list.name.isNotBlank(),
        onSave = save,
        onBack = leaving(model.drafts, "mitmList", { listOf(draft, rules) }, onDone),
    ) {
        complaint?.let { WarningLine(it) }
        OutlinedTextField(
            value = draft.list.name,
            onValueChange = { draft = draft.copy(list = draft.list.copy(name = it)) },
            label = { Text(tr("Name")) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = draft.list.source,
            onValueChange = { draft = draft.copy(list = draft.list.copy(source = it)) },
            label = { Text(tr("Web address (optional)")) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
            modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
        )
        Note(tr("With a web address, Snake looks for a new version about once a day. It waits for your yes, unless you accept incoming MITM rules in the settings."))

        SectionTitle(tr("Rules"))
        val text = rules
        if (text == null) {
            Note(tr("This list has {0} rules, too many to edit here.", remember(draft.list.lines) { draft.list.count }))
            // Still to be seen before the yes.
            OutlinedButton(onClick = { showsAll = true }) { Text(tr("Show the rules")) }
        } else {
            RuleEditor(model = model, text = text, onChange = { rules = it }, mode = RULES_INTERCEPT, label = tr("Rules"), placeholder = "example.com", onCheck = { check = it })
        }
        draft.note?.let { Note(it) }
        Note(tr("One rule per line, as in the MITM tab of a policy. !name leaves a site alone in every policy that uses this list. Read a list from the web before you save it: its rules decide whose secure traffic Snake can read and change."))
    }
}

/** The MITM rule lists of a policy, in its MITM tab. */
@Composable
internal fun MitmListPicks(model: AppModel, config: Config, p: Policy, locked: Boolean, set: (Policy) -> Unit) {
    val known = knows(model, "mitm_lists")
    // One that is gone still shows, to be switched off.
    // They are in version 1: a policy in version 2 can only let go of them.
    val hiss = p.inHiss
    val names = if (hiss) p.mitmLists else config.mitmLists.map { it.name } + p.mitmLists.filter { config.mitmList(it) == null }
    if (hiss && names.isEmpty()) return
    SectionTitle(tr("MITM rule lists"))
    names.forEach { name ->
        val list = config.mitmList(name)
        SwitchRow(
            shownListName(name),
            when {
                list == null -> tr("No longer saved")
                list.waiting != null -> tr("A new version waits for your yes on the Rule Lists page.")
                else -> rulesText(remember(list) { list.count })
            },
            name in p.mitmLists,
            enabled = known && !locked,
        ) { on -> set(p.usingMitm(name, on)) }
    }
    Note(
        when {
            !known -> olderText()
            hiss -> tr("A policy in version 2 cannot use MITM rule lists yet. Copy the rules that you need into the MITM tab, and switch the lists off there.")
            names.isEmpty() -> tr("Rules that several policies share, or that follow a web address. Make one on the Rule Lists page.")
            else -> tr("Their rules count here like the ones above. Edit them on the Rule Lists page.")
        },
    )
}
