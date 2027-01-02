package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Authority
import com.ariuan.snake.CONTENT_BLOCK
import com.ariuan.snake.CONTENT_REPLACE
import com.ariuan.snake.Config
import com.ariuan.snake.ContentRule
import com.ariuan.snake.Interception
import com.ariuan.snake.InterceptionStatus
import com.ariuan.snake.Policy
import com.ariuan.snake.RULES_APPS
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.controlsShown
import com.ariuan.snake.intercepting
import com.ariuan.snake.intercepts
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.sentence
import com.ariuan.snake.tr
import com.ariuan.snake.shownListName
import com.ariuan.snake.updatesWaiting
import com.ariuan.snake.waitingForYes
import com.ariuan.snake.withContent
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Runs read again and again while the page is on screen. */
@Composable
internal fun Polling(every: Long, read: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                read()
                delay(every)
            }
        }
    }
}

/** What interception does on this phone, beside its settings. looksInStore: also whether the certificate is installed. Main thread only. */
internal class InterceptionState(private val model: AppModel, private val looksInStore: Boolean) {
    var status by mutableStateOf<InterceptionStatus?>(null)
        private set
    var authority by mutableStateOf<Authority?>(null)
        private set

    /** The certificate is in Android's store (null: not looked yet). */
    var installed by mutableStateOf<Boolean?>(null)
        private set
    var problem by mutableStateOf<String?>(null)
        private set
    var renewing by mutableStateOf(false)
        private set

    /** Counts what the person did: an answer asked for before is dropped. */
    private var turn = 0

    suspend fun read() {
        val mine = turn
        outcomeOf {
            val s = InterceptionStatus.parse(model.mitm("GET"))
            if (mine != turn) return@outcomeOf
            status = s
            problem = null
            val ca = s.ca
            if (ca == null) {
                authority = null
                installed = null
                return@outcomeOf
            }
            var a = authority
            if (a?.info?.fingerprint != ca.fingerprint) {
                a = Authority.parse(model.mitm("GET", "/ca"))
                if (mine != turn) return@outcomeOf
                authority = a
                installed = null
            }
            if (looksInStore && a != null && !model.demo) {
                val there = inStore(a)
                if (mine == turn) installed = there
            }
        }.onFailure { if (mine == turn) problem = it.reason }
    }

    /** Shows an empty list at once; it comes back with a message when the core refuses. */
    suspend fun askAgain() {
        turn++
        val was = status
        status = was?.copy(list = emptyList())
        outcomeOf { InterceptionStatus.parse(model.mitm("DELETE", "/passed")) }
            .onSuccess { status = it }
            .onFailure {
                status = was
                model.message.value = it.reason
            }
        turn++
    }

    suspend fun renew() {
        renewing = true
        turn++
        outcomeOf { Authority.parse(model.mitm("POST", "/ca")) }
            .onSuccess {
                authority = it
                installed = null
                status = status?.copy(ca = it.info, list = emptyList())
            }
            .onFailure { model.message.value = it.reason }
        turn++
        renewing = false
    }

    private suspend fun inStore(a: Authority): Boolean = withContext(Dispatchers.IO) {
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(a.der.inputStream())
        // Android's own certificates and those the person installed.
        KeyStore.getInstance("AndroidCAStore").apply { load(null) }.getCertificateAlias(cert) != null
    }
}

/**
 * HTTPS interception on this phone, a part of the settings: the switch, how it
 * works and the certificate. Which sites are opened and the content rules are
 * in the policies. title: goes on its heading.
 */
@Composable
internal fun InterceptionSettings(model: AppModel, config: Config, title: Modifier = Modifier) {
    val state = remember { InterceptionState(model, looksInStore = true) }
    val scope = rememberCoroutineScope()
    val m = config.intercepts
    var renewing by remember { mutableStateOf(false) }
    Polling(2000) { state.read() }

    // Shown at once; a refusal undoes it with a message (AppModel.save).
    fun change(edit: (Interception) -> Interception) {
        val c = model.config.value
        model.save(c.intercepting(edit(c.intercepts)))
    }

    SectionTitle(tr("HTTPS interception"), title)
    SwitchRow(tr("Intercept HTTPS"), tr("Snake opens the secure connections to the sites in the MITM rules of your policies, so that you can look into them and change them."), m.on) { on -> change { it.copy(on = on) } }
    (state.status?.problem?.ifEmpty { null } ?: state.problem)?.let { WarningLine(it) }
    if (m.on) {
        Note(tr("Between the app and Snake the connection is secured with a certificate that only this phone has, and between Snake and the site with the site\u2019s own. Snake checks that one against the certificates that Android trusts, and does not look up whether it was revoked."))
        if (m.echOnly) {
            Note(tr("Snake opens only sites whose name can be hidden, because of an earlier setting. All listed sites can be opened now."))
            OutlinedButton(onClick = { change { it.copy(echOnly = false) } }) { Text(tr("Open all listed sites")) }
        }
        SwitchRow(tr("Upgrade connections to ECH"), tr("Snake hides the site\u2019s name from the network (ECH) where the site can do that, also when the app does not. Off: the name goes on as the app sent it. This never changes which sites are opened."), !m.echAsSent, enabled = !m.echOnly) { on -> change { it.copy(echAsSent = !on) } }
        SwitchRow(tr("Open sites that apps hide (experimental)"), tr("Some browsers hide which site they connect to (ECH), and Snake leaves those connections alone. On: the sites in the MITM rules of your policies are opened then too, and Snake itself hides their name from the network. Snake does not look into other sites, and their names stay hidden. Now and then a site may not load for a few minutes.") + " " + tr("A browser that uses its own encrypted DNS must first have accepted Snake\u2019s certificate at another of these sites, each time Snake starts."), m.openEch) { on -> change { it.copy(openEch = on) } }
        SwitchRow(tr("Block apps that refuse the certificate"), tr("Off: their connections to the site go on unopened."), m.blockRefused) { on -> change { it.copy(blockRefused = on) } }
        val knowsUnseen = knows(model, "mitm_requests")
        SwitchRow(tr("Capture in background"), if (knowsUnseen) tr("Snake notes the newest requests to these sites also while Activity is closed. It keeps their full address, which can hold private codes, the app and the result in memory only. Off: requests are noted only while Activity is open.") else olderText(), m.onlyWatched != true, enabled = knowsUnseen) { on -> change { it.copy(onlyWatched = !on) } }
        val knowsKept = knows(model, "keep_bodies")
        Column(Modifier.padding(horizontal = 16.dp)) {
            Text(tr("Keep of each body"), style = MaterialTheme.typography.titleMedium)
            Text(
                if (knowsKept) tr("How much of each request and answer is kept while live traffic is on. Small pictures are kept whole.") else tr("The Snake that runs the policies is older and would not keep this. Update it first."),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Choice(m.keptChoices, m.keepBodies ?: 0L, enabled = knowsKept) { most -> change { it.copy(keepBodies = most) } }
        }
        Note(tr("The requests to these sites are in Activity. Switch on Live traffic there to see their headers and bodies too."))
        if ((m.keepBodies ?: 0L) != 0L) Note(tr("Larger bodies go to files on this device that other users and apps cannot read. Snake deletes them when you clear the requests or switch live traffic off, and when it stops. It leaves 1 GB of the storage free."))
    }
    // Also while it is off: what comes in then is used once it is on.
    val knowsAccept = knows(model, "mitm_accept")
    SwitchRow(tr("Accept incoming MITM rules"), if (knowsAccept) tr("On: new versions of MITM rule lists from their web address, and new redirect: rules from a router that this device follows are used at once. So whoever can change those can have Snake read and change more of your traffic without asking you. Off: they wait for your yes. What waits already needs your yes in any case. This switch counts for this device only.") else olderText(), m.acceptIncoming == true, enabled = knowsAccept) { on -> change { it.copy(acceptIncoming = on) } }
    // Off, there is only something to do while it is still installed.
    state.authority?.let { a -> if (m.on || state.installed == true) Certificate(model, a, state.installed, state.renewing) { renewing = true } }
    if (renewing) {
        AlertDialog(
            onDismissRequest = { renewing = false },
            title = { Text(tr("Make a new certificate?")) },
            text = { Text(tr("The one there is stops working at once: remove it in Android\u2019s settings, then install the new one.")) },
            confirmButton = {
                TextButton(onClick = {
                    renewing = false
                    scope.launch { state.renew() }
                }) { Text(tr("Make a new certificate")) }
            },
            dismissButton = { TextButton(onClick = { renewing = false }) { Text(tr("Cancel")) } },
        )
    }
}

/** What the Policies page says about interception rules that need the person: only there until that is done. A tap leads to the question. */
@Composable
internal fun InterceptionNotices(config: Config, onPolicy: (Int) -> Unit, onUpdate: (String) -> Unit) {
    fun named(p: Policy) = p.name.ifEmpty { tr("Policy {0}", p.id) }
    val waiting = config.waitingForYes
    if (waiting.isNotEmpty()) Leading(tr("Interception rules wait for your yes in these policies: {0}.", waiting.joinToString { named(it) }), waiting, ::named) { onPolicy(it.id) }
    val updates = config.updatesWaiting
    if (updates.isNotEmpty()) Leading(tr("These MITM rule lists have a new version that waits for your yes on the Rule Lists page: {0}.", updates.joinToString { shownListName(it) }), updates, ::shownListName, onUpdate)
}

/** A notice that leads to what it names. With several, a menu asks which. */
@Composable
private fun <T> Leading(text: String, to: List<T>, named: (T) -> String, open: (T) -> Unit) {
    var choosing by remember { mutableStateOf(false) }
    Box {
        NoticeLine(text) { to.singleOrNull()?.let(open) ?: run { choosing = true } }
        DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
            to.forEach {
                DropdownMenuItem(text = { Text(named(it)) }, onClick = {
                    choosing = false
                    open(it)
                })
            }
        }
    }
}

/** The sites whose connections are left alone since a certificate was refused, for the Activity page: one row that opens. */
@Composable
internal fun LeftAlone(model: AppModel, state: InterceptionState, opened: Boolean, onOpen: (Boolean) -> Unit) {
    val list = state.status?.list.orEmpty()
    if (list.isEmpty()) return
    val scope = rememberCoroutineScope()
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        val count = if (opened) list.size + 1 else 1
        Group {
            GroupItem(
                index = 0, count = count, title = tr("Not intercepted") + " (${list.size})",
                trailing = { Icon(if (opened) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = if (opened) tr("Close") else tr("Open")) },
                onClick = { onOpen(!opened) },
            )
            if (opened) list.forEachIndexed { i, p ->
                GroupItem(
                    index = i + 1, count = count, title = (if (p.app.isEmpty()) "" else model.label(p.app) + " \u00b7 ") + p.name,
                    supporting = (if (p.blocked) tr("Blocked") else tr("Left alone")) + " \u00b7 " + sentence(p.reason),
                )
            }
        }
        if (opened) {
            Note(tr("Some apps accept only their own site\u2019s certificate, so nothing can open their connections. Snake tries again after a while."))
            OutlinedButton(onClick = { scope.launch { state.askAgain() } }) { Text(tr("Ask again")) }
        }
    }
}

/**
 * The certificate and how Android is told to accept it. Since Android 11
 * no app can install one or ask for it: the person does it in the
 * settings, from a file.
 */
@Composable
private fun Certificate(model: AppModel, a: Authority, installed: Boolean?, busy: Boolean, onRenew: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    fun write(to: Uri) {
        scope.launch {
            outcomeOf {
                withContext(Dispatchers.IO) {
                    (context.contentResolver.openOutputStream(to, "wt") ?: throw Exception(tr("the file cannot be written"))).use { it.write(a.der) }
                }
            }
                .onSuccess { model.message.value = tr("Saved. Now install it in Android\u2019s settings.") }
                .onFailure { model.message.value = it.reason }
        }
    }
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/x-x509-ca-cert")) { uri -> if (uri != null) write(uri) }

    fun opening(problem: String, open: () -> Unit) {
        try {
            open()
        } catch (e: ActivityNotFoundException) {
            model.message.value = problem
        }
    }

    SectionTitle(tr("Certificate for HTTPS interception"))
    val about = listOfNotNull(a.info.subject, a.info.notAfter?.let { tr("valid until {0}", it.day()) }).joinToString(" \u00b7 ")
    Group {
        GroupItem(
            index = 0, count = 1,
            title = when (installed) {
                true -> tr("The certificate is installed")
                false -> tr("The certificate is not installed yet")
                null -> tr("Certificate")
            },
            supporting = about,
        )
    }
    if (installed != true) {
        Note(tr("1. Save the certificate as a file.\n2. Open Android\u2019s settings, search there for \u201cCA certificate\u201d and install that file. Android warns you first."))
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(onClick = { opening(tr("This device has no app that picks files.")) { saver.launch("snake-ca.crt") } }) { Text(tr("Save the certificate")) }
        OutlinedButton(onClick = { opening(tr("Android\u2019s settings could not be opened.")) { context.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS)) } }) { Text(tr("Open settings")) }
        TextButton(onClick = onRenew, enabled = !busy) { Text(tr("New certificate\u2026")) }
    }
    Note(tr("Most Android apps accept only the certificates that come with Android, even when this one is installed. Snake leaves them alone, unless you have it block them. Some browsers accept it. Its key never leaves this phone. To stop trusting it, remove it among the user\u2019s trusted credentials in Android\u2019s settings."))
    Note(tr("Firefox needs one more step. In its settings, open \u201cAbout Firefox\u201d, tap the logo five times and go back. Then open \u201cSecret Settings\u201d, turn on \u201cUse third party CA certificates\u201d and restart Firefox. If Activity then lists it under \u201cNot intercepted\u201d, choose \u201cAsk again\u201d there."))
}

private fun Instant.day(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

internal fun Instant.clock(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.MEDIUM))

/** A box for names, addresses and patterns: nothing typed is changed. */
@Composable
internal fun TypedField(label: String, value: String, placeholder: String = "", lines: Int = 1, colours: VisualTransformation = VisualTransformation.None, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = if (placeholder.isEmpty()) null else { { Text(placeholder) } },
        minLines = lines,
        visualTransformation = colours,
        textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii.takeIf { lines > 1 } ?: KeyboardType.Text),
        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
    )
}

/** The content rules of a policy, in its MITM tab. They are saved with it. open: the editor of one (null: a new one). */
@Composable
internal fun ContentRules(model: AppModel, p: Policy, locked: Boolean, open: (Int?) -> Unit, set: (Policy) -> Unit) {
    val known = knows(model, "policy_content")
    val may = known && !locked
    SectionTitle(tr("Content rules"))
    Group {
        p.content.forEachIndexed { i, r ->
            GroupItem(
                index = i, count = p.content.size + 1, title = r.title.take(200).controlsShown(), supporting = r.detail,
                trailing = { Switch(checked = !r.disabled, enabled = may, onCheckedChange = { on -> set(p.withContent(r.copy(disabled = !on), i)) }) },
                onClick = if (may) ({ open(i) }) else null,
            )
        }
        GroupItem(index = p.content.size, count = p.content.size + 1, title = tr("Add a content rule"), onClick = if (may) ({ open(null) }) else null)
    }
    Note(if (known) tr("Look for a text in what apps send and the sites above answer, and record, block or replace it. These rules open no site by themselves.") else olderText())
}

/** The names of what a content rule's editor keeps in the drafts. */
private val contentDrafts = listOf("content", "content.sites", "content.apps", "content.first")

/** A content rule of the policy being edited. original null: a new one. save and delete change that policy, which saves them. */
@Composable
internal fun ContentRuleEditor(model: AppModel, original: ContentRule?, snackbar: SnackbarHostState, save: (ContentRule) -> Unit, delete: () -> Unit, onDone: () -> Unit) {
    var rule by rememberDraft(model.drafts, "content") { original ?: ContentRule() }
    var sites by rememberDraft(model.drafts, "content.sites") { rule.sites.joinToString("\n") }
    var apps by rememberDraft(model.drafts, "content.apps") { rule.appsText }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf(false) }

    val leave: () -> Unit = {
        contentDrafts.forEach(model.drafts::remove)
        onDone()
    }
    val done: () -> Unit = done@{
        complaint = rulesProblem(tr("Apps"), RULES_APPS, apps, check) ?: ContentRule.appsProblem(apps)
        if (complaint != null) return@done
        save(rule.tidied(sites, apps))
        leave()
    }

    EditorPage(if (original == null) tr("New content rule") else tr("Content rule"), snackbar, canSave = rule.pattern.isNotEmpty(), onSave = done, onBack = leaving(model.drafts, "content", { listOf(rule, sites, apps) }, leave)) {
        complaint?.let { WarningLine(it) }
        OutlinedTextField(
            value = rule.name,
            onValueChange = { rule = rule.copy(name = it) },
            label = { Text(tr("Name (optional)")) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        SectionTitle(tr("Look at"))
        Choice(ContentRule.directions.map { it to ContentRule.directionText(it) }, rule.direction) { rule = rule.towards(it) }
        Choice(ContentRule.places(rule.direction).map { it to ContentRule.whereText(it) }, rule.where) { rule = rule.copy(where = it) }
        TypedField(tr("Text to look for"), rule.pattern) { rule = rule.copy(pattern = it) }
        SwitchRow(
            tr("Regular expression"),
            if (rule.regex) tr("As in Go (RE2). (?i) at the start ignores upper and lower case.") else tr("Upper and lower case count the same."),
            rule.regex,
        ) { rule = rule.copy(regex = it) }

        SectionTitle(tr("When it is found"))
        Choice(ContentRule.actions.map { it to ContentRule.actionText(it) }, rule.action) { rule = rule.copy(action = it) }
        if (rule.action == CONTENT_REPLACE) TypedField(tr("Replace with"), rule.replace) { rule = rule.copy(replace = it) }
        Note(
            when (rule.action) {
                CONTENT_BLOCK -> tr("The request is stopped, and the app gets an answer that says so.")
                CONTENT_REPLACE -> tr("Every match is replaced. With a regular expression, $1 stands for its first group. An answer that arrives bit by bit reaches the app with a small delay.")
                else -> tr("The request is marked in the live traffic. Nothing is changed.")
            },
        )

        TypedField(tr("Sites"), sites, "example.com/shop", lines = 3) { sites = it }
        Note(tr("One per line, also with a path: example.com/shop. Empty: every site that the policy opens. A rule does not add a site to those."))

        SectionTitle(tr("Apps"))
        RuleEditor(model = model, text = apps, onChange = { apps = it }, mode = RULES_APPS, label = tr("Apps"), placeholder = "app:id:com.example.app", onCheck = { check = it })
        Note(tr("One app: rule per line, as in a policy. Empty: every app."))

        if (original != null) OutlinedButton(onClick = { deleting = true }, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Delete")) }
    }
    if (deleting) {
        AlertDialog(
            onDismissRequest = { deleting = false },
            title = { Text(tr("Delete the content rule \u201c{0}\u201d?", (original ?: rule).title.take(200).controlsShown())) },
            confirmButton = {
                TextButton(onClick = {
                    deleting = false
                    delete()
                    leave()
                }) { Text(tr("Delete")) }
            },
            dismissButton = { TextButton(onClick = { deleting = false }) { Text(tr("Cancel")) } },
        )
    }
}
