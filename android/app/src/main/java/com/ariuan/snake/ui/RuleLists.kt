@file:OptIn(ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.BeforeHiss
import com.ariuan.snake.Conversion
import com.ariuan.snake.FEATURE_ONE_TEXT
import com.ariuan.snake.holdingFor
import com.ariuan.snake.isHiss
import com.ariuan.snake.isOneText
import com.ariuan.snake.openingMore
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.OpenList
import com.ariuan.snake.Policy
import com.ariuan.snake.RULES_SITES
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.RuleList
import com.ariuan.snake.RuleListDownload
import com.ariuan.snake.RuleListDraft
import com.ariuan.snake.RuleText
import com.ariuan.snake.listOnlyThere
import com.ariuan.snake.listProblem
import com.ariuan.snake.policiesUsing
import com.ariuan.snake.ruleCounts
import com.ariuan.snake.routerName
import com.ariuan.snake.ruleList
import com.ariuan.snake.shownListName
import com.ariuan.snake.tr
import com.ariuan.snake.withList

internal fun rulesText(n: Int): String = if (n == 1) tr("1 rule") else tr("{0} rules", n)

/**
 * The rule lists: sets of site rules that several policies can use, typed
 * here, read from a file or downloaded from the web, and those for the MITM
 * tab. open shows an editor.
 */
@Composable
internal fun RuleListsPage(model: AppModel, config: Config, snackbar: SnackbarHostState, open: (Editing) -> Unit, onDone: () -> Unit) {
    val onList: (String?) -> Unit = { open(Editing.OfList(it)) }
    val lists = model.lists
    val reading by lists.reading.collectAsStateWithLifecycle()
    val refreshing by lists.refreshing.collectAsStateWithLifecycle()
    val said by lists.said.collectAsStateWithLifecycle()
    val ready by lists.ready.collectAsStateWithLifecycle()
    var asking by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    var exporting by rememberSaveable { mutableStateOf<String?>(null) }
    val counts = remember(config.ruleLists) { config.ruleCounts }
    val context = LocalContext.current

    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) lists.importFile(uri, fileName(context, uri).ifEmpty { tr("the file") })
    }
    // "application/octet-stream": Android then keeps the name's .rules.
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val name = exporting
        exporting = null
        if (uri != null && name != null) lists.export(name, uri)
    }

    /** Opens the system's file page; a few devices have none. */
    fun files(open: () -> Unit) {
        try {
            open()
        } catch (e: ActivityNotFoundException) {
            // No picker, no answer: a list waiting for one is let go.
            exporting = null
            model.message.value = tr("This device has no app that picks files.")
        }
    }

    // A list that was read opens once nothing else is.
    var deletingMitm by rememberSaveable { mutableStateOf<String?>(null) }
    val busy = asking || deleting != null || exporting != null || deletingMitm != null
    LaunchedEffect(ready, busy) {
        if (busy) return@LaunchedEffect
        val next = ready.firstOrNull() ?: return@LaunchedEffect
        lists.open(next)
        open(if (next.isMitm) Editing.OfMitmList(null) else Editing.OfList(null))
    }

    EditorPage(title = model.title(tr("Rule lists")), snackbar = snackbar, canSave = false, onSave = null, onBack = onDone) {
        if (config.ruleLists.isEmpty() && config.mitmLists.isEmpty() && reading.isEmpty()) {
            Note(tr("No rule lists yet. A rule list is a set of rules that several policies can use, such as a block list from the web."))
        }
        Group {
            val saved = config.ruleLists.size + config.mitmLists.size
            val count = saved + reading.size
            config.ruleLists.forEachIndexed { i, list ->
                val users = config.policiesUsing(list.name)
                GroupItem(
                    index = i,
                    count = count,
                    title = list.name,
                    supporting = listOfNotNull(
                        details(config, list, counts[list.name] ?: 0, users),
                        if (list.name in refreshing) tr("Refreshing\u2026") else said[list.name],
                    ).joinToString("\n"),
                    onClick = { onList(list.name) },
                    trailing = {
                        ListMenu(
                            list,
                            refresh = list.name !in refreshing,
                            delete = users.isEmpty() && list.from == null,
                            onRefresh = { lists.refresh(list) },
                            onExport = {
                                exporting = list.name
                                files { saver.launch(list.fileName) }
                            },
                            onDelete = { deleting = list.name },
                        )
                    },
                )
            }
            MitmListItems(model, config, config.ruleLists.size, count, open) { deletingMitm = it }
            reading.entries.sortedBy { it.key }.forEachIndexed { i, (_, what) ->
                GroupItem(index = saved + i, count = count, title = tr("Reading {0}\u2026", what))
            }
        }
        if (config.ruleLists.isNotEmpty() || config.mitmLists.isNotEmpty()) {
            Note(tr("Choose the lists of a policy in its editor. Refreshing downloads a list again from its web address. The download is a connection of this app, so it follows your policies."))
        }
        if (config.mitmLists.isNotEmpty()) MitmListsNote(model)
        FlowRow(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = {
                lists.open(null)
                onList(null)
            }) { Text(tr("New list")) }
            // Lists have many endings, so any file can be picked.
            OutlinedButton(onClick = { files { pick.launch(arrayOf("*/*")) } }) { Text(tr("Import a file")) }
            OutlinedButton(onClick = { asking = true }) { Text(tr("Add from the web")) }
        }
    }

    if (asking) {
        AddressDialog(onDismiss = { asking = false }) {
            asking = false
            lists.download(it)
        }
    }
    deleting?.let { name -> AskDelete(name, onDismiss = { deleting = null }) { lists.delete(name) } }
    deletingMitm?.let { name -> AskDelete(shownListName(name), onDismiss = { deletingMitm = null }) { model.mitmLists.delete(name) } }
}

@Composable
private fun AskDelete(shown: String, onDismiss: () -> Unit, delete: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Delete the rule list \u201c{0}\u201d?", shown)) },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                delete()
            }) { Text(tr("Delete")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** In the editor of a new list: the tab of a policy that it is for. */
@Composable
internal fun ListKind(isMitm: Boolean, enabled: Boolean = true, change: () -> Unit) {
    SectionTitle(tr("Used in"))
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        listOf(tr("Rules tab") to false, tr("MITM tab") to true).forEachIndexed { i, (text, value) ->
            SegmentedButton(selected = isMitm == value, onClick = { if (isMitm != value) change() }, shape = SegmentedButtonDefaults.itemShape(i, 2), enabled = enabled) { Text(text) }
        }
    }
    Note(tr("The tab of a policy where you choose this list."))
}

private fun details(config: Config, list: RuleList, count: Int, users: List<Policy>): String = listOfNotNull(
    rulesText(count),
    when (users.size) {
        0 -> tr("no policy uses it")
        1 -> tr("used by \u201c{0}\u201d", users[0].name)
        else -> tr("used by {0} policies", users.size)
    },
    list.from?.let { tr("from the router \u201c{0}\u201d", config.routerName(it)) } ?: list.site?.let { tr("from {0}", it) },
).joinToString(" \u00b7 ")

@Composable
private fun ListMenu(list: RuleList, refresh: Boolean, delete: Boolean, onRefresh: () -> Unit, onExport: () -> Unit, onDelete: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("More for {0}", list.name)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (list.site != null && list.from == null) {
                DropdownMenuItem(text = { Text(tr("Refresh")) }, enabled = refresh, onClick = {
                    open = false
                    onRefresh()
                })
            }
            DropdownMenuItem(text = { Text(tr("Export")) }, onClick = {
                open = false
                onExport()
            })
            DropdownMenuItem(text = { Text(tr("Delete")) }, enabled = delete, onClick = {
                open = false
                onDelete()
            })
        }
    }
}

/** Asks for the web address of a list. */
@Composable
private fun AddressDialog(
    onDismiss: () -> Unit,
    onDownload: (java.net.URL) -> Unit,
) {
    var text by rememberSaveable { mutableStateOf("") }
    val url = RuleListDownload.address(text)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Add a list from the web")) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                label = { Text(tr("Web address")) },
                placeholder = { Text("https://example.com/list.txt") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                isError = text.length > "https://".length && url == null,
                supportingText = {
                    Text(
                        if (text.length > "https://".length && url == null) tr("The web address must start with https://.")
                        else tr("The address of a .rules file, of a block list in the AdBlock, hosts or dnsmasq format, or of a text with one MITM rule per line. You see the rules before they are saved."),
                    )
                },
            )
        },
        confirmButton = { TextButton(onClick = { url?.let(onDownload) }, enabled = url != null) { Text(tr("Download")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** A rule list's name, address and rules. name null: a new one. */
@Composable
internal fun RuleListEditor(model: AppModel, config: Config, name: String?, snackbar: SnackbarHostState, replace: (Editing) -> Unit, onDone: () -> Unit) {
    val original = name?.let { config.ruleList(it) }
    val base = rememberDraft(model.drafts, "list.base") { original }
    // A new list, as it was read or typed so far.
    val opened by rememberDraft(model.drafts, "list.opened") { if (name == null) model.lists.take() else null }
    var draft by rememberDraft(model.drafts, "list") { original?.let { RuleListDraft(it) } ?: (opened ?: OpenList()).asRules }
    // null: too many rules to edit here, so they stay as they are.
    var rules by rememberDraft(model.drafts, "list.rules") { draft.list.takeIf { !it.tooLongToEdit }?.text }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    // As in the policy editor.
    var conversion by rememberDraft<Conversion?>(model.drafts, "list.conversion") { null }
    var beforeHiss by rememberDraft<BeforeHiss?>(model.drafts, "list.beforeHiss") { null }
    var converting by remember { mutableStateOf(false) }
    val knowsOneText = knows(model, FEATURE_ONE_TEXT)

    // The policies that would use other MITM rules with it.
    var asking by remember { mutableStateOf<List<Policy>>(emptyList()) }

    fun saving(use: Boolean?) {
        val c = model.config.value
        val has = base.value?.let { c.ruleList(it.name) }
        if (!model.unchanged(base, has)) return
        val text = rules
        complaint = text?.let { rulesProblem(tr("Rules"), RULES_SITES, it, check) ?: draft.list.problemIn(it) }
        if (complaint != null) return
        val list = if (text == null) draft.list else draft.list.withText(text)
        complaint = c.listProblem(list, has?.name)
        if (complaint != null) return
        model.there?.let { complaint = c.listOnlyThere(list, has?.name, model.here) }
        if (complaint != null) return
        if (use == null) c.openingMore(list, has?.name).let {
            if (it.isNotEmpty()) {
                asking = it
                return
            }
        }
        val new = c.withList(list, has?.name)
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(if (use == false) new.holdingFor(list.copy(name = list.name.trim())) else new, edit = Editing.OfList(has?.name))
        onDone()
    }
    if (asking.isNotEmpty()) AskMitm(
        tr("Use the new MITM rules?"),
        tr("These policies use this list: {0}. With its MITM rules Snake opens their secure connections, and can read and change what is sent, passwords too.", asking.joinToString { it.name }) + "\n\n" +
            tr("\u201cNot Yet\u201d saves the list. Its MITM rules then wait in each of these policies, until you press \u201cUse these rules here\u201d there."),
        onClose = { asking = emptyList() },
    ) { saving(it) }

    conversion?.let { made ->
        ConversionPage(model, made, snackbar, onUse = {
            // From version 2 there is no way back to version 1.
            if (!isHiss(rules.orEmpty())) beforeHiss = BeforeHiss("", rules.orEmpty(), "", made.text)
            rules = made.text
            conversion = null
        }, onBack = { conversion = null })
        return
    }

    EditorPage(
        title = if (name == null) tr("New rule list") else tr("Rule list"),
        snackbar = snackbar,
        canSave = !converting && draft.list.from == null && draft.list.name.isNotBlank(),
        onSave = { saving(null) },
        onBack = leaving(model.drafts, "list", { listOf(draft, rules) }, onDone, first = if (opened?.typed == true) emptyList() else null),
    ) {
        complaint?.let { WarningLine(it) }
        // From version 2.1 on, one list has the rules for both.
        if (opened != null && takesMitmLists(model) && !(rules?.let { isHiss(it) } ?: isHiss(draft.list.domains))) ListKind(false, enabled = !converting) {
            complaint = opened?.problem(rules)
            if (complaint == null) {
                model.lists.open(opened?.changed(draft.list.name, draft.list.source, rules))
                replace(Editing.OfMitmList(null))
            }
        }
        // A router's: only to look at.
        val from = draft.list.from
        OutlinedTextField(
            value = draft.list.name,
            enabled = from == null,
            onValueChange = { draft = draft.copy(list = draft.list.copy(name = it)) },
            label = { Text(tr("Name")) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = draft.list.source,
            enabled = from == null,
            onValueChange = { draft = draft.copy(list = draft.list.copy(source = it)) },
            label = { Text(tr("Web address (optional)")) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
            modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
        )
        Note(
            if (from != null) tr("From the router \u201c{0}\u201d: it can be changed on the router only.", config.routerName(from))
            else tr("With a web address, Refresh downloads the list again and replaces the rules below."),
        )

        SectionTitle(tr("Rules"))
        val text = rules
        if (text == null) {
            Note(tr("This list has {0} rules, too many to edit here.", remember(draft.list) { draft.list.count }))
        } else {
            if (from == null) RuleVersion(
                model, text,
                blocked = name?.let { config.policiesUsing(it) }?.firstOrNull { !it.isHiss }?.let {
                    tr("The policy \u201c{0}\u201d uses this list and has rules in version 1, so the list has to stay in version 1. Change the policy to version 2 first.", it.name)
                },
                busy = converting,
                setBusy = { converting = it },
                convert = {
                    val made = model.convertRules(emptyList(), text, allTraffic = false, lists = false)
                    if (knowsOneText) made.upgraded(model.upgradeRules(made.text, "")) else made
                },
                upgrade = { model.upgradeRules(text, "").let { it.copy(lost = 0, changed = it.lost) } },
                onConverted = { conversion = it },
                onText = {
                    if (isHiss(it)) beforeHiss = BeforeHiss("", text, "", it)
                    rules = it
                },
                before = beforeHiss?.let { was ->
                    {
                        rules = was.rules
                        beforeHiss = null
                    }
                },
                loses = beforeHiss?.isUntouched("", text) == false,
            )
            if (isOneText(text)) OpensHttps(text, check)
            RuleEditor(model = model, text = text, onChange = { rules = it }, mode = RULES_SITES, label = tr("Rules"), placeholder = "example.com", onCheck = { check = it }, readOnly = from != null || converting)
            Note(remember(text) { RuleText.summary(RuleText.parse(text, RULES_SITES)) })
        }
        draft.note?.let { Note(it) }
        if (text?.let { isHiss(it) } ?: draft.list.isHiss) {
            HissHelp()
            if (text?.let { isOneText(it) } ?: isOneText(draft.list.domains)) {
                Note(tr("A list can have MITM rules too: a line @place mitm { begins a block of them, and a line with only } ends it. Each policy asks you before it uses them."))
            }
        }
        else Note(tr("One rule per line, as in a policy: example.com a site and its subdomains, asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment."))
    }
}
