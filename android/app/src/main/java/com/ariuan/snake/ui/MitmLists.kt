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
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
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
import com.ariuan.snake.OpenList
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

/** Lists for the MITM tab can be added and changed: another computer takes them only from itself. */
@Composable
internal fun takesMitmLists(model: AppModel): Boolean = knows(model, "mitm_lists") && model.there == null

/** The lists for the MITM tab, as rows of the group of all lists. index: of the first one. */
@Composable
internal fun MitmListItems(model: AppModel, config: Config, index: Int, count: Int, open: (Editing) -> Unit, onDelete: (String) -> Unit) {
    val work = model.mitmLists
    val refreshing by work.refreshing.collectAsStateWithLifecycle()
    val said by work.said.collectAsStateWithLifecycle()
    val may = takesMitmLists(model)
    config.mitmLists.forEachIndexed { i, list ->
        GroupItem(
            index = index + i,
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
                    onDelete = { onDelete(list.name) },
                )
            }) else null,
        )
    }
}

/** What there is to know about these lists, below all lists. */
@Composable
internal fun MitmListsNote(model: AppModel) {
    if (!knows(model, "mitm_lists")) Note(tr("The Snake that runs the policies is older and would not keep changes of lists for the MITM tab. Update it first."))
    else if (model.there != null) Note(tr("Lists for the MITM tab can be changed only on {0} itself.", model.here))
    Note(tr("A list for the MITM tab with a web address is looked at about once a day while this app is open. A new version waits for your yes, unless you accept incoming MITM rules in the settings."))
}

private fun details(config: Config, list: MitmList): String {
    val users = config.policiesUsingMitm(list.name)
    return listOfNotNull(
        if (list.count == 1) tr("1 MITM rule") else tr("{0} MITM rules", list.count),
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
internal fun MitmListEditor(model: AppModel, config: Config, name: String?, snackbar: SnackbarHostState, replace: (Editing) -> Unit, onDone: () -> Unit) {
    // What waits is not edited here, and may come meanwhile.
    fun part(l: MitmList?) = l?.copy(waiting = null, skipped = "")
    val base = rememberDraft(model.drafts, "mitmList.base") { part(name?.let { config.mitmList(it) }) }
    // A new list, as it was read or typed so far.
    val opened by rememberDraft(model.drafts, "mitmList.opened") { if (name == null) model.lists.take() else null }
    var draft by rememberDraft(model.drafts, "mitmList") { base.value?.let { MitmListDraft(it) } ?: (opened ?: OpenList(isMitm = true)).asMitm }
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
        title = if (name == null) tr("New rule list") else tr("Rule list"),
        snackbar = snackbar,
        canSave = draft.list.name.isNotBlank(),
        onSave = save,
        onBack = leaving(model.drafts, "mitmList", { listOf(draft, rules) }, onDone, first = if (opened?.typed == true) emptyList() else null),
    ) {
        complaint?.let { WarningLine(it) }
        if (opened != null) ListKind(true) {
            model.lists.open(opened?.copy(isMitm = true)?.changed(draft.list.name, draft.list.source, rules))
            replace(Editing.OfList(null))
        }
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
