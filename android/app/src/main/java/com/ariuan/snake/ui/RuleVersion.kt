package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedButton
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHostState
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
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Conversion
import com.ariuan.snake.FEATURE_HISS
import com.ariuan.snake.FEATURE_ONE_TEXT
import com.ariuan.snake.HISS_HEAD
import com.ariuan.snake.HISS_LANGUAGE
import com.ariuan.snake.ONE_TEXT_HEAD
import com.ariuan.snake.Problem
import com.ariuan.snake.RULES_INTERCEPT
import com.ariuan.snake.RULES_SITES
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.controlsShown
import com.ariuan.snake.hissRules
import com.ariuan.snake.isHiss
import com.ariuan.snake.isOneText
import com.ariuan.snake.mitmPart
import com.ariuan.snake.opensSites
import com.ariuan.snake.saysSomething
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.said
import com.ariuan.snake.tr
import com.ariuan.snake.withoutHead
import kotlinx.coroutines.launch

/**
 * The choice between the two versions of the rule language, for the rules of a
 * policy or of a rule list. To version 2 the core converts them, and the person
 * looks at the result first (ConversionPage). There is no way to convert them
 * back: before is what they were, as long as they are not saved.
 */
@Composable
internal fun RuleVersion(
    model: AppModel,
    text: String,
    /** Why these cannot be in version 2 now. */
    blocked: String?,
    /** Something besides the text has to be converted, so also an empty text is. */
    always: Boolean = false,
    /** The text of the policy's MITM tab, which has the same version. */
    tab: String = "",
    /** While the core converts them, they are not to be changed. */
    busy: Boolean,
    setBusy: (Boolean) -> Unit,
    convert: suspend () -> Conversion,
    onConverted: (Conversion) -> Unit,
    /** Rules that need no conversion in either direction. */
    onText: (String) -> Unit,
    before: (() -> Unit)?,
    /** Going back takes away what was typed since. */
    loses: Boolean,
    /** Rules in version 2 in version 2.1, to look at as well; null: not here. */
    upgrade: (suspend () -> Conversion)? = null,
) {
    val hiss = remember(text) { isHiss(text) }
    val known = knows(model, FEATURE_HISS)
    val knowsNewer = knows(model, FEATURE_ONE_TEXT)
    val newer = remember(text) { isOneText(text) }
    val scope = rememberCoroutineScope()
    var asking by rememberSaveable { mutableStateOf(false) }
    val stays = hiss && before == null && remember(text) { text.split("\n").let { hissRules(it).isNotEmpty() || opensSites(it) } }
    val tabStays = hiss && before == null && remember(tab) { isHiss(tab) && hissRules(tab.split("\n")).isNotEmpty() }
    fun making(make: suspend () -> Conversion) {
        setBusy(true)
        scope.launch {
            try {
                outcomeOf { make() }.onSuccess(onConverted).onFailure { model.report(Problem(tr("Could not convert the rules"), it.reason)) }
            } finally {
                setBusy(false)
            }
        }
    }
    SectionTitle(tr("Rule language"))
    Choice(
        listOf(false to tr("Version 1"), true to if (if (hiss) newer else knowsNewer) tr("Version 2.1 (Hiss)") else tr("Version 2 (Hiss)")), hiss,
        enabled = !busy && if (hiss) !stays && !tabStays else known && blocked == null,
    ) { new ->
        when {
            new == hiss -> {}
            new && text.isBlank() && !always -> onText("${if (knowsNewer) ONE_TEXT_HEAD else HISS_HEAD}\n")
            new -> making(convert)
            before == null -> onText(withoutHead(text))
            loses -> asking = true
            else -> before()
        }
    }
    Note(
        when {
            tabStays -> tr("Rules in version 2 cannot be converted back to version 1. To choose version 1, take all of them out first, in the MITM tab too.")
            stays -> tr("Rules in version 2 cannot be converted back to version 1. To choose version 1, take all of them out first.")
            hiss && before != null -> tr("Until you save, version 1 brings back the rules from before. After that they cannot be converted back.")
            hiss -> tr("The first line says that these rules are in version 2.")
            !known -> olderText()
            blocked != null -> blocked
            busy -> tr("Converting the rules\u2026")
            else -> tr("Version 2 reads more easily and can do more, such as conditions and names of your own. Your rules are converted, and you see the result before anything changes.")
        },
    )
    if (upgrade != null && hiss && !newer && knowsNewer) {
        OutlinedButton(enabled = !busy, onClick = { making(upgrade) }) { Text(tr("Change to version 2.1\u2026")) }
        Note(tr("In version 2.1 the MITM rules can stand in the same text. You see the result before anything changes."))
    }
    AboutHiss(model)
    if (asking && before != null) {
        Confirm(tr("Go back to version 1?"), tr("The rules from before come back. What you changed since then is lost."), tr("Go Back"), onClose = { asking = false }, onYes = before)
    }
}

/** What the core made of the rules, to look at before it is used. */
@Composable
internal fun ConversionPage(
    model: AppModel,
    made: Conversion,
    snackbar: SnackbarHostState,
    /** What else to know. */
    also: String? = null,
    onUse: () -> Unit,
    onBack: () -> Unit,
) {
    val notes = remember(made) { made.allNotes }
    var agreed by rememberSaveable { mutableStateOf(false) }
    val newer = remember(made) { isOneText(made.text) }
    RowsPage(if (newer) tr("Rules in version 2.1") else tr("Rules in version 2"), snackbar, onBack, actions = {
        TextButton(onClick = onUse, enabled = made.allLost + made.changed == 0 || agreed) { Text(tr("Use")) }
    }) {
        item {
            Column {
                Note(
                    if (newer) tr("These are your rules in version 2.1. MITM rules stand in the same text, in a block that begins with @place mitm. Nothing changes until you choose Use and then save.")
                    else tr("These are your rules in version 2. Nothing changes until you choose Use and then save."),
                )
                also?.let { Note(it) }
                if (made.allLost > 0) {
                    WarningLine(
                        if (made.allLost == 1) tr("1 rule cannot be said in version 2. It stays only as a comment and no longer does anything. If it blocks something, that opens.")
                        else tr("{0} rules cannot be said in version 2. They stay only as comments and no longer do anything. If they block something, that opens.", made.allLost),
                    )
                }
                if (made.changed > 0) {
                    WarningLine(
                        if (made.changed == 1) tr("1 rule does not mean the same in version 2.1, or cannot be saved as it is. It is named below.")
                        else tr("{0} rules do not mean the same in version 2.1, or cannot be saved as they are. They are named below.", made.changed),
                    )
                }
                if (made.allLost + made.changed > 0) {
                    Row(
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(value = agreed, role = Role.Checkbox, onValueChange = { agreed = it }).padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Checkbox(checked = agreed, onCheckedChange = null)
                        Text(if (made.allLost > 0) tr("Convert without them") else tr("Convert all the same"), modifier = Modifier.padding(start = 12.dp))
                    }
                }
                if (notes.isNotEmpty()) SectionTitle(tr("What is different"))
            }
        }
        items(notes) { ConversionNote(it) }
        item {
            Column {
                SectionTitle(tr("New rules"))
                RuleEditor(model = model, text = made.text, onChange = {}, mode = RULES_SITES, label = tr("Rules"), placeholder = "", readOnly = true)
                made.tab?.let {
                    SectionTitle(tr("New rules in the MITM tab"))
                    RuleEditor(model = model, text = it.text, onChange = {}, mode = RULES_INTERCEPT, label = tr("Sites to intercept"), placeholder = "", readOnly = true)
                }
            }
        }
    }
}

/** What is different in one rule. */
@Composable
private fun ConversionNote(n: Conversion.Note) {
    Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
        if (n.rule.isNotEmpty()) {
            Text(n.rule.take(200).controlsShown(), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace), maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Text(said(n.text), style = MaterialTheme.typography.bodySmall, color = if (n.lost) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A policy in version 2 shows in version 2.1: why, and what is different. */
@Composable
internal fun UpgradedNote(notes: List<Conversion.Note>) {
    Note(tr("This policy is saved in version 2. Here you see it in version 2.1, as one text with its MITM rules in a block. Once you change something and save, it stays like this."))
    if (notes.isNotEmpty()) Folded(tr("What is different")) {
        notes.take(50).forEach { ConversionNote(it) }
        if (notes.size > 50) Note(tr("and {0} more", notes.size - 50))
    }
}

/** How many of the rules in a text of version 2.1 open sites, as the core counted them (check) or as they look. */
@Composable
internal fun OpensHttps(text: String, check: RuleCheck?) {
    val n = check?.mitm ?: remember(text) { mitmPart(text.split("\n")).count(::saysSomething) }
    if (n > 0) Note(if (n == 1) tr("Opens HTTPS: 1 rule") else tr("Opens HTTPS: {0} rules", n))
}

/** Asks before MITM rules of a rule list are used. Nothing happens when it is left. */
@Composable
internal fun AskMitm(title: String, text: String, onClose: () -> Unit, answer: (Boolean) -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = { Text(text, modifier = Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = {
            TextButton(onClick = {
                onClose()
                answer(true)
            }) { Text(tr("Use Them")) }
        },
        dismissButton = {
            Row {
                TextButton(onClick = onClose) { Text(tr("Cancel")) }
                TextButton(onClick = {
                    onClose()
                    answer(false)
                }) { Text(tr("Not Yet")) }
            }
        },
    )
}

/** Leads to the description of the language. */
@Composable
private fun AboutHiss(model: AppModel) {
    val links = LocalUriHandler.current
    TextButton(onClick = {
        try {
            links.openUri(HISS_LANGUAGE)
        } catch (e: IllegalArgumentException) {
            model.message.value = tr("This device has no app that opens web pages.")
        }
    }) { Text(tr("About version 2")) }
}

/** How MITM rules are written in version 2, in short. oneText: they stand in the policy's text. */
@Composable
internal fun HissTabHelp(model: AppModel, oneText: Boolean = false) {
    if (oneText) {
        Note(tr("MITM rules stand in a block of the text above: a line @place mitm { begins it, and a line with only } ends it. A text can have several. All rules outside of them are for connections."))
        Note(tr("In the block, example.com opens a site and its subdomains, and !example.com leaves it alone whatever else is listed. * is every site that this policy takes or its MITM rules name, and ** is every site there is. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
    } else Note(tr("example.com opens a site and its subdomains, and !example.com leaves it alone whatever else is listed. * is every site that this policy takes or this tab names, and ** is every site there is. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
    Folded(tr("How to write commands")) {
        Note(tr("Behind the site, -> says what to do with its traffic:"))
        Text(
            """
            example.com/ads -> drop
            example.com and anywhere contains 'secret' -> drop
            example.com -> record
            example.com -> replace('old', 'new')
            example.com -> set_header('User-Agent', 'Test')
            example.com/api -> fake('not here', status: 404)
            example.com/v1 -> rewrite('/v2')
            example.com/video -> slow(delay: 2s, speed: 50KB)
            """.trimIndent(),
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )
        Note(tr("Conditions narrow a line to some requests: method == POST, status == 404 or param('id') == '1', joined with and. While you type, Snake suggests the words."))
        AboutHiss(model)
    }
}

/** How rules in version 2 are written, in short. */
@Composable
internal fun HissHelp() {
    Note(tr("example.com takes a site and its subdomains, !example.com leaves it out, and example.com -> drop blocks it. Addresses and networks stand among the rules, as 203.0.113.0/24 and AS13335. # begins a note, which is kept."))
}
