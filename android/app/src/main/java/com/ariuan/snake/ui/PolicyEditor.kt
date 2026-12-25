@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.FEATURE_TRY
import com.ariuan.snake.RuleUse
import com.ariuan.snake.adding
import com.ariuan.snake.withPolicyIn
import com.ariuan.snake.profilesForNewPolicy
import com.ariuan.snake.profilesUsing
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PrimaryScrollableTabRow
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ariuan.snake.ACTION_BLOCK
import com.ariuan.snake.ACTION_DIRECT
import com.ariuan.snake.ACTION_TUNNEL
import com.ariuan.snake.ACTION_VIA
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.DNS_ANNOUNCED
import com.ariuan.snake.DnsDraft
import com.ariuan.snake.Editing
import com.ariuan.snake.FALLBACK_BLOCK
import com.ariuan.snake.FALLBACK_TUNNELS
import com.ariuan.snake.FollowDetail
import com.ariuan.snake.InstalledApp
import com.ariuan.snake.Leak
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.NeededSite
import com.ariuan.snake.Policy
import com.ariuan.snake.Rule
import com.ariuan.snake.RuleKind
import com.ariuan.snake.Status
import com.ariuan.snake.appRule
import com.ariuan.snake.controlsShown
import com.ariuan.snake.countries
import com.ariuan.snake.countryName
import com.ariuan.snake.keepingOwn
import com.ariuan.snake.mayEdit
import com.ariuan.snake.packageOfRule
import com.ariuan.snake.followedRouter
import com.ariuan.snake.redirects
import com.ariuan.snake.sameOnRouter
import com.ariuan.snake.savingOwn
import com.ariuan.snake.Problem
import com.ariuan.snake.RULES_APPS
import com.ariuan.snake.RULES_INTERCEPT
import com.ariuan.snake.RULES_SITES
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.RuleText
import com.ariuan.snake.hasMitm
import com.ariuan.snake.intercepts
import com.ariuan.snake.takesNothing
import com.ariuan.snake.typedRule
import com.ariuan.snake.withContent
import com.ariuan.snake.withSites
import com.ariuan.snake.with
import com.ariuan.snake.tr
import com.ariuan.snake.mark
import com.ariuan.snake.mitmLines
import com.ariuan.snake.ruleCounts
import com.ariuan.snake.ruleList
import com.ariuan.snake.said
import androidx.compose.material3.Tab as TabItem
import kotlinx.coroutines.delay

/** The editor's tabs, in order; pictures open one by its name. */
val policyTabs = listOf(mark("Rules"), mark("Away"), mark("Routers"), mark("Leak protection"), mark("MITM"))
private const val LEAK_TAB = 3
private const val MITM_TAB = 4

private const val POLICY_USE = "policy.use"

/** Opens a policy's editor with a rule added that is not saved yet. edit opens an editor, and empties the drafts. */
internal fun openWith(use: RuleUse, drafts: Drafts, edit: (Editing) -> Unit) {
    edit(Editing.OfPolicy(use.policy.id.takeUnless { use.isNew }))
    drafts.state<RuleUse?>(POLICY_USE) { use }
}

@Composable
fun PolicyEditor(
    model: AppModel,
    config: Config,
    status: Status,
    original: Policy?,
    snackbar: SnackbarHostState,
    startTab: Int = 0,
    /** The Routers tab opens on the saved router with this key ("" or unknown: the first; "other": other routers). */
    startRouter: String = "",
    /** Demo pictures: add rules with a mistake and a half-typed app, and put the cursor there. */
    sampleRules: Boolean = false,
    onDone: () -> Unit,
) {
    // What is typed lives in model.drafts: it outlives a rotation.
    val drafts = model.drafts
    // From Activity: with a connection's rule added.
    val use by rememberDraft<RuleUse?>(drafts, POLICY_USE) { null }
    var p by rememberDraft(drafts, "policy") { use?.policy ?: original ?: config.newPolicy(intercepts = model.there == null) }
    var dns by rememberDraft(drafts, "policy.dns") { DnsDraft.of(if (p.from == null) p.leak else p.leak.withoutAnnounced()) }
    // The profiles it is in; a new policy joins the running profile, else the default.
    var inProfiles by rememberDraft(drafts, "policy.profiles") { if (original != null) config.profilesUsing(original.id) else config.profilesForNewPolicy(status.profile) }
    // Where a router's policy goes is chosen there (Follow.kt); its rules and
    // options can be changed from here when the router's owner allowed it.
    val from = original?.from
    val locked = original != null && from != null && !status.mayEdit(original)
    val tabs = if (from == null) policyTabs.indices.toList() else listOf(0, LEAK_TAB, MITM_TAB)
    val asFollowed by produceState<FollowDetail.Notes?>(null, from, status.follows) {
        if (from != null && original != null) model.following()?.let { value = it.notes(original.id) }
    }
    var tab by rememberSaveable { mutableStateOf(startTab.takeIf { it in tabs } ?: 0) }
    var saving by remember { mutableStateOf(false) }
    // The rules as text (with comments and blank lines while editing),
    // and the core's last check of each box.
    var appsText by rememberDraft(drafts, "policy.apps") { RuleText.appsText(p) + if (sampleRules) "\n# browsers\napp:id:chr" else "" }
    var sitesText by rememberDraft(drafts, "policy.sites") {
        RuleText.sitesText(p) + if (sampleRules) "\n**.video.example # streaming\n=example.org\nexa mple.com" else ""
    }
    var appsCheck by rememberDraft<RuleCheck?>(drafts, "policy.appsCheck") { null }
    var sitesCheck by rememberDraft<RuleCheck?>(drafts, "policy.sitesCheck") { null }
    var opens by rememberDraft(drafts, "policy.mitm") { p.mitm.joinToString("\n") }
    var opensCheck by remember { mutableStateOf<RuleCheck?>(null) }
    var showsSites by rememberSaveable { mutableStateOf(false) }
    // What it was opened with, and the names there were: another app may
    // change them meanwhile (a computer's policies).
    val base = rememberDraft(drafts, "policy.base") { original?.let { it to config.profilesUsing(it.id) } }
    // The same, and base moves on with a warning.
    val opened = rememberDraft(drafts, "policy.opened") { original?.let { it to config.profilesUsing(it.id) } }
    val names = rememberDraft(drafts, "policy.names") { config.policies.map { it.name }.toSet() }
    // The content rule that is edited: its place, -1 a new one.
    var editingRule by rememberDraft(drafts, "policy.content") { if (sampleRules && startTab == MITM_TAB && p.content.isNotEmpty()) 0 else null }
    val mitmScroll = rememberScrollState()
    val rules = RuleBoxes(
        apps = appsText,
        sites = sitesText,
        setApps = { appsText = it; p = RuleText.apply(it, sitesText, p) },
        setSites = { sitesText = it; p = RuleText.apply(appsText, it, p) },
        checkedApps = { appsCheck = it },
        checkedSites = { sitesCheck = it },
        shown = showsSites,
        show = { showsSites = it },
        focusApps = sampleRules,
    )

    val save: () -> Unit = save@{
        // A line saving would refuse: say which, and keep editing.
        // Unchanged, a router's rules stay as they are written there.
        val was = opened.value
        val asIs = from != null && was != null && sitesText == RuleText.sitesText(was.first)
        val appsProblem = if (from != null) null else rulesProblem(tr("Apps"), RULES_APPS, appsText, appsCheck)
        val problem = appsProblem ?: if (asIs) null else rulesProblem(tr("Sites"), RULES_SITES, sitesText, sitesCheck)
        if (problem != null) {
            model.report(Problem(tr("Could not save"), problem))
            if (appsProblem == null) showsSites = true
            tab = 0
            return@save
        }
        dns.shown(if (p.from == null) p.leak else p.leak.withoutAnnounced()).missing?.let {
            model.report(Problem(tr("Could not save"), it))
            tab = LEAK_TAB
            return@save
        }
        rulesProblem(tr("Sites to intercept"), RULES_INTERCEPT, opens, opensCheck)?.let {
            model.report(Problem(tr("Could not save"), it))
            tab = MITM_TAB
            return@save
        }
        val now = model.config.value
        val has = base.value?.first?.id?.let { id -> now.policies.firstOrNull { it.id == id } }
        // Of a router's policy, only a change of the router's part can
        // replace a newer one. No longer allowed, the router refuses it, and
        // what was typed can be edited again.
        val whole = if (p.name == was?.first?.name) p else p.copy(name = p.name.trim())
        val changesRouter = has?.from != null && was != null && !whole.sameOnRouter(was.first)
        val same = when {
            has?.from == null || was == null -> model.unchanged(base, has?.let { it to now.profilesUsing(it.id) })
            // The switches, the folder, the profiles and the MITM tab are not the router's.
            changesRouter -> model.unchanged(base, has.keepingOwn(was.first) to was.second)
            else -> true
        }
        if (!same) return@save
        val name = p.name.trim()
        if (has == null && !model.isNewName(names, now.policies.map { it.name }, name)) return@save
        // A new one's number may have been taken while the editor was open.
        val out = p.copy(id = has?.id ?: now.newPolicy().id, name = name, from = has?.from)
        if (has?.from != null && was != null) {
            // The switches, the folder and the MITM tab are saved here, the rest on the router.
            val own = now.savingOwn(p, was.first, inProfiles, was.second)
            val edit = Editing.OfPolicy(has.id)
            if (own != now) model.save(own, edit = edit)
            // Opened again after a refusal, that part is saved already.
            opened.value = was.first.keepingOwn(p) to inProfiles
            if (changesRouter) model.editFollowed(has, whole, edit)
            onDone()
            return@save
        }
        val policies = if (has == null) now.adding(out, use?.before) else now.policies.map { if (it.id == out.id) out else it }
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(now.copy(policies = policies).withPolicyIn(out.id, inProfiles), edit = Editing.OfPolicy(has?.id))
        onDone()
    }

    val leave = leaving(drafts, "policy", { listOf(p, dns, inProfiles, appsText, sitesText, opens) }, onDone,
        // The added rule is not saved yet.
        first = use?.let { emptyList<Any?>() })
    val at = editingRule
    if (at != null) {
        ContentRuleEditor(
            model, p.content.getOrNull(at), snackbar,
            save = { p = p.withContent(it, at.takeIf { i -> i >= 0 }) },
            delete = { p = p.copy(content = p.content.filterIndexed { i, _ -> i != at }) },
            onDone = { editingRule = null },
        )
        return
    }

    BackHandler { leave() }
    var deleting by rememberSaveable { mutableStateOf(false) }
    if (deleting && original != null) {
        Confirm(tr("Delete the policy \u201c{0}\u201d?", original.name), tr("Its connections then follow the next policy that matches, or go out directly."), tr("Delete"), onClose = { deleting = false }) {
            // Shown at once; a refusal undoes it with a message (AppModel.save).
            val now = model.config.value
            model.save(now.copy(policies = now.policies.filter { it.id != original.id }))
            onDone()
        }
    }

    Scaffold(
        topBar = {
            Column {
                TopAppBar(
                    title = { Text(if (original == null) tr("New policy") else p.name.ifBlank { tr("Policy") }) },
                    navigationIcon = {
                        IconButton(onClick = leave) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("Back")) }
                    },
                    actions = {
                        TextButton(onClick = save, enabled = !saving && p.name.isNotBlank()) { Text(tr("Save")) }
                    },
                )
                PrimaryScrollableTabRow(selectedTabIndex = tabs.indexOf(tab).coerceAtLeast(0), edgePadding = 8.dp) {
                    tabs.forEach { i ->
                        TabItem(selected = tab == i, onClick = { tab = i }, text = { Text(tr(policyTabs[i])) })
                    }
                }
            }
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        // Each tab scrolls by itself, from its top.
        key(tab) {
            Column(
                modifier = Modifier
                    .padding(padding)
                    .imePadding()
                    .verticalScroll(if (tab == MITM_TAB) mitmScroll else rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(top = 12.dp, bottom = 32.dp),
            ) {
                if (from != null && original != null && tab == 0) {
                    val was = opened.value
                    val edited = was != null && (p != was.first || inProfiles != was.second || sitesText != RuleText.sitesText(was.first) || dns != DnsDraft.of(was.first.leak.withoutAnnounced()))
                    FollowedNote(model, config, status, original, from, asFollowed, edited, onDone)
                }
                CompositionLocalProvider(LocalLocked provides locked) {
                    when (tab) {
                        0 -> RulesTab(model, config, p, rules, inProfiles, { inProfiles = it }) { p = it }
                        1 -> AwayTab(model, config, p) { p = it }
                        2 -> RoutersTab(model, config, status, p, startRouter) { p = it }
                        MITM_TAB -> CompositionLocalProvider(LocalLocked provides (model.there != null)) {
                            SitesTab(model, config, p, opens, { opens = it; p = p.withSites(it) }, { opensCheck = it }, { editingRule = it ?: -1 }) { p = it }
                        }
                        else -> {
                            if (from != null) FollowedOptions(model, p, asFollowed?.killForced != false) { p = it }
                            LeakTab(model, config, p, dns, { dns = it }) { p = it }
                        }
                    }
                }
                // The router's would come back.
                if (tab == 0 && original != null && from == null) {
                    Spacer(Modifier.height(16.dp))
                    OutlinedButton(
                        onClick = { deleting = true },
                        enabled = !saving,
                    ) { Text(tr("Delete policy"), color = MaterialTheme.colorScheme.error) }
                }
            }
        }
    }
}

/** The policy's redirect: rules, cut short: another device may have written them. */
@Composable
private fun Leads(led: List<String>) {
    if (led.isEmpty()) return
    WarningLine(tr("This policy also leads sites elsewhere. Where the rules here open the old site, Snake shows the other one under its name, with Snake’s own certificate."))
    Note(led.take(20).joinToString("\n") { it.take(200).controlsShown() })
    if (led.size > 20) Note(tr("and {0} more", led.size - 20))
}

/** The switch for what the policy opens by itself, and the sites that need it. */
@Composable
private fun NeededSites(model: AppModel, config: Config, p: Policy, led: List<String>, locked: Boolean, set: (Policy) -> Unit) {
    val known = knows(model, "mitm_auto")
    var needed by remember { mutableStateOf<List<NeededSite>?>(null) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(known, config, p) {
        if (!known) return@LaunchedEffect
        // Typing: a moment after the last key.
        if (needed != null) delay(300)
        // While a line is not finished the last answer stays.
        val new = model.neededSites(p)
        if (new != null) needed = new else failed = true
    }
    SectionTitle(tr("Sites that need interception"))
    Note(tr("A redirect: rule shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate."))
    SwitchRow(
        title = tr("Intercept sites that need it"),
        text = if (known) tr("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in the rules below still leaves a site alone.") else olderText(),
        checked = p.mitmAuto,
        enabled = known && !locked,
    ) { set(p.copy(mitmAuto = it)) }
    val sites = needed
    when {
        sites == null -> if ((!known || failed) && !p.mitmHeld) Leads(led) // else they stand above
        sites.isEmpty() -> Note(tr("No site of this policy needs it now."))
        else -> {
            sites.take(20).forEach { s ->
                Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp).semantics(mergeDescendants = true) {}) {
                    Text(s.title, style = MaterialTheme.typography.bodyMedium)
                    Text(s.detail, style = MaterialTheme.typography.bodySmall, color = if (s.intercepted) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error)
                }
            }
            if (sites.size > 20) Note(tr("and {0} more", sites.size - 20))
        }
    }
}

/** What Snake opens of the connections the policy takes. Another computer takes this only from itself. */
@Composable
private fun SitesTab(model: AppModel, config: Config, p: Policy, text: String, onChange: (String) -> Unit, onCheck: (RuleCheck?) -> Unit, openRule: (Int?) -> Unit, set: (Policy) -> Unit) {
    val known = knows(model, "policy_mitm")
    val locked = LocalLocked.current
    // Rule lists can be long.
    val led = remember(config, p.domains, p.lists) { config.redirects(p) }
    // Without rules, and with only the switch, there is nothing to say yes to.
    if (p.mitmHeld && (p.hasMitm || led.isNotEmpty())) {
        WarningLine(tr("These rules came from elsewhere, such as another of your devices. They are not used here until you say so."))
        Leads(led)
        if (p.mitmLists.isNotEmpty()) Note(tr("The rule lists chosen below count too. Read them on the Rule Lists page."))
        OutlinedButton(enabled = !locked, onClick = { set(p.copy(mitmHeld = false)) }) { Text(tr("Use these rules here")) }
    }
    NeededSites(model, config, p, led, locked, set)
    if (!known) {
        Note(olderText())
    } else if (locked) {
        Note(tr("These rules can be changed only on {0} itself.", model.here))
    } else if (!config.intercepts.on) {
        Note(tr("HTTPS interception is off, so these rules are not used yet. Switch it on in Default."))
    }
    RuleEditor(model = model, text = text, onChange = onChange, mode = RULES_INTERCEPT, label = tr("Sites to intercept"), placeholder = "example.com", onCheck = onCheck, readOnly = !known || locked)
    FakeResponses(model, text, locked = !known || locked, onChange = onChange)
    ContentRules(model, p, locked, openRule, set)
    MitmListPicks(model, config, p, locked, set)
    // Kept requests are this phone's own.
    if (model.there == null && knows(model, FEATURE_TRY)) TryRules(model, text, config.mitmLines(p.mitmLists), p.content)
    Note(
        if (p.takesNothing) tr("This policy names no traffic, so these rules count for the connections that no other policy takes.")
        else tr("These rules count only for connections that this policy takes. Of the sites in its other rules, only those above can be opened by themselves."),
    )
    Note(tr("One site per line. A name covers its subdomains too, * is every site, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
    Folded(tr("How to write commands")) {
        Note(tr("A command in front says what to do with a site\u2019s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, remove: takes a text out, and fake: has Snake answer instead of the site. * behind a command is every site that other lines open."))
        if (known && knows(model, "mitm_edit")) {
            Note(tr("Such lines can also change more: append:example.com;body:text adds to the end of what the site sends, header:example.com;set:\"User-Agent: Test\" changes a header of what you send (add: and delete: work too), and slow[delay=2s;speed=50KB]:example.com slows a site down. In JSON, replace:example.com;field:user.name;to:Bob changes one field. method=POST or status=404 in the brackets limits a line to such requests or answers."))
        }
        if (known && knows(model, "mitm_where")) {
            Note(tr("The brackets also limit a line to some requests: param=\"id=1\" to those with this in the address, reqheader=\"X-Test: 1\" to those with this header, and respheader=\"Content-Type: text/html*\" to answers with this header. * is any text."))
        }
        if (known && knows(model, "mitm_rewrite")) {
            Note(tr("rewrite:example.com/v1;to:/v2 asks the same site for another path: /v1/a becomes /v2/a, and the app keeps the old address."))
        }
        if (known && knows(model, "mitm_rewrite_site")) {
            Note(tr("rewrite:example.com/v1;to:example.net/v2 asks another site instead, by the same tunnel. Cookies and sign-in headers of the first site are left out. Lead only to sites you trust: to the app, the answer comes from the first site."))
        }
        Note(tr("A value with a space, a colon, a semicolon or a quotation mark in it goes in quotation marks, as in replace:example.com;text:old;to:\"new text\". A backslash takes away the meaning of the character behind it: write \\\" for a quotation mark and \\\\ for a backslash."))
    }
}

/** A switch with its explanation beside it. */
@Composable
fun SwitchRow(title: String, text: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled && !LocalLocked.current, modifier = Modifier.padding(start = 12.dp))
    }
}

/** The two rule boxes' text, held by the editor so they outlive a tab change. */
internal class RuleBoxes(
    val apps: String,
    val sites: String,
    val setApps: (String) -> Unit,
    val setSites: (String) -> Unit,
    val checkedApps: (RuleCheck?) -> Unit,
    val checkedSites: (RuleCheck?) -> Unit,
    /** The sites box shows also with "Route all traffic" on: saving found a problem in it. */
    val shown: Boolean = false,
    val show: (Boolean) -> Unit = {},
    /** Put the cursor in the apps box at once (demo pictures). */
    val focusApps: Boolean = false,
)

/** Why the rules of a box cannot be saved ("Line 3 of Sites: …"), or null. */
internal fun rulesProblem(box: String, mode: String, text: String, check: RuleCheck?): String? {
    check?.lines?.firstOrNull { it.error.isNotEmpty() }?.let { return tr("Line {0} of {1}: {2}.", it.line, box, said(it.error)) }
    return RuleText.parse(text, mode).firstOrNull { it.problem != null }?.let { tr("Line {0} of {1} needs {2}.", it.number, box, it.problem) }
}

/** What of a policy is the person's: its folder, and where it is on, also of a router's. */
@Composable
private fun OwnPart(config: Config, p: Policy, inProfiles: Set<Int>, setProfiles: (Set<Int>) -> Unit, set: (Policy) -> Unit) {
    // A router's policy stays in the router's folder, and no other goes in it.
    val folders = config.folders.filter { it.from == null }
    if (config.followedRouter(p.folder) == null && (folders.isNotEmpty() || p.folder.isNotEmpty())) {
        SectionTitle(tr("Folder"))
        val names = (folders.map { it.name } + p.folder).filter { it.isNotEmpty() }.distinct()
        Choice(listOf("" to tr("None")) + names.map { it to config.folderPath(it) }, p.folder) { set(p.copy(folder = it)) }
    }

    if (config.profiles.isNotEmpty()) {
        SectionTitle(tr("On in"))
        Note(tr("Each profile keeps its own on and off for every policy: switching profile switches the policies too. The switch in the policy list changes the profile running now."))
        config.profiles.forEach { pr ->
            SwitchRow(pr.name.ifEmpty { tr("Profile {0}", pr.id) }, if (pr.id == config.defaultProfile) tr("Default profile") else "", pr.id in inProfiles) {
                setProfiles(if (it) inProfiles + pr.id else inProfiles - pr.id)
            }
        }
        SwitchRow(tr("When no profile runs"), "", p.enabled) { set(p.copy(enabled = it)) }
    }
}

/** What the policy catches: apps and sites, each a box of rules, one per line. */
@Composable
private fun RulesTab(
    model: AppModel,
    config: Config,
    p: Policy,
    rules: RuleBoxes,
    inProfiles: Set<Int>,
    setProfiles: (Set<Int>) -> Unit,
    set: (Policy) -> Unit,
) {
    // A computer's apps are its own: nothing of this phone's is offered for them.
    val there = model.there
    val from = p.from
    val locked = LocalLocked.current
    // Which list the app picker fills: null when it is closed.
    var picking by rememberSaveable { mutableStateOf<RuleKind?>(null) }
    var addingFolder by rememberSaveable { mutableStateOf(false) }

    OutlinedTextField(
        value = p.name,
        onValueChange = { set(p.copy(name = it)) },
        enabled = !locked,
        label = { Text(tr("Name")) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )

    // The switches and the folder are the person's, also of a router's policy.
    CompositionLocalProvider(LocalLocked provides false) { OwnPart(config, p, inProfiles, setProfiles, set) }

    SwitchRow(
        tr("Route all traffic"),
        if (p.apps.isEmpty()) {
            tr("Takes every connection of every app, also to private networks behind the tunnel. Only the network the device is on now stays direct. A private address the tunnel does not lead to cannot be reached. Policies above it in the list still go first.")
        } else {
            tr("Takes every connection of the apps below, also to private networks behind the tunnel. Only the network the device is on now stays direct. A private address the tunnel does not lead to cannot be reached.")
        },
        p.allTraffic,
        enabled = from == null,
    ) {
        set(p.copy(allTraffic = it, allTrafficRules = false))
        rules.show(false)
    }
    // It takes every site, so the site rules are hidden. They stay in the
    // policy and are not used meanwhile.
    val hidesRules = p.allTraffic && !p.allTrafficRules && !rules.shown
    // An older helper leaves private networks out, and goes by the saved rules all the same.
    val older = p.allTraffic && !knows(model, "all_private")
    if (older) Note(tr("The Snake that runs the policies is older: with this on, private networks still stay outside the tunnel and saved rules still count. Update it to change that."))
    if (p.allTraffic && p.allTrafficRules) Note(tr("Its rules only block sites or leave them out."))
    if (hidesRules) {
        if (!older) RuleText.hiddenNote(rules.sites, p.lists.size)?.let { Note(it) }
        // The box checks itself while it shows. A site line may use a name
        // given in the apps box, so the check follows that one too.
        LaunchedEffect(rules.sites, rules.apps) {
            delay(150)
            rules.checkedSites(model.checkRules(rules.sites, RULES_SITES, null, rules.apps))
        }
    }

    // Apps first: the core checks them first. A router's policy has none.
    if (from == null) {
        SectionTitle(tr("Apps"))
        RuleEditor(
            model = model,
            text = rules.apps,
            onChange = rules.setApps,
            mode = RULES_APPS,
            label = tr("Apps"),
            placeholder = if (there == null) "app:id:com.android.chrome" else "app:/Applications/Safari.app",
            onCheck = rules.checkedApps,
            autoFocus = rules.focusApps,
        )
        if (there == null) FlowRow(modifier = Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = { picking = RuleKind.App }) { Text(tr("Add app")) }
            OutlinedButton(onClick = { picking = RuleKind.ExcludedApp }) { Text(tr("Exclude apps")) }
            OutlinedButton(onClick = { addingFolder = true }) { Text(tr("Add folder")) }
        }
        if (there != null) {
            Note(
                tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write the path of the app or its program on {0}; other ways to name one are suggested as you type. app[tag=web;route=false]: and a path only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. No apps: the policy covers every app.", there.here),
            )
        } else Note(
            tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write id:<package name> (suggested as you type), folder:/path (every app installed in it, for example /system for the apps that came with the phone), exact:/path/base.apk (that file) or where:pattern (** is any number of folders). Android tells Snake only which app a connection belongs to, so there are no rules by running process, process id, program name or parent program here. app[tag=web;route=false]:id:com.android.chrome only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. Without route=false the app is covered as usual; apps with the same tag are a group. No apps: the policy covers every app."),
        )
        // The apps named by package, with their icons, to see at a glance which they are.
        val named = p.apps.mapNotNull { packageOfRule(it) } + p.excludeApps.mapNotNull { packageOfRule(it) }
        if (named.isNotEmpty() && there == null) {
            FlowRow(modifier = Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                named.distinct().forEach { pkg ->
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
                        AppIcon(model.icon(pkg), model.label(pkg))
                        Text(
                            model.label(pkg) + if (p.excludeApps.any { packageOfRule(it) == pkg }) tr(" (left out)") else "",
                            style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.padding(start = 6.dp),
                        )
                    }
                }
            }
        }
    }

    if (!hidesRules) {
        SectionTitle(tr("Sites and addresses"))
        RuleEditor(
            model = model,
            text = rules.sites,
            onChange = rules.setSites,
            mode = RULES_SITES,
            label = tr("Rules"),
            placeholder = "example.com",
            onCheck = rules.checkedSites,
            appsText = rules.apps,
            readOnly = locked,
        )
        Note(
            tr("One rule per line; words and sites seen lately are suggested as you type, and a wavy underline marks a line that needs fixing. example.com is a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). With apps above, only these sites in those apps; with no rules here, everything those apps do. app[tag=web]:example.com is a site for the apps with that tag only, {0} for one app that needs no line above.", if (there == null) "app:(id:com.android.chrome):example.com" else "app:(name:curl):example.com"),
        )
        // The lists to choose from; one that is gone still shows, to be switched off.
        // A followed policy uses its router's.
        val lists = config.ruleLists.filter { from == null || it.from?.router == from.router }.map { it.name } + p.lists.filter { config.ruleList(it) == null }
        if (lists.isNotEmpty()) {
            val counts = remember(config.ruleLists) { config.ruleCounts }
            SectionTitle(tr("Rule lists"))
            lists.forEach { name ->
                SwitchRow(name, counts[name]?.let { rulesText(it) } ?: tr("No longer saved"), name in p.lists) { on ->
                    set(p.copy(lists = if (on) p.lists + name else p.lists - name))
                }
            }
            Note(tr("The rules of a list count as if they stood in this policy. Change the lists themselves under Rule lists."))
        }
    }

    val knowsDrop = knows(model, "drop_mode")
    SectionTitle(tr("Blocked connections are"))
    Choice(listOf(false to tr("Refused at once"), true to tr("Left unanswered")), p.pretends, enabled = knowsDrop) { set(p.pretending(it)) }
    Note(
        if (knowsDrop) tr("For drop: rules and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: drop[type=pretend]:ads.example.com or drop[type=reject]:ads.example.com.") else olderText(),
    )
    Note(tr("A blocked site’s name is still looked up. To refuse the lookup too, write drop[blockDNS=true]:ads.example.com."))
    Note(tr("To connect to another server in place of a site’s own, write redirect:old.example.com;to:new.example.com. An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM tab), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it."))
    Note(tr("Some apps use an address without looking up a name. A route: rule can match the address’s own name too: route[matchReverseDNS=true]:**.example.com. Many addresses have no such name or only a general one, so do not rely on it alone."))

    if (addingFolder) {
        FolderRuleDialog(onDismiss = { addingFolder = false }) { rule ->
            rules.setApps(RuleText.addingApps(rules.apps, listOf(rule.value), leftOut = rule.kind == RuleKind.ExcludedApp))
            addingFolder = false
        }
    }

    picking?.let { kind ->
        val leftOut = kind == RuleKind.ExcludedApp
        val current = if (leftOut) p.excludeApps else p.apps
        AppPicker(
            model = model,
            title = if (leftOut) tr("Exclude apps") else tr("Choose apps"),
            chosen = current.mapNotNull { packageOfRule(it) }.toSet(),
            onDismiss = { picking = null },
            onChosen = { packages ->
                rules.setApps(RuleText.choosing(rules.apps, packages, p, leftOut))
                picking = null
            },
        )
    }
}

/**
 * Apps by the folder they are installed in. Android keeps apps that
 * came with the phone under /system, /product, /system_ext and /vendor,
 * and installed ones under /data/app.
 */
@Composable
private fun FolderRuleDialog(onDismiss: () -> Unit, onAdd: (Rule) -> Unit) {
    var path by rememberSaveable { mutableStateOf("/system") }
    var exclude by rememberSaveable { mutableStateOf(false) }
    val ok = path.trim().startsWith("/") && path.trim() != "/"
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Add folder")) },
        text = {
            Column {
                Choice(
                    listOf("/system" to "/system", "/product" to "/product", "/system_ext" to "/system_ext", "/vendor" to "/vendor", "/data/app" to "/data/app"),
                    path.trim(),
                ) { path = it }
                OutlinedTextField(
                    value = path,
                    onValueChange = { path = it },
                    label = { Text(tr("Folder")) },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 8.dp),
                )
                Note(tr("/system, /product, /system_ext and /vendor hold the apps that came with the phone; /data/app the ones installed later."))
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .toggleable(value = exclude, role = Role.Checkbox, onValueChange = { exclude = it }),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(checked = exclude, onCheckedChange = null)
                    Text(tr("Exclude these apps instead"), modifier = Modifier.padding(start = 12.dp))
                }
            }
        },
        confirmButton = {
            Button(onClick = { onAdd(Rule(if (exclude) RuleKind.ExcludedApp else RuleKind.App, "folder:" + path.trim().trimEnd('/'))) }, enabled = ok) {
                Text(tr("Add"))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** Away from every saved router: this device's tunnels, through a router, direct or blocked. */
@Composable
private fun AwayTab(model: AppModel, config: Config, p: Policy, set: (Policy) -> Unit) {
    Note(tr("What happens to this policy's connections on networks that have none of your saved routers."), Modifier.padding(bottom = 4.dp))
    Choice(
        listOf(ACTION_TUNNEL to ownTunnels(model), ACTION_VIA to tr("Through a router"), ACTION_DIRECT to tr("Direct"), ACTION_BLOCK to tr("Block")),
        p.effectiveAction,
    ) { set(p.copy(action = if (it == ACTION_TUNNEL) "" else it)) }

    val inherited = config.inherited(p)
    val above = if (config.folder(p.folder) != null) tr("As the folder") else tr("As the Default page")
    val usesTunnels = p.effectiveAction == ACTION_TUNNEL || (p.effectiveAction == ACTION_VIA && p.viaFallback != FALLBACK_BLOCK)

    if (p.effectiveAction == ACTION_VIA) {
        SectionTitle(tr("Which router"))
        if (config.routers.isEmpty()) {
            Note(tr("No router is saved yet. Save one on the {0} while {1} is on its network.", routersPage(model), model.here))
        } else {
            Choice(config.routers.map { it.key to it.label }, p.via) { set(p.copy(via = it)) }
            val r = config.savedRouter(p.via)
            Note(
                when {
                    r == null -> tr("Choose the router that routes these connections by its own policies.")
                    r.tunnel.isEmpty() -> tr("{0} has no tunnel of {1} that reaches it yet ({2}, tap the router). Until then the choice below is used.", r.label, model.here, routersPage(model))
                    else -> tr("These connections go to {0} through the tunnel {1}, and it routes them by its own policies.", r.label, config.tunnelName(r.tunnel))
                },
            )
        }
        SectionTitle(tr("When that router cannot be reached"))
        Choice(
            listOf(FALLBACK_TUNNELS to if (model.there == null) tr("Use my tunnels") else tr("Use its tunnels"), FALLBACK_BLOCK to tr("Block")),
            p.viaFallback.ifEmpty { FALLBACK_TUNNELS },
        ) { set(p.copy(viaFallback = if (it == FALLBACK_TUNNELS) "" else it)) }
    }

    if (usesTunnels) {
        SectionTitle(if (!p.ordered) tr("Tunnels") else tr("Tunnels, in the order they are tried"))
        TunnelOrder(model, config, p.tunnels, ordered = p.ordered) { set(p.copy(tunnels = it)) }
        if (p.tunnels.isEmpty() && config.tunnels.isNotEmpty()) {
            Note(
                if (inherited.tunnels.isEmpty()) tr("No tunnel is chosen, here or in the settings above this policy.")
                else inherited.tunnels.joinToString(tr(", then ")) { config.tunnelName(it) }.let {
                    if (config.folder(p.folder) != null) tr("None chosen here, so it uses {0}, as the folder says.", it)
                    else tr("None chosen here, so it uses {0}, as the Default page says.", it)
                },
            )
        }
        val knowsSelection = knows(model, "selection")
        UseFirst(model, p, knowsSelection, set)
        (if (knowsSelection) useFirstNote(model, p) else olderText()).let { if (it.isNotEmpty()) Note(it) }
        CountryPart(model, p, set)
        TriState(
            tr("Kill switch"),
            tr("When none of the tunnels works, block these connections instead of letting them out directly."),
            p.killSwitch, inherited.killSwitch ?: false, above,
        ) { set(p.copy(killSwitch = it)) }
    }
}

/** The country this policy's tunnels must come out in. */
@Composable
private fun CountryPart(model: AppModel, p: Policy, set: (Policy) -> Unit) {
    val known = knows(model, "country")
    var picking by rememberSaveable { mutableStateOf(false) }
    Text(tr("Must come out in"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
    OutlinedButton(onClick = { picking = true }, enabled = known && !LocalLocked.current) {
        Text(if (p.country.isEmpty()) tr("Any country") else countryName(p.country))
    }
    Note(
        if (known) tr("A tunnel known to come out in another country is not used by this policy, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used.")
        else olderText(),
    )
    if (!picking) return
    var query by rememberSaveable { mutableStateOf("") }
    val all = remember(p.country) { listOf("" to tr("Any country")) + countries(p.country) }
    AlertDialog(
        onDismissRequest = { picking = false },
        title = { Text(tr("Must come out in")) },
        text = {
            Column {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(tr("Search")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                val q = query.trim()
                LazyColumn(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(max = 420.dp),
                ) {
                    items(all.filter { (code, name) -> name.contains(q, ignoreCase = true) || code.equals(q, ignoreCase = true) }, key = { it.first }) { (code, name) ->
                        ListItem(
                            headlineContent = { Text(name) },
                            leadingContent = { RadioButton(selected = code == p.country, onClick = null) },
                            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                            modifier = Modifier.selectable(selected = code == p.country, role = Role.RadioButton) {
                                picking = false
                                set(p.copy(country = code))
                            },
                        )
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = { picking = false }) { Text(tr("Cancel")) } },
    )
}

/** The picker's entry for saved routers that have no choice of their own. */
private const val OTHER_ROUTERS = "other"

/**
 * On a saved router's network: one router at a time, picked at the top.
 * "Other routers" is what holds at the saved routers without a choice
 * of their own, and at routers saved later.
 */
@Composable
private fun RoutersTab(model: AppModel, config: Config, status: Status, p: Policy, start: String, set: (Policy) -> Unit) {
    val home = status.home
    // Opens on the router whose network this is, when it is a saved one.
    var picked by rememberSaveable {
        mutableStateOf(
            when {
                start == OTHER_ROUTERS || config.savedRouter(start) != null -> start
                home.state == "home" && config.savedRouter(home.key) != null -> home.key
                else -> config.routers.firstOrNull()?.key ?: OTHER_ROUTERS
            },
        )
    }
    Note(tr("What happens to this policy's connections while {0} is on a saved router's network.", model.here), Modifier.padding(bottom = 4.dp))
    Choice(
        config.routers.map { r ->
            val chosen = p.atRouters[r.key]?.isSet == true
            r.key to (r.label + if (chosen) tr(" (set up)") else "")
        } + (OTHER_ROUTERS to tr("Other routers")),
        picked,
    ) { picked = it }

    val r = config.savedRouter(picked)
    if (r == null) {
        SectionTitle(tr("At other routers"))
        val names = config.routers.flatMap { status.offered(it).orEmpty() }.distinct()
        PlaceChooser(model, config, p.otherRouters, null, tr("Not chosen"), names, if (home.state == "home") home.policies else emptyList()) { set(p.copy(otherRouters = it)) }
        Note(
            tr("Holds at saved routers that have no choice of their own here, and at routers you save later. ") +
                if (p.otherRouters.isSet) {
                    tr("A router that does not have the named policy handles these connections by itself.")
                } else if (p.effectiveAction == ACTION_TUNNEL && config.mode == MODE_CONNECTED) {
                    tr("Not chosen: the router decides, as a policy with tunnels always did at home.")
                } else {
                    tr("Not chosen: the same as away ({0}).", placeText(com.ariuan.snake.Place(p.effectiveAction, p.via), config, model.here))
                },
        )
        if (config.routers.isEmpty()) {
            Note(tr("No router is saved yet. On a network with a Snake router, save it on the {0}; then it shows in the picker above.", routersPage(model)))
        }
        return
    }
    val here = home.state == "home" && home.key == r.key
    SectionTitle(tr("At ") + r.label + (if (r.group.isNotEmpty() && r.group != r.name) " (${r.group})" else "") + if (here) tr(" · here now") else "")
    val names = status.offered(r).orEmpty()
    val place = p.atRouters[r.key] ?: com.ariuan.snake.Place()
    if (!place.isSet) {
        // Not set up: it does what "Other routers" says.
        Note(tr("Not set up for this router, so it does as for other routers: {0}.", placeText(p.placeAt(r.key, config.mode), config, model.here)))
        FilledTonalButton(
            onClick = { set(p.copy(atRouters = p.atRouters + (r.key to p.placeAt(r.key, config.mode)))) },
            modifier = Modifier.padding(top = 4.dp),
        ) { Text(tr("Set up for this router")) }
        return
    }
    PlaceChooser(model, config, place, r, null, names, if (here) home.policies else emptyList()) { pl -> set(p.copy(atRouters = p.atRouters + (r.key to pl))) }
    if (names.isEmpty()) Note(nothingOffered(model, status, r))
    TextButton(onClick = { set(p.copy(atRouters = p.atRouters - r.key)) }) { Text(tr("Do as for other routers instead")) }
}

/** Leak protection of this policy's traffic. */
@Composable
private fun LeakTab(model: AppModel, config: Config, p: Policy, dns: DnsDraft, setDns: (DnsDraft) -> Unit, set: (Policy) -> Unit) {
    val above = if (config.folder(p.folder) != null) tr("As the folder") else tr("As the Default page")
    Note(
        tr("Covers this policy's apps (every app when it names none) while the policy sends traffic through a tunnel."),
        Modifier.padding(bottom = 4.dp),
    )
    if (p.from == null) return LeakFields(model, config, p.leak, config.inherited(p).leak, above, dns, setDns) { set(p.copy(leak = it)) }
    // Every option of a router's policy is set, also "the tunnel's own" server: nothing is above it.
    LeakFields(model, config, p.leak.withoutAnnounced(), null, above, dns, setDns) {
        set(p.copy(leak = if (it.dnsServer.isEmpty()) it.copy(dnsServer = DNS_ANNOUNCED) else it))
    }
}

/** What an editor without a level above shows for "the tunnel's own": nothing set. */
private fun Leak.withoutAnnounced(): Leak = if (dnsServer == DNS_ANNOUNCED) copy(dnsServer = "") else this

/** Which of its tunnels the policy uses first. */
@Composable
private fun UseFirst(model: AppModel, p: Policy, enabled: Boolean, set: (Policy) -> Unit) {
    val speeds = knows(model, "selection_speed")
    Text(tr("Use first"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
    val now = if (p.ordered) "" else p.selection
    Choice(
        listOf("" to tr("The top one"), "latency" to tr("Fastest to answer"), "speed" to tr("Fastest to download"), "balanced" to tr("Both together"))
            // Also there when it is chosen already, so that it shows.
            .filter { (word, _) -> speeds || word == now || word == "" || word == "latency" },
        now,
        enabled = enabled,
    ) { if (it != now) set(p.copy(selection = it)) }
}

/** What the choice means. listed: its tunnels are shown above, in their order. */
@Composable
private fun useFirstNote(model: AppModel, p: Policy, listed: Boolean = true): String {
    val text = when {
        p.ordered -> if (!listed) "" else tr("The tunnels are tried in the order above.")
        p.selection == "speed" -> tr("The tunnel with the fastest downloads is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used.")
        p.selection == "balanced" -> tr("The tunnel that is best at both, a fast answer and fast downloads, is tried first, then the others from the top. It changes only for one that is clearly better, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used.")
        p.selection == "latency" -> tr("The tunnel that answers fastest is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake opens a connection through each every 2 minutes while you use them.")
        else -> "" // a word of a newer app
    }
    val older = if (knows(model, "selection_speed")) "" else tr("To choose by download speed, update the Snake that runs the policies.")
    return listOf(text, older).filter { it.isNotEmpty() }.joinToString("\n")
}

/** The options of a followed policy that other policies have beside their tunnels. */
@Composable
private fun FollowedOptions(model: AppModel, p: Policy, killForced: Boolean, set: (Policy) -> Unit) {
    SectionTitle(tr("Tunnels"))
    SwitchRow(tr("Kill switch"), tr("When none of the tunnels works, block these connections instead of letting them out directly."), p.killSwitch == true, enabled = !killForced) {
        set(p.copy(killSwitch = it))
    }
    val knowsSelection = knows(model, "selection")
    UseFirst(model, p, knowsSelection, set)
    (if (knowsSelection) useFirstNote(model, p, listed = false) else olderText()).let { if (it.isNotEmpty()) Note(it) }
    CountryPart(model, p, set)
    Note(tr("Which tunnels it uses is chosen on the router. The kill switch is always on here while one of them is not on this device."))
}

/** Every installed app with a tick box; apps the person can open come first. */
@Composable
internal fun AppPicker(model: AppModel, title: String, chosen: Set<String>, onDismiss: () -> Unit, single: Boolean = false, onChosen: (Set<String>) -> Unit) {
    val apps by produceState<List<InstalledApp>?>(initialValue = null) { value = model.installedApps() }
    var picked by rememberSaveable(stateSaver = StringSetSaver) { mutableStateOf(chosen) }
    var query by rememberSaveable { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(tr("Search")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                val all = apps
                if (all == null) {
                    Text(tr("Reading the installed apps…"), modifier = Modifier.padding(top = 16.dp))
                } else {
                    val q = query.trim().lowercase()
                    val shown = all.filter { q.isEmpty() || it.label.lowercase().contains(q) || it.packageName.contains(q) }
                    LazyColumn(
                        Modifier
                            .fillMaxWidth()
                            .heightIn(max = 420.dp),
                    ) {
                        items(shown, key = { it.packageName }) { app ->
                            val on = app.packageName in picked
                            ListItem(
                                headlineContent = { Text(app.label, maxLines = 1) },
                                leadingContent = { AppIcon(model.icon(app.packageName), app.label) },
                                supportingContent = { Text(app.packageName, maxLines = 1) },
                                trailingContent = if (single) null else { { Checkbox(checked = on, onCheckedChange = null) } },
                                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                                modifier = if (single) Modifier.clickable { onChosen(setOf(app.packageName)) } else Modifier.toggleable(
                                    value = on,
                                    role = Role.Checkbox,
                                    onValueChange = { now -> picked = if (now) picked + app.packageName else picked - app.packageName },
                                ),
                            )
                        }
                    }
                }
            }
        },
        confirmButton = { if (!single) Button(onClick = { onChosen(picked) }) { Text(tr("Done")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}
