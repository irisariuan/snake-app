@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.LeakOwner
import com.ariuan.snake.FEATURE_HISS_MITM
import com.ariuan.snake.FEATURE_STARS
import com.ariuan.snake.FEATURE_TRY
import com.ariuan.snake.RuleUse
import com.ariuan.snake.adding
import com.ariuan.snake.profilesForNewPolicy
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
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.BeforeHiss
import com.ariuan.snake.Conversion
import com.ariuan.snake.HISS_HEAD
import com.ariuan.snake.inHiss
import com.ariuan.snake.isHiss
import com.ariuan.snake.mixesVersions
import com.ariuan.snake.sitesTabText
import com.ariuan.snake.withoutHead
import com.ariuan.snake.namesApps
import com.ariuan.snake.listTooNew
import com.ariuan.snake.Config
import com.ariuan.snake.hasExits
import com.ariuan.snake.DNS_ANNOUNCED
import com.ariuan.snake.DnsDraft
import com.ariuan.snake.Editing
import com.ariuan.snake.FollowDetail
import com.ariuan.snake.InstalledApp
import com.ariuan.snake.Leak
import com.ariuan.snake.NeededSite
import com.ariuan.snake.Policy
import com.ariuan.snake.PolicyExits
import com.ariuan.snake.waysOf
import com.ariuan.snake.withWays
import com.ariuan.snake.saving
import com.ariuan.snake.withoutOlder
import com.ariuan.snake.withoutPolicy
import com.ariuan.snake.Rule
import com.ariuan.snake.RuleKind
import com.ariuan.snake.Status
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
import com.ariuan.snake.FEATURE_ONE_TEXT
import com.ariuan.snake.hasMitm
import com.ariuan.snake.isOneText
import com.ariuan.snake.listsOpening
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.policyPart
import com.ariuan.snake.saysSomething
import com.ariuan.snake.intercepts
import com.ariuan.snake.takesNothing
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
val policyTabs = listOf(mark("Rules"), mark("Leak protection"), mark("MITM"))
private const val LEAK_TAB = 1
internal const val MITM_TAB = 2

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
    // The profiles it is in, and its exits there; a new policy joins the running profile, else the default.
    var way by rememberDraft(drafts, "policy.profiles") { if (original != null) config.waysOf(original.id) else PolicyExits(config.profilesForNewPolicy(status.profile)) }
    // Where a router's policy goes is chosen there (Follow.kt); its rules and
    // options can be changed from here when the router's owner allowed it.
    val from = original?.from
    val locked = original != null && from != null && !status.mayEdit(original)
    val asFollowed by produceState<FollowDetail.Notes?>(null, from, status.follows) {
        if (from != null && original != null) model.following()?.let { value = it.notes(original.id) }
    }
    var tab by rememberSaveable { mutableStateOf(startTab) }
    // Opened for the yes that its MITM rules wait for. In version 2.1 that
    // question stands in the middle of the first tab, which scrolls to it once.
    var toYes by rememberSaveable { mutableStateOf(startTab == MITM_TAB && original?.mitmHeld == true) }
    var yesAt by remember { mutableStateOf<Int?>(null) }
    var saving by remember { mutableStateOf(false) }
    // The rules as text (with comments and blank lines while editing),
    // and the core's last check of each box.
    var appsText by rememberDraft(drafts, "policy.apps") { RuleText.appsText(p) + if (sampleRules) "\n# browsers\napp:id:chr" else "" }
    var sitesText by rememberDraft(drafts, "policy.sites") {
        // Only its MITM tab has rules, and says the version.
        if (from == null && p.inHiss && !p.isHiss && RuleText.sitesText(p).isEmpty()) "$HISS_HEAD\n"
        else RuleText.sitesText(p) + if (sampleRules) "\n**.video.example # streaming\n=example.org\nexa mple.com" else ""
    }
    var appsCheck by rememberDraft<RuleCheck?>(drafts, "policy.appsCheck") { null }
    var sitesCheck by rememberDraft<RuleCheck?>(drafts, "policy.sitesCheck") { null }
    // What the core made of the rules for version 2, to look at; and what they were, until they are saved.
    var conversion by rememberDraft<Conversion?>(drafts, "policy.conversion") { null }
    var beforeHiss by rememberDraft<BeforeHiss?>(drafts, "policy.beforeHiss") { null }
    var converting by remember { mutableStateOf(false) }
    val knowsHissTab = knows(model, FEATURE_HISS_MITM)
    var opens by rememberDraft(drafts, "policy.mitm") { p.sitesTabText() }
    var opensCheck by remember { mutableStateOf<RuleCheck?>(null) }
    val knowsOneText = knows(model, FEATURE_ONE_TEXT)
    // In version 2.1 the MITM rules are in the first tab too. Rules that the
    // other one still has, as the version was typed, stay within reach.
    val tabs = when {
        from != null -> policyTabs.indices.toList()
        isOneText(sitesText) && (if (isHiss(opens)) withoutHead(opens) else opens).isBlank() -> listOf(0)
        else -> listOf(0, MITM_TAB)
    }
    // Also one kept from when it was followed.
    if (tab !in tabs) tab = 0
    // It is in version 2 and shows in version 2.1: what is different. It is
    // saved so only once the person changes something.
    var upgraded by rememberDraft<List<Conversion.Note>?>(drafts, "policy.upgraded") { null }
    var showsSites by rememberSaveable { mutableStateOf(false) }
    // What it was opened with, and the names there were: another app may
    // change them meanwhile (a computer's policies).
    val base = rememberDraft(drafts, "policy.base") { original?.let { it.asKept() to config.waysOf(it.id).copy(known = null) } }
    // The same, and base moves on with a warning.
    val opened = rememberDraft(drafts, "policy.opened") { original?.let { it.asKept() to config.waysOf(it.id) } }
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
        busy = converting,
    )

    val save: () -> Unit = save@{
        // Shown in version 2.1 and not changed: it stays as it was saved.
        if (upgraded != null) {
            var opened: List<Any?> = emptyList()
            drafts.first("policy") { first -> first.also { opened = it } }
            if (opened == listOf(p, dns, way, appsText, sitesText, opens)) {
                onDone()
                return@save
            }
        }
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
        if (from == null) model.config.value.listTooNew(p)?.let {
            model.report(Problem(tr("Could not save"), tr("The rule list \u201c{0}\u201d is in version 2, so only policies in version 2 can use it.", it)))
            tab = 0
            return@save
        }
        // "@rules 2" can be typed too. The core refuses these with it.
        val unfit = when {
            from == null && p.isOneText && p.mitm.isNotEmpty() -> tr("In version 2.1 the MITM rules stand among the other rules, in a block that begins with @place mitm {. Move them there from the MITM tab.") to MITM_TAB
            p.mixesVersions && (from == null || p.mitm != was?.first?.mitm) -> tr("The rules of a policy and those of its MITM tab have to be in the same version. In version 2, both begin with the line {0}.", HISS_HEAD) to MITM_TAB
            p.inHiss && p.mitmLists.isNotEmpty() -> tr("A policy in version 2 cannot use MITM rule lists yet. Copy the rules that you need into the MITM tab, and switch the lists off there.") to MITM_TAB
            from != null || !p.isHiss -> null
            p.namesApps -> tr("With rules in version 2, route=false does not work for an app. Take that line out under Apps and write a rule for the app instead.") to 0
            (p.hasMitm || p.mitmAuto) && !knowsHissTab -> olderText() to if (p.isOneText) 0 else MITM_TAB
            else -> null
        }
        if (unfit != null) {
            model.report(Problem(tr("Could not save"), unfit.first))
            tab = unfit.second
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
            has?.from == null || was == null -> model.unchanged(base, has?.let { it.asKept() to now.waysOf(it.id).copy(known = null) })
            // The switches, the folder, the profiles and the MITM tab are not the router's.
            changesRouter -> model.unchanged(base, has.keepingOwn(was.first) to was.second.copy(known = null))
            else -> true
        }
        if (!same) return@save
        val name = p.name.trim()
        if (has == null && !model.isNewName(names, now.policies.map { it.name }, name)) return@save
        // A new one's number may have been taken while the editor was open.
        val out = p.copy(id = has?.id ?: now.newPolicy().id, name = name, from = has?.from)
        if (has?.from != null && was != null) {
            // The switches, the folder and the MITM tab are saved here, the rest on the router.
            val own = now.savingOwn(p, was.first, way.profiles, was.second.profiles)
            val edit = Editing.OfPolicy(has.id)
            if (own != now) model.save(own, edit = edit)
            // Opened again after a refusal, that part is saved already.
            opened.value = was.first.keepingOwn(p) to way
            if (changesRouter) model.editFollowed(has, whole, edit)
            onDone()
            return@save
        }
        val next = if (has == null) now.copy(policies = now.adding(out, use?.before)).withWays(way, out.id) else now.saving(out, way)
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(next, edit = Editing.OfPolicy(has?.id))
        onDone()
    }

    val leave = leaving(drafts, "policy", { listOf(p, dns, way, appsText, sitesText, opens) }, onDone,
        // The added rule is not saved yet.
        first = use?.let { emptyList<Any?>() })
    // The editor goes on with the profiles and exits that came since: they
    // are no change made in it.
    LaunchedEffect(config.hasExits, config.profiles.map { it.id }) {
        way.meeting(config, p).let { (policy, met) -> p = policy; way = met }
        opened.value = opened.value?.let { (policy, ways) -> ways.meeting(config, policy) }
        drafts.first("policy") { first ->
            // p, dns, way: as leaving() has them.
            val (policy, met) = (first.getOrNull(2) as? PolicyExits)?.meeting(config, first[0] as Policy) ?: return@first first
            listOf(policy, first[1], met) + first.drop(3)
        }
    }
    // One in version 2 shows as the one text that it is in version 2.1, where
    // that means the same. Another computer takes MITM rules only from itself.
    LaunchedEffect(knowsOneText) {
        if (!knowsOneText || original == null || from != null || upgraded != null || !p.inHiss || isOneText(sitesText) || p.mixesVersions || p.mitmLists.isNotEmpty()) return@LaunchedEffect
        if (model.there != null && config.hasMitm(p)) return@LaunchedEffect
        val sites = sitesText
        val tabText = opens
        converting = true
        val made = try {
            outcomeOf { model.upgradeRules(sites, tabText) }.getOrNull()
        } finally {
            converting = false
        }
        if (made == null || made.lost > 0 || sites != sitesText || tabText != opens) return@LaunchedEffect
        val was = listOf(p, dns, way, appsText, sites, tabText)
        p = RuleText.apply(appsText, made.text, p).withSites("")
        sitesText = made.text
        opens = ""
        opensCheck = null
        sitesCheck = null
        upgraded = made.notes
        // That is no change of the person's.
        drafts.first("policy") { first -> if (first == was) listOf(p, dns, way, appsText, sitesText, opens) else first }
    }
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

    conversion?.let { made ->
        ConversionPage(
            model, made, snackbar,
            also = if (!p.mitmHeld || !config.hasMitm(p)) null else if (isOneText(made.text)) tr("The MITM rules of this policy wait for your yes, and go on waiting.") else tr("The MITM rules of this policy wait for your yes. Until you give it in the MITM tab, nothing is intercepted for this policy."),
            onUse = {
                // Rules with a name or for one app take the apps along.
                val apps = if (made.apps == p.apps) appsText else RuleText.appsText(p.copy(apps = made.apps))
                val sites = made.tab?.text ?: if (isOneText(made.text)) "" else "$HISS_HEAD\n"
                // From version 2 there is no way back to version 1.
                if (!p.inHiss) beforeHiss = BeforeHiss(appsText, sitesText, apps, made.text, opens, sites)
                p = RuleText.apply(apps, made.text, p).withSites(sites)
                opens = sites
                opensCheck = null // of the text before
                sitesCheck = null
                appsText = apps
                sitesText = made.text
                conversion = null
            },
            onBack = { conversion = null },
        )
        return
    }

    BackHandler { leave() }
    var deleting by rememberSaveable { mutableStateOf(false) }
    if (deleting && original != null) {
        Confirm(tr("Delete the policy \u201c{0}\u201d?", original.name), tr("Its connections then follow the next policy that matches, or go out directly."), tr("Delete"), onClose = { deleting = false }) {
            // Shown at once; a refusal undoes it with a message (AppModel.save).
            val now = model.config.value
            model.save(now.withoutPolicy(original.id))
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
                        TextButton(onClick = save, enabled = !saving && !converting && p.name.isNotBlank()) { Text(tr("Save")) }
                    },
                )
                if (tabs.size > 1) PrimaryScrollableTabRow(selectedTabIndex = tabs.indexOf(tab).coerceAtLeast(0), edgePadding = 8.dp) {
                    tabs.forEach { i ->
                        TabItem(selected = tab == i, onClick = {
                            // Rules typed or cleared: an empty tab says its version again.
                            if (i == MITM_TAB && p.isHiss && opens.isBlank()) opens = "$HISS_HEAD\n"
                            tab = i
                            toYes = false
                        }, text = { Text(tr(policyTabs[i])) })
                    }
                }
            }
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        // Each tab scrolls by itself, from its top.
        key(tab) {
            val scroll = if (tab == MITM_TAB) mitmScroll else rememberScrollState()
            LaunchedEffect(yesAt) {
                val at = yesAt
                if (toYes && at != null) {
                    scroll.scrollTo(at)
                    toYes = false
                }
            }
            Column(
                modifier = Modifier
                    .padding(padding)
                    .imePadding()
                    .verticalScroll(scroll)
                    .padding(horizontal = 16.dp)
                    .padding(top = 12.dp, bottom = 32.dp),
            ) {
                if (from != null && original != null && tab == 0) {
                    val was = opened.value
                    val edited = was != null && (p != was.first || way != was.second || sitesText != RuleText.sitesText(was.first) || dns != DnsDraft.of(was.first.leak.withoutAnnounced()))
                    FollowedNote(model, config, status, original, from, asFollowed, edited, onDone)
                }
                CompositionLocalProvider(LocalLocked provides locked) {
                    when (tab) {
                        0 -> RulesTab(model, config, p, rules, way, { way = it }, version = {
                            // A router's rules are in the version that the router chose.
                            if (from == null) RuleVersion(
                                model, sitesText,
                                blocked = when {
                                    !p.hasMitm && !p.mitmAuto && opens.isBlank() -> null
                                    !knowsHissTab -> olderText()
                                    model.there != null && (p.mitm.isNotEmpty() || p.mitmLists.isNotEmpty()) -> tr("The MITM rules of this policy have to change to version 2 with its other rules, and they can be changed only on {0} itself.", model.here)
                                    p.mitmLists.isNotEmpty() -> tr("A policy in version 2 cannot use MITM rule lists yet. Copy the rules that you need into the MITM tab, and switch the lists off there.")
                                    else -> null
                                },
                                always = p.apps.any { RuleText.optionsEnd(it) > 0 } || opens.isNotBlank(),
                                tab = opens,
                                busy = converting,
                                setBusy = { converting = it },
                                upgrade = {
                                    if (model.there != null && config.hasMitm(p)) throw Exception(tr("The MITM rules of this policy have to change with its other rules, and they can be changed only on {0} itself.", model.here))
                                    if (p.mixesVersions) throw Exception(tr("The rules of a policy and those of its MITM tab have to be in the same version. In version 2, both begin with the line {0}.", HISS_HEAD))
                                    model.upgradeRules(sitesText, opens).let { it.copy(apps = p.apps, lost = 0, changed = it.lost) }
                                },
                                convert = {
                                    // Apps that cannot be read would be lost.
                                    rulesProblem(tr("Apps"), RULES_APPS, appsText, appsCheck)?.let { throw Exception(it) }
                                    val made = model.convertRules(p.apps, sitesText, p.allTraffic, p.lists.isNotEmpty())
                                    val both = if (opens.isBlank()) made else made.copy(tab = model.convertTab(opens))
                                    if (knowsOneText) both.upgraded(model.upgradeRules(both.text, both.tab?.text.orEmpty())) else both
                                },
                                onConverted = { conversion = it },
                                onText = {
                                    if (isHiss(it)) {
                                        val sites = if (isOneText(it)) "" else "$HISS_HEAD\n"
                                        beforeHiss = BeforeHiss(appsText, sitesText, appsText, it, opens, sites)
                                        opens = sites
                                        opensCheck = null
                                    } else if (isHiss(opens)) {
                                        opens = withoutHead(opens)
                                        opensCheck = null
                                        p = p.withSites(opens)
                                    }
                                    rules.setSites(it)
                                },
                                before = beforeHiss?.let { was ->
                                    {
                                        // Apps typed since stay where the conversion left the apps alone.
                                        val apps = if (was.apps == was.madeApps) appsText else was.apps
                                        p = RuleText.apply(apps, was.rules, p).withSites(was.tab)
                                        opens = was.tab
                                        opensCheck = null
                                        appsText = apps
                                        sitesText = was.rules
                                        beforeHiss = null
                                    }
                                },
                                loses = beforeHiss?.let { !it.isUntouched(if (it.apps == it.madeApps) it.madeApps else appsText, sitesText, opens) } == true,
                            )
                            upgraded?.takeIf { isOneText(sitesText) }?.let { UpgradedNote(it) }
                            // Another computer takes MITM rules only from itself.
                            if (from == null && p.isOneText) OneTextMitm(model, config, p, sitesText, sitesCheck, if (toYes) Modifier.onPlaced { yesAt = it.positionInParent().y.toInt() } else Modifier) { p = it }
                        }, below = {
                            if (from == null && p.isOneText) CompositionLocalProvider(LocalLocked provides (model.there != null)) {
                                OneTextMore(model, config, p, sitesText, converting, rules.setSites, { editingRule = it ?: -1 }) { p = it }
                            }
                        }) { p = it }
                        MITM_TAB -> CompositionLocalProvider(LocalLocked provides (model.there != null)) {
                            SitesTab(model, config, p, opens, { opens = it; p = p.withSites(it) }, { opensCheck = it }, { editingRule = it ?: -1 }) { p = it }
                        }
                        // Only of a followed policy: another has its exit's.
                        else -> {
                            FollowedOptions(model, p, asFollowed?.killForced != false) { p = it }
                            LeakTab(model, config, status, p, dns, { dns = it }) { p = it }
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
    Note(
        if (p.inHiss) tr("A rule with redirect shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate.")
        else tr("A redirect: rule shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate."),
    )
    SwitchRow(
        title = tr("Intercept sites that need it"),
        text = if (!known) olderText() else if (p.isOneText && p.from == null) tr("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in the MITM rules still leaves a site alone.") else tr("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in the rules below still leaves a site alone."),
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

/** The policy's MITM rules came from elsewhere and wait for the person's yes. at: on its top, to find the place. */
@Composable
private fun HeldRules(model: AppModel, config: Config, p: Policy, led: List<String>, at: Modifier = Modifier, set: (Policy) -> Unit) {
    val lists = remember(config.ruleLists, p.lists, p.domains) { config.listsOpening(p) }
    // Without rules, and with only the switch, there is nothing to say yes to.
    if (!p.mitmHeld || !p.hasMitm && lists.isEmpty() && led.isEmpty()) return
    Spacer(at)
    WarningLine(
        if (p.isOneText) tr("The MITM rules of this policy came from elsewhere, such as another of your devices or a rule list. They are not used here until you say so. Its other rules are.")
        else tr("These rules came from elsewhere, such as another of your devices. They are not used here until you say so."),
    )
    Leads(led)
    if (p.mitmLists.isNotEmpty()) Note(tr("The rule lists chosen below count too. Read them on the Rule Lists page."))
    if (lists.isNotEmpty()) Note(tr("These rule lists have MITM rules, which count too: {0}. Read them on the Rule Lists page.", lists.joinToString()))
    OutlinedButton(enabled = model.there == null, onClick = { set(p.copy(mitmHeld = false)) }) { Text(tr("Use these rules here")) }
}

/** What a text in version 2.1 opens, above it. */
@Composable
private fun OneTextMitm(model: AppModel, config: Config, p: Policy, text: String, check: RuleCheck?, yes: Modifier, set: (Policy) -> Unit) {
    val led = remember(config, p.domains, p.lists) { config.redirects(p) }
    HeldRules(model, config, p, led, yes, set)
    OpensHttps(text, check)
    val opens = remember(config.ruleLists, p) { config.hasMitm(p) }
    if (opens && model.there != null) Note(tr("The MITM rules can be changed only on {0} itself.", model.here))
    else if (opens && !config.intercepts.on) Note(tr("HTTPS interception is off, so the MITM rules are not used yet. Switch it on in Default."))
}

/** What else there is about the MITM rules of a text in version 2.1, below it. */
@Composable
private fun OneTextMore(model: AppModel, config: Config, p: Policy, text: String, busy: Boolean, onChange: (String) -> Unit, openRule: (Int?) -> Unit, set: (Policy) -> Unit) {
    val locked = LocalLocked.current
    val led = remember(config, p.domains, p.lists) { config.redirects(p) }
    NeededSites(model, config, p, led, locked, set)
    FakeResponses(model, text, hiss = true, locked = locked || busy, oneText = true, onChange = onChange)
    ContentRules(model, p, locked, openRule, set)
    // Kept requests are this phone's own.
    if (model.there == null && knows(model, FEATURE_TRY)) {
        TryRules(model, text, emptyList(), p)
        if (config.listsOpening(p).isNotEmpty()) Note(tr("The MITM rules of rule lists are not tested here."))
    }
    Note(
        if (remember(config.ruleLists, p) { config.takesNothing(p) }) tr("This policy names no traffic, so its MITM rules count for the connections that no other policy takes.")
        else tr("The MITM rules count only for connections that this policy takes. Of the sites in its other rules, only those that need it can be opened too, with the switch above."),
    )
    HissTabHelp(model, oneText = true)
}

/** What Snake opens of the connections the policy takes. Another computer takes this only from itself. */
@Composable
private fun SitesTab(model: AppModel, config: Config, p: Policy, text: String, onChange: (String) -> Unit, onCheck: (RuleCheck?) -> Unit, openRule: (Int?) -> Unit, set: (Policy) -> Unit) {
    val hiss = p.inHiss
    val known = knows(model, "policy_mitm") && (!hiss || knows(model, FEATURE_HISS_MITM))
    val locked = LocalLocked.current
    // Rule lists can be long.
    val led = remember(config, p.domains, p.lists) { config.redirects(p) }
    HeldRules(model, config, p, led, set = set)
    NeededSites(model, config, p, led, locked, set)
    if (!known) {
        Note(olderText())
    } else if (locked) {
        Note(tr("These rules can be changed only on {0} itself.", model.here))
    } else if (!config.intercepts.on) {
        Note(tr("HTTPS interception is off, so these rules are not used yet. Switch it on in Default."))
    }
    RuleEditor(model = model, text = text, onChange = onChange, mode = RULES_INTERCEPT, label = tr("Sites to intercept"), placeholder = "example.com", onCheck = onCheck, readOnly = !known || locked)
    FakeResponses(model, text, hiss, locked = !known || locked, onChange = onChange)
    ContentRules(model, p, locked, openRule, set)
    MitmListPicks(model, config, p, locked, set)
    // Kept requests are this phone's own.
    if (model.there == null && knows(model, FEATURE_TRY)) TryRules(model, text, config.mitmLines(p.mitmLists), p)
    Note(
        if (remember(config.ruleLists, p) { config.takesNothing(p) }) tr("This policy names no traffic, so these rules count for the connections that no other policy takes.")
        else tr("These rules count only for connections that this policy takes. Of the sites in its other rules, only those above can be opened by themselves."),
    )
    if (hiss) {
        HissTabHelp(model)
        return
    }
    Note(tr("One site per line. A name covers its subdomains too, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
    val knowsStars = knows(model, FEATURE_STARS)
    Note(if (knowsStars) tr("(a.com|b.com) stands for both names. * alone on a line is every site that the other rules of this policy name, and ** is every site there is.") else tr("* alone on a line is every site."))
    Folded(tr("How to write commands")) {
        Note(tr("A command in front says what to do with a site\u2019s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, remove: takes a text out, and fake: has Snake answer instead of the site. * behind a command is every site that other lines open."))
        if (known && knowsStars) Note(tr("In a path, * is any text up to the next / and ** is any text: drop:example.com/a/*/b. ** behind a command is every site there is."))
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
    /** The core converts the rules: they are not to be changed meanwhile. */
    val busy: Boolean = false,
)

/** Why the rules of a box cannot be saved ("Line 3 of Sites: …"), or null. */
internal fun rulesProblem(box: String, mode: String, text: String, check: RuleCheck?): String? {
    check?.lines?.firstOrNull { it.error.isNotEmpty() }?.let { return tr("Line {0} of {1}: {2}.", it.line, box, said(it.error)) }
    return RuleText.parse(text, mode).firstOrNull { it.problem != null }?.let { tr("Line {0} of {1} needs {2}.", it.number, box, it.problem) }
}

/** As the editor compares it: without what the core writes by its exit. */
private fun Policy.asKept(): Policy = if (exit.isEmpty()) this else withoutOlder()

/** What of a policy is the person's: where it goes and where it is on, also of a router's, and its folder. */
@Composable
private fun OwnPart(model: AppModel, config: Config, p: Policy, way: PolicyExits, setWay: (PolicyExits) -> Unit, set: (Policy) -> Unit) {
    GoesTo(model, config, p, way) { new, ways ->
        set(new)
        setWay(ways)
    }
    // A router's policy stays in the router's folder, and no other goes in it.
    val folders = config.folders.filter { it.from == null }
    if (config.followedRouter(p.folder) == null && (folders.isNotEmpty() || p.folder.isNotEmpty())) {
        SectionTitle(tr("Folder"))
        val names = (folders.map { it.name } + p.folder).filter { it.isNotEmpty() }.distinct()
        Choice(listOf("" to tr("None")) + names.map { it to config.folderPath(it) }, p.folder) { set(p.copy(folder = it)) }
    }
}

/** What the policy catches: apps and sites, each a box of rules, one per line. */
@Composable
private fun RulesTab(
    model: AppModel,
    config: Config,
    p: Policy,
    rules: RuleBoxes,
    way: PolicyExits,
    setWay: (PolicyExits) -> Unit,
    /** The choice of the rule language's version, and what else stands above the rules. */
    version: @Composable () -> Unit,
    /** What stands below all rules. */
    below: @Composable () -> Unit = {},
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

    val hiss = p.isHiss
    // The switches and the folder are the person's, also of a router's policy.
    CompositionLocalProvider(LocalLocked provides false) { OwnPart(model, config, p, way, setWay, set) }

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
    // policy and are not used meanwhile. MITM rules among them go on counting.
    val unused = p.allTraffic && !p.allTrafficRules
    val hidesRules = unused && !rules.shown && !p.isOneText
    // An older helper leaves private networks out, and goes by the saved rules all the same.
    val older = p.allTraffic && !knows(model, "all_private")
    if (older) Note(tr("The Snake that runs the policies is older: with this on, private networks still stay outside the tunnel and saved rules still count. Update it to change that."))
    if (p.allTraffic && p.allTrafficRules) Note(tr("Its rules only block sites or leave them out."))
    if (unused && p.isOneText && !older && (policyPart(p.domains).any(::saysSomething) || p.lists.isNotEmpty())) {
        Note(tr("While this is on, only the MITM rules below count. The others are saved but not used. This includes rules that block, so what they block opens again."))
    }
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
            readOnly = rules.busy,
            autoFocus = rules.focusApps,
        )
        if (there == null) FlowRow(modifier = Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(enabled = !rules.busy, onClick = { picking = RuleKind.App }) { Text(tr("Add app")) }
            OutlinedButton(enabled = !rules.busy, onClick = { picking = RuleKind.ExcludedApp }) { Text(tr("Exclude apps")) }
            OutlinedButton(enabled = !rules.busy, onClick = { addingFolder = true }) { Text(tr("Add folder")) }
        }
        if (there != null) {
            Note(
                if (hiss) tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write the path of the app or its program on {0}; other ways to name one are suggested as you type. No apps: the policy covers every app.", there.here)
                else tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write the path of the app or its program on {0}; other ways to name one are suggested as you type. app[tag=web;route=false]: and a path only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. No apps: the policy covers every app.", there.here),
            )
        } else Note(
            if (hiss) tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write id:<package name> (suggested as you type), folder:/path (every app installed in it, for example /system for the apps that came with the phone), exact:/path/base.apk (that file) or where:pattern (** is any number of folders). Android tells Snake only which app a connection belongs to, so there are no rules by running process, process id, program name or parent program here. No apps: the policy covers every app.")
            else tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write id:<package name> (suggested as you type), folder:/path (every app installed in it, for example /system for the apps that came with the phone), exact:/path/base.apk (that file) or where:pattern (** is any number of folders). Android tells Snake only which app a connection belongs to, so there are no rules by running process, process id, program name or parent program here. app[tag=web;route=false]:id:com.android.chrome only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. Without route=false the app is covered as usual; apps with the same tag are a group. No apps: the policy covers every app."),
        )
        if (hiss) Note(tr("With rules in version 2, route=false does not work here. Write a rule for one app among the rules below: {0}.", if (there == null) "app(id: 'com.android.chrome') and example.com" else "app('curl') and example.com"))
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
        version()
        RuleEditor(
            model = model,
            text = rules.sites,
            onChange = rules.setSites,
            mode = RULES_SITES,
            label = tr("Rules"),
            placeholder = "example.com",
            onCheck = rules.checkedSites,
            appsText = rules.apps,
            readOnly = locked || rules.busy,
        )
        if (hiss) HissHelp() else Note(
            tr("One rule per line; words and sites seen lately are suggested as you type, and a wavy underline marks a line that needs fixing. example.com is a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). With apps above, only these sites in those apps; with no rules here, everything those apps do. app[tag=web]:example.com is a site for the apps with that tag only, {0} for one app that needs no line above.", if (there == null) "app:(id:com.android.chrome):example.com" else "app:(name:curl):example.com"),
        )
        // The lists to choose from; one that is gone still shows, to be switched off.
        // A followed policy uses its router's.
        val lists = config.ruleLists.filter { from == null || it.from?.router == from.router }.map { it.name } + p.lists.filter { config.ruleList(it) == null }
        if (lists.isNotEmpty()) {
            val counts = remember(config.ruleLists) { config.ruleCounts }
            var asking by rememberSaveable { mutableStateOf<String?>(null) }
            SectionTitle(tr("Rule lists"))
            lists.forEach { name ->
                val tooNew = !hiss && config.ruleList(name)?.isHiss == true
                // A router carries out the MITM rules of its own lists.
                val opens = hiss && from == null && config.ruleList(name)?.opensSites == true
                val fixed = opens && there != null
                SwitchRow(
                    name,
                    if (tooNew) tr("In version 2: only policies in version 2 can use it.") else counts[name]?.let { rulesText(it) } ?.let {
                        when {
                            fixed -> it + "\n" + tr("It has MITM rules, so it can be switched only on {0} itself.", model.here)
                            opens -> it + "\n" + tr("It has MITM rules, which open HTTPS.")
                            else -> it
                        }
                    } ?: tr("No longer saved"),
                    name in p.lists,
                    // One that is on can be switched off.
                    enabled = !rules.busy && !fixed && (!tooNew || name in p.lists),
                ) { on ->
                    // While others wait, these wait with them.
                    if (on && opens && !p.mitmHeld) asking = name
                    else {
                        val new = p.copy(lists = if (on) p.lists + name else p.lists - name)
                        // "Not Yet" was about a list with MITM rules. With only those that are in use already nothing waits.
                        val saved = config.policies.firstOrNull { it.id == p.id }
                        val unasked = p.mitmHeld && !on && opens && (saved == null || saved.from == null && !saved.mitmHeld) && saved?.lists.orEmpty().containsAll(config.listsOpening(new))
                        set(if (unasked) new.copy(mitmHeld = false) else new)
                    }
                }
            }
            asking?.let { name ->
                AskMitm(
                    tr("Use the MITM rules of \u201c{0}\u201d?", name),
                    tr("With them Snake opens secure connections of this policy, and can read and change what is sent, passwords too. Read the list on the Rule Lists page first.") + "\n\n" +
                        tr("\u201cNot Yet\u201d uses only its other rules, until you press \u201cUse these rules here\u201d in this policy."),
                    onClose = { asking = null },
                ) { yes -> set(p.copy(lists = p.lists + name, mitmHeld = !yes)) }
            }
            Note(tr("The rules of a list count as if they stood in this policy. Change the lists themselves under Rule lists."))
        }
    }
    below()

    val knowsDrop = knows(model, "drop_mode")
    SectionTitle(tr("Blocked connections are"))
    Choice(listOf(false to tr("Refused at once"), true to tr("Left unanswered")), p.pretends, enabled = knowsDrop) { set(p.pretending(it)) }
    Note(
        if (knowsDrop && hiss) tr("For rules that block and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: ads.example.com -> drop(reply: pretend) or ads.example.com -> drop(reply: refuse).")
        else if (knowsDrop) tr("For drop: rules and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: drop[type=pretend]:ads.example.com or drop[type=reject]:ads.example.com.") else olderText(),
    )
    if (hiss) {
        Note(tr("A blocked site’s name is still looked up. To refuse the lookup too, write ads.example.com -> drop(dns: true)."))
        Note(tr("To connect to another server in place of a site’s own, write old.example.com -> redirect(new.example.com). An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM rules), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it."))
        Note(tr("Some apps use an address without looking up a name. A rule can match the address’s own name too: **.example.com -> route(reverse_dns: true). Many addresses have no such name or only a general one, so do not rely on it alone."))
    } else {
        Note(tr("A blocked site’s name is still looked up. To refuse the lookup too, write drop[blockDNS=true]:ads.example.com."))
        Note(tr("To connect to another server in place of a site’s own, write redirect:old.example.com;to:new.example.com. An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM tab), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it."))
        Note(tr("Some apps use an address without looking up a name. A route: rule can match the address’s own name too: route[matchReverseDNS=true]:**.example.com. Many addresses have no such name or only a general one, so do not rely on it alone."))
    }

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

/** The country the tunnels must come out in ("": any). */
@Composable
internal fun CountryPart(model: AppModel, country: String, set: (String) -> Unit) {
    val known = knows(model, "country")
    var picking by rememberSaveable { mutableStateOf(false) }
    Text(tr("Must come out in"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
    OutlinedButton(onClick = { picking = true }, enabled = known && !LocalLocked.current) {
        Text(if (country.isEmpty()) tr("Any country") else countryName(country))
    }
    Note(
        if (known) tr("A tunnel known to come out in another country is not used, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used.")
        else olderText(),
    )
    if (!picking) return
    var query by rememberSaveable { mutableStateOf("") }
    val all = remember(country) { listOf("" to tr("Any country")) + countries(country) }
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
                            leadingContent = { RadioButton(selected = code == country, onClick = null) },
                            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                            modifier = Modifier.selectable(selected = code == country, role = Role.RadioButton) {
                                picking = false
                                set(code)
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

/** Leak protection of a followed policy's traffic, as its router has it. */
@Composable
private fun LeakTab(model: AppModel, config: Config, status: Status, p: Policy, dns: DnsDraft, setDns: (DnsDraft) -> Unit, set: (Policy) -> Unit) {
    Note(
        tr("Covers this policy's apps (every app when it names none) while the policy sends traffic through a tunnel."),
        Modifier.padding(bottom = 4.dp),
    )
    LeakFields(model, config, status, p.leak.withoutAnnounced(), chooses = false, LeakOwner.OfPolicy(p.id), dns, setDns) {
        // Every option is set, also "the tunnel's own" server.
        set(p.copy(leak = if (it.dnsServer.isEmpty()) it.copy(dnsServer = DNS_ANNOUNCED) else it))
    }
}

/** What the editor shows for "the tunnel's own": nothing set. */
private fun Leak.withoutAnnounced(): Leak = if (dnsServer == DNS_ANNOUNCED) copy(dnsServer = "") else this

/** Which of its tunnels the policy uses first. */
@Composable
internal fun UseFirst(model: AppModel, p: Policy, enabled: Boolean, set: (Policy) -> Unit) {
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
internal fun useFirstNote(model: AppModel, p: Policy, listed: Boolean = true): String {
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
    CountryPart(model, p.country) { set(p.copy(country = it)) }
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
