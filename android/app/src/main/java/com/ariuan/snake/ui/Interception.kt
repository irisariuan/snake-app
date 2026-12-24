@file:OptIn(ExperimentalMaterial3Api::class)

package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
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
import androidx.compose.ui.text.style.TextOverflow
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
import com.ariuan.snake.Editing
import com.ariuan.snake.Exchange
import com.ariuan.snake.Interception
import com.ariuan.snake.InterceptionStatus
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.RULES_APPS
import com.ariuan.snake.RULES_INTERCEPT
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.bytesText
import com.ariuan.snake.controlsShown
import com.ariuan.snake.intercepting
import com.ariuan.snake.intercepts
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.sentence
import com.ariuan.snake.tr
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
import org.json.JSONObject

/** Runs read again and again while the page is on screen. */
@Composable
private fun Polling(every: Long, read: suspend () -> Unit) {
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

/** What the interception page shows beside the settings. Main thread only. */
private class InterceptionState(private val model: AppModel) {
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
            if (a != null && !model.demo) {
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

/** HTTPS interception on this phone: the sites, the certificate and the content rules. */
@Composable
internal fun InterceptionPage(model: AppModel, config: Config, snackbar: SnackbarHostState, open: (Editing) -> Unit, onDone: () -> Unit) {
    val state = remember { InterceptionState(model) }
    val scope = rememberCoroutineScope()
    val m = config.intercepts
    var renewing by remember { mutableStateOf(false) }
    Polling(2000) { state.read() }

    // Shown at once; a refusal undoes it with a message (AppModel.save).
    fun change(edit: (Interception) -> Interception) {
        val c = model.config.value
        model.save(c.intercepting(edit(c.intercepts)))
    }

    EditorPage(tr("HTTPS interception"), snackbar, canSave = false, onSave = null, onBack = onDone) {
        SwitchRow(tr("Intercept HTTPS"), tr("Snake opens the secure connections to the sites you list, so that you can look into them and change them."), m.on) { on -> change { it.copy(on = on) } }
        (state.status?.problem?.ifEmpty { null } ?: state.problem)?.let { WarningLine(it) }
        Note(tr("Between the app and Snake the connection is secured with a certificate that only this phone has, and between Snake and the site with the site\u2019s own. Snake checks that one against the certificates that Android trusts, and does not look up whether it was revoked."))

        state.authority?.let { a -> Certificate(model, a, state.installed, state.renewing) { renewing = true } }

        SectionTitle(tr("What is opened"))
        val knowsRules = knows(model, "mitm_rules")
        Group { GroupItem(index = 0, count = 1, title = tr("Sites"), supporting = m.sitesText, onClick = if (knowsRules) ({ open(Editing.OfInterceptedSites) }) else null) }
        if (!knowsRules) Note(tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        SwitchRow(tr("Only open sites that support ECH"), tr("ECH hides a site\u2019s name from the network. On: listed sites without ECH are left alone, so your rules do nothing for them. Off: they are opened too, and their name stays visible to the network as usual."), m.echOnly) { on -> change { it.copy(echOnly = on) } }
        SwitchRow(tr("Block apps that refuse the certificate"), tr("Off: their connections to the site go on unopened."), m.blockRefused) { on -> change { it.copy(blockRefused = on) } }

        SectionTitle(tr("Content rules"))
        Group {
            m.rules.forEachIndexed { i, r ->
                GroupItem(
                    index = i, count = m.rules.size + 1, title = r.title, supporting = r.detail,
                    trailing = { Switch(checked = !r.disabled, onCheckedChange = { on -> change { it.withRule(r.copy(disabled = !on), r) } }) },
                    onClick = { open(Editing.OfContentRule(i)) },
                )
            }
            GroupItem(index = m.rules.size, count = m.rules.size + 1, title = tr("Add a content rule"), onClick = { open(Editing.OfContentRule(null)) })
        }
        Note(tr("Look for a text in what apps send and sites answer, and record, block or replace it."))
        Group { GroupItem(index = 0, count = 1, title = tr("Live traffic"), supporting = tr("The requests to these sites, as they happen."), onClick = { open(Editing.OfLiveTraffic()) }) }

        val list = state.status?.list.orEmpty()
        if (list.isNotEmpty()) {
            SectionTitle(tr("Not intercepted"))
            Group {
                list.forEachIndexed { i, p ->
                    GroupItem(
                        index = i, count = list.size, title = (if (p.app.isEmpty()) "" else model.label(p.app) + " \u00b7 ") + p.name,
                        supporting = (if (p.blocked) tr("Blocked") else tr("Left alone")) + " \u00b7 " + sentence(p.reason),
                    )
                }
            }
            Note(tr("Some apps accept only their own site\u2019s certificate, so nothing can open their connections. Snake tries again after a while."))
            OutlinedButton(onClick = { scope.launch { state.askAgain() } }) { Text(tr("Ask again")) }
        }
    }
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

    SectionTitle(tr("Certificate"))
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
    Note(tr("Firefox needs one more step. In its settings, open \u201cAbout Firefox\u201d, tap the logo five times and go back. Then open \u201cSecret Settings\u201d, turn on \u201cUse third party CA certificates\u201d and restart Firefox. If it is listed below as left alone, choose \u201cAsk again\u201d."))
}

private fun Instant.day(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

private fun Instant.clock(): String = atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.MEDIUM))

/** A box for names, addresses and patterns: nothing typed is changed. */
@Composable
private fun TypedField(label: String, value: String, placeholder: String = "", lines: Int = 1, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = if (placeholder.isEmpty()) null else { { Text(placeholder) } },
        minLines = lines,
        textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii.takeIf { lines > 1 } ?: KeyboardType.Text),
        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
    )
}

/** The rules for which sites are opened, and what is done with their traffic. */
@Composable
internal fun InterceptedSitesEditor(model: AppModel, config: Config, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val base = rememberDraft(model.drafts, "intercepted.base") { config.intercepts.list }
    var text by rememberDraft(model.drafts, "intercepted") { config.intercepts.list.joinToString("\n") }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    val save: () -> Unit = save@{
        complaint = rulesProblem(tr("Sites"), RULES_INTERCEPT, text, check)
        if (complaint != null) return@save
        val c = model.config.value
        if (!model.unchanged(base, c.intercepts.list)) return@save
        model.save(c.intercepting(c.intercepts.withList(text)), edit = Editing.OfInterceptedSites)
        onDone()
    }
    EditorPage(tr("Sites"), snackbar, canSave = true, onSave = save, onBack = onDone) {
        complaint?.let { WarningLine(it) }
        RuleEditor(model = model, text = text, onChange = { text = it }, mode = RULES_INTERCEPT, label = tr("Sites"), placeholder = "example.com", onCheck = { check = it })
        Note(tr("One site per line. A name covers its subdomains too, * is every site, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
        Note(tr("A command in front says what to do with a site\u2019s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, and remove: takes a text out. * behind a command is every site that other lines open."))
    }
}

/** A content rule. index null: a new one. */
@Composable
internal fun ContentRuleEditor(model: AppModel, config: Config, index: Int?, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = index?.let { config.intercepts.rules.getOrNull(it) }
    val base = rememberDraft(model.drafts, "content.base") { original }
    var rule by rememberDraft(model.drafts, "content") { original ?: ContentRule() }
    var sites by rememberDraft(model.drafts, "content.sites") { rule.sites.joinToString("\n") }
    var apps by rememberDraft(model.drafts, "content.apps") { rule.appsText }
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    var complaint by remember { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf(false) }

    /** The rule as it is saved now, unless it was changed elsewhere (said once). */
    fun known(): Boolean = model.unchanged(base, base.value?.takeIf { it in model.config.value.intercepts.rules })

    val save: () -> Unit = save@{
        if (!known()) return@save
        complaint = rulesProblem(tr("Apps"), RULES_APPS, apps, check) ?: ContentRule.appsProblem(apps)
        if (complaint != null) return@save
        val c = model.config.value
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(c.intercepting(c.intercepts.withRule(rule.tidied(sites, apps), base.value)), edit = Editing.OfContentRule(index))
        onDone()
    }

    EditorPage(if (index == null) tr("New content rule") else tr("Content rule"), snackbar, canSave = rule.pattern.isNotEmpty(), onSave = save, onBack = onDone) {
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
        Note(tr("One per line, also with a path: example.com/shop. Empty: every site that is intercepted. A rule does not add a site to those."))

        SectionTitle(tr("Apps"))
        RuleEditor(model = model, text = apps, onChange = { apps = it }, mode = RULES_APPS, label = tr("Apps"), placeholder = "app:id:com.example.app", onCheck = { check = it })
        Note(tr("One app: rule per line, as in a policy. Empty: every app."))

        if (index != null) OutlinedButton(onClick = { deleting = true }, modifier = Modifier.padding(top = 12.dp)) { Text(tr("Delete")) }
    }
    if (deleting) {
        AlertDialog(
            onDismissRequest = { deleting = false },
            title = { Text(tr("Delete the content rule \u201c{0}\u201d?", (base.value ?: rule).title)) },
            confirmButton = {
                TextButton(onClick = {
                    deleting = false
                    if (known()) {
                        val c = model.config.value
                        base.value?.let { old -> model.save(c.intercepting(c.intercepts.copy(rules = c.intercepts.rules - old))) }
                        onDone()
                    }
                }) { Text(tr("Delete")) }
            },
            dismissButton = { TextButton(onClick = { deleting = false }) { Text(tr("Cancel")) } },
        )
    }
}

/** The live view of what goes through intercepted connections. Main thread only. */
private class LiveState(private val model: AppModel) {
    var live by mutableStateOf(LiveTraffic())
        private set
    var problem by mutableStateOf<String?>(null)
        private set

    /** What the person chose and the core has not answered yet. */
    private var wanted by mutableStateOf<Boolean?>(null)
    private var sending = false

    /** Counts what the person did: an answer asked for before is dropped. */
    private var turn = 0

    val keepsContent: Boolean get() = wanted ?: live.content

    suspend fun read() {
        val mine = turn
        val after = live.seq
        outcomeOf { withContext(Dispatchers.Default) { LiveTraffic.parse(model.mitm("GET", "/live?after=$after")) } }
            .onSuccess {
                if (mine == turn) {
                    live = live.adding(it, after)
                    problem = null
                }
            }
            .onFailure { if (mine == turn) problem = it.reason }
    }

    /** Empties the list at once; it comes back with a message when the core refuses. */
    suspend fun clear() {
        turn++
        val was = live
        live = was.copy(events = emptyList())
        outcomeOf { LiveTraffic.parse(model.mitm("DELETE", "/live")) }
            .onSuccess { live = live.copy(seq = maxOf(live.seq, it.seq)) }
            .onFailure {
                live = live.copy(events = was.events)
                model.message.value = it.reason
            }
        turn++
    }

    /** Of several quick choices the last counts. */
    suspend fun keepContent(on: Boolean) {
        wanted = on
        if (sending) return
        sending = true
        while (true) {
            val w = wanted ?: break
            val got = outcomeOf { LiveTraffic.parse(model.mitm("PUT", "/live", JSONObject().put("content", w))) }
            turn++
            got.onSuccess { live = live.copy(content = it.content) }.onFailure { model.message.value = it.reason }
            if (got.isFailure || wanted == w) break
        }
        wanted = null
        sending = false
    }
}

/** What goes through intercepted connections, the newest first. It is read while the page is open. */
@Composable
internal fun LiveTrafficPage(model: AppModel, config: Config, snackbar: SnackbarHostState, open: Long?, onDone: () -> Unit) {
    val state = remember { LiveState(model) }
    val scope = rememberCoroutineScope()
    var shown by remember { mutableStateOf<Exchange?>(null) }
    Polling(1000) { state.read() }
    if (open != null) {
        LaunchedEffect(open) {
            state.keepContent(true)
            shown = Exchange(open)
        }
    }
    val newest = remember(state.live) { state.live.events.asReversed() }

    BackHandler { onDone() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(tr("Live traffic")) },
                navigationIcon = { IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) } },
                actions = { TextButton(onClick = { scope.launch { state.clear() } }, enabled = newest.isNotEmpty()) { Text(tr("Clear")) } },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        LazyColumn(modifier = Modifier.padding(padding).fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 32.dp)) {
            item(key = "content") {
                Column(Modifier.padding(bottom = 12.dp)) {
                    SwitchRow(tr("Keep headers and bodies"), tr("The start of each body, in memory only. They can hold passwords."), state.keepsContent) { on ->
                        scope.launch { state.keepContent(on) }
                    }
                    val why = state.problem
                    if (why != null) {
                        WarningLine(why)
                    } else if (newest.isEmpty()) {
                        Note(
                            if (config.intercepts.on) tr("Nothing yet. Open one of the sites in an app: its requests appear here while this page is open.")
                            else tr("HTTPS interception is off."),
                        )
                    }
                }
            }
            itemsIndexed(newest, key = { _, e -> e.id }) { i, e ->
                GroupItem(
                    index = i, count = newest.size, title = "${e.method} ${e.host}${e.path}".controlsShown().take(300),
                    supporting = e.detail(if (e.app.isEmpty()) "" else model.label(e.app)),
                    modifier = Modifier.padding(bottom = 2.dp),
                    onClick = { shown = e },
                )
            }
        }
    }
    shown?.let { e -> ExchangeDetails(model, e) { shown = null } }
}

private const val LIVE_PREFS = "live"
private const val SHOW_RAW = "raw"

/** One request and its answer. */
@Composable
private fun ExchangeDetails(model: AppModel, from: Exchange, onClose: () -> Unit) {
    var e by remember(from.id) { mutableStateOf(from) }
    var problem by remember(from.id) { mutableStateOf<String?>(null) }
    // The list has no headers and bodies; and it may not be over.
    LaunchedEffect(from.id) {
        do {
            outcomeOf { withContext(Dispatchers.Default) { Exchange.parse(model.mitm("GET", "/live/${from.id}?parsed=1")) } }
                .onSuccess { e = it }
                .onFailure {
                    problem = it.reason
                    return@LaunchedEffect
                }
            if (!e.done) delay(1000)
        } while (!e.done)
    }
    val rows = buildList {
        add(tr("Address") to "${e.method} ${e.address}".controlsShown())
        if (e.app.isNotEmpty()) add(tr("App") to model.label(e.app))
        e.time?.let { add(tr("Time") to it.clock()) }
        add(tr("Answer") to e.outcome)
        if (e.error.isNotEmpty()) add(tr("Problem") to sentence(e.error).controlsShown())
        add(tr("Sent") to bytesText(e.sent))
        add(tr("Received") to bytesText(e.received))
        if (e.matches.isNotEmpty()) add(tr("Content rules") to e.matches.joinToString("\n") { it.rule + " \u00b7 " + if (it.count == 1) tr("1 match") else tr("{0} matches", it.count) })
    }
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(LIVE_PREFS, Context.MODE_PRIVATE) }
    var raw by remember { mutableStateOf(prefs.getBoolean(SHOW_RAW, false)) }
    val dark = isSystemInDarkTheme()
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
        title = { Text(e.host.controlsShown(), maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = {
            SelectionContainer {
                // Lazy: a body can have thousands of lines.
                LazyColumn(Modifier.fillMaxWidth()) {
                    problem?.let { item { WarningLine(it) } }
                    items(rows) { (title, value) -> NamedText(title) { Text(value, style = MaterialTheme.typography.bodyMedium) } }
                    exchangeContents(e, dark, raw) {
                        raw = it
                        prefs.edit { putBoolean(SHOW_RAW, it) }
                    }
                }
            }
        },
    )
}
