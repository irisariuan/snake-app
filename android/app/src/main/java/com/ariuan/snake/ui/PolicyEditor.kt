@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.withPolicyIn
import com.ariuan.snake.profilesForNewPolicy
import com.ariuan.snake.profilesUsing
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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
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
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.unit.dp
import com.ariuan.snake.ACTION_BLOCK
import com.ariuan.snake.ACTION_DIRECT
import com.ariuan.snake.ACTION_TUNNEL
import com.ariuan.snake.ACTION_VIA
import com.ariuan.snake.AppModel
import com.ariuan.snake.BLOCK_ALWAYS
import com.ariuan.snake.BLOCK_NEVER
import com.ariuan.snake.Config
import com.ariuan.snake.Editing
import com.ariuan.snake.FALLBACK_BLOCK
import com.ariuan.snake.FALLBACK_TUNNELS
import com.ariuan.snake.InstalledApp
import com.ariuan.snake.Policy
import com.ariuan.snake.Rule
import com.ariuan.snake.RuleKind
import com.ariuan.snake.Status
import com.ariuan.snake.appRule
import com.ariuan.snake.locationOf
import com.ariuan.snake.packageOfRule
import com.ariuan.snake.Problem
import com.ariuan.snake.RULES_APPS
import com.ariuan.snake.RULES_SITES
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.RuleText
import com.ariuan.snake.rules
import com.ariuan.snake.typedRule
import com.ariuan.snake.with
import com.ariuan.snake.without
import androidx.compose.material3.Tab as TabItem

/** The editor's tabs, in order; pictures open one by its name. */
val policyTabs = listOf("Rules", "Away", "Routers", "Leak protection")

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
    var p by rememberDraft(drafts, "policy") { original ?: config.newPolicy() }
    // The profiles it is in; a new policy joins the running profile, else the default.
    var inProfiles by rememberDraft(drafts, "policy.profiles") { if (original != null) config.profilesUsing(original.id) else config.profilesForNewPolicy(status.profile) }
    var tab by rememberSaveable { mutableStateOf(startTab.coerceIn(0, policyTabs.size - 1)) }
    var saving by remember { mutableStateOf(false) }
    // The rules as text (with comments and blank lines while editing),
    // and the core's last check of each box.
    var appsText by rememberDraft(drafts, "policy.apps") { RuleText.appsText(p) + if (sampleRules) "\n# browsers\napp:id:chr" else "" }
    var sitesText by rememberDraft(drafts, "policy.sites") {
        RuleText.sitesText(p) + if (sampleRules) "\n**.video.example # streaming\n=example.org\nexa mple.com" else ""
    }
    var appsCheck by rememberDraft<RuleCheck?>(drafts, "policy.appsCheck") { null }
    var sitesCheck by rememberDraft<RuleCheck?>(drafts, "policy.sitesCheck") { null }
    // What it was opened with, and the names there were: another app may
    // change them meanwhile (a computer's policies).
    val base = rememberDraft(drafts, "policy.base") { original?.let { it to config.profilesUsing(it.id) } }
    val names = rememberDraft(drafts, "policy.names") { config.policies.map { it.name }.toSet() }
    val rules = RuleBoxes(
        apps = appsText,
        sites = sitesText,
        setApps = { appsText = it; p = RuleText.apply(it, sitesText, p) },
        setSites = { sitesText = it; p = RuleText.apply(appsText, it, p) },
        checkedApps = { appsCheck = it },
        checkedSites = { sitesCheck = it },
        focusApps = sampleRules,
    )

    val save: () -> Unit = save@{
        // A line saving would refuse: say which, and keep editing.
        val problem = rulesProblem("Apps", RULES_APPS, appsText, appsCheck) ?: rulesProblem("Sites", RULES_SITES, sitesText, sitesCheck)
        if (problem != null) {
            model.report(Problem("Could not save", problem))
            tab = 0
            return@save
        }
        val now = model.config.value
        val has = base.value?.first?.id?.let { id -> now.policies.firstOrNull { it.id == id } }
        if (!model.unchanged(base, has?.let { it to now.profilesUsing(it.id) })) return@save
        val name = p.name.trim()
        if (has == null && !model.isNewName(names, now.policies.map { it.name }, name)) return@save
        // A new one's number may have been taken while the editor was open.
        val out = p.copy(id = has?.id ?: now.newPolicy().id, name = name)
        val policies = if (has == null) now.policies + out else now.policies.map { if (it.id == out.id) out else it }
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(now.copy(policies = policies).withPolicyIn(out.id, inProfiles), edit = Editing.OfPolicy(has?.id))
        onDone()
    }

    Scaffold(
        topBar = {
            Column {
                TopAppBar(
                    title = { Text(if (original == null) "New policy" else p.name.ifBlank { "Policy" }) },
                    navigationIcon = {
                        IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                    },
                    actions = {
                        TextButton(onClick = save, enabled = !saving && p.name.isNotBlank()) { Text("Save") }
                    },
                )
                PrimaryScrollableTabRow(selectedTabIndex = tab, edgePadding = 8.dp) {
                    policyTabs.forEachIndexed { i, title ->
                        TabItem(selected = tab == i, onClick = { tab = i }, text = { Text(title) })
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
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(top = 12.dp, bottom = 32.dp),
            ) {
                when (tab) {
                    0 -> RulesTab(model, config, p, rules, inProfiles, { inProfiles = it }) { p = it }
                    1 -> AwayTab(model, config, p) { p = it }
                    2 -> RoutersTab(model, config, status, p, startRouter) { p = it }
                    else -> LeakTab(config, p) { p = it }
                }
                if (tab == 0 && original != null) {
                    Spacer(Modifier.height(16.dp))
                    OutlinedButton(
                        onClick = {
                            // Shown at once; a refusal undoes it with a message (AppModel.save).
                            val now = model.config.value
                            model.save(now.copy(policies = now.policies.filter { it.id != original.id }))
                            onDone()
                        },
                        enabled = !saving,
                    ) { Text("Delete policy", color = MaterialTheme.colorScheme.error) }
                }
            }
        }
    }
}

/** A switch with its explanation beside it. */
@Composable
fun SwitchRow(title: String, text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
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
        Switch(checked = checked, onCheckedChange = onChange, modifier = Modifier.padding(start = 12.dp))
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
    /** Put the cursor in the apps box at once (demo pictures). */
    val focusApps: Boolean = false,
)

/** Why the rules of a box cannot be saved ("Line 3 of Sites: …"), or null. */
private fun rulesProblem(box: String, mode: String, text: String, check: RuleCheck?): String? {
    check?.lines?.firstOrNull { it.error.isNotEmpty() }?.let { return "Line ${it.line} of $box: ${it.error}." }
    return RuleText.parse(text, mode).firstOrNull { it.problem != null }?.let { "Line ${it.number} of $box needs ${it.problem}." }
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
    // Which list the app picker fills: null when it is closed.
    var picking by rememberSaveable { mutableStateOf<RuleKind?>(null) }
    var addingFolder by rememberSaveable { mutableStateOf(false) }

    OutlinedTextField(
        value = p.name,
        onValueChange = { set(p.copy(name = it)) },
        label = { Text("Name") },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )

    if (config.folders.isNotEmpty() || p.folder.isNotEmpty()) {
        SectionTitle("Folder")
        val names = (config.folders.map { it.name } + p.folder).filter { it.isNotEmpty() }.distinct()
        Choice(listOf("" to "None") + names.map { it to config.folderPath(it) }, p.folder) { set(p.copy(folder = it)) }
    }

    if (config.profiles.isNotEmpty()) {
        SectionTitle("On in")
        Note("Each profile keeps its own on and off for every policy: switching profile switches the policies too. The switch in the policy list changes the profile running now.")
        config.profiles.forEach { pr ->
            SwitchRow(pr.name.ifEmpty { "Profile ${pr.id}" }, if (pr.id == config.defaultProfile) "Default profile" else "", pr.id in inProfiles) {
                setProfiles(if (it) inProfiles + pr.id else inProfiles - pr.id)
            }
        }
        SwitchRow("When no profile runs", "", p.enabled) { set(p.copy(enabled = it)) }
    }

    SwitchRow(
        "Route all traffic",
        if (p.apps.isEmpty()) {
            "Takes every connection of every app, except to the local network. Policies above it in the list still go first."
        } else {
            "Takes every connection of the apps below, except to the local network."
        },
        p.allTraffic,
    ) { set(p.copy(allTraffic = it)) }

    // Apps first: the core checks them first.
    SectionTitle("Apps")
    RuleEditor(
        model = model,
        text = rules.apps,
        onChange = rules.setApps,
        mode = RULES_APPS,
        label = "Apps",
        placeholder = if (there == null) "app:id:com.android.chrome" else "app:/Applications/Safari.app",
        onCheck = rules.checkedApps,
        autoFocus = rules.focusApps,
    )
    if (there == null) FlowRow(modifier = Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FilledTonalButton(onClick = { picking = RuleKind.App }) { Text("Add app") }
        OutlinedButton(onClick = { picking = RuleKind.ExcludedApp }) { Text("Exclude apps") }
        OutlinedButton(onClick = { addingFolder = true }) { Text("Add folder") }
    }
    if (there != null) {
        Note(
            "One app per line. app: an app this policy covers, !app: an app it leaves out, # a comment. " +
                "After app: write the path of the app or its program on ${there.here}; other ways to name one are suggested as you type. " +
                "app[tag=web;route=false]: and a path only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. " +
                "No apps: the policy covers every app.",
        )
    } else Note(
        "One app per line. app: an app this policy covers, !app: an app it leaves out, # a comment. " +
            "After app: write id:<package name> (suggested as you type), folder:/path (every app installed in it, for example /system for the apps that came with the phone), " +
            "exact:/path/base.apk (that file) or where:pattern (** is any number of folders). " +
            "Android tells Snake only which app a connection belongs to, so there are no rules by running process, process id, program name or parent program here. " +
            "app[tag=web;route=false]:id:com.android.chrome only gives the app a name: then just the lines app[tag=web]:… under Sites and addresses are routed for it. " +
            "Without route=false the app is covered as usual; apps with the same tag are a group. " +
            "No apps: the policy covers every app.",
    )
    // The apps named by package, with their icons, to see at a glance which they are.
    val named = p.apps.mapNotNull { packageOfRule(it) } + p.excludeApps.mapNotNull { packageOfRule(it) }
    if (named.isNotEmpty() && there == null) {
        FlowRow(modifier = Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            named.distinct().forEach { pkg ->
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
                    AppIcon(model.icon(pkg), model.label(pkg))
                    Text(
                        model.label(pkg) + if (p.excludeApps.any { packageOfRule(it) == pkg }) " (left out)" else "",
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(start = 6.dp),
                    )
                }
            }
        }
    }

    SectionTitle("Sites and addresses")
    RuleEditor(
        model = model,
        text = rules.sites,
        onChange = rules.setSites,
        mode = RULES_SITES,
        label = "Rules",
        placeholder = "example.com",
        onCheck = rules.checkedSites,
        appsText = rules.apps,
    )
    Note(
        "One rule per line; words and sites seen lately are suggested as you type, and a wavy underline marks a line that needs fixing. " +
            "example.com is a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, " +
            "cidr:203.0.113.0/24 or a bare address a range, # a comment. " +
            "With apps above, only these sites in those apps; with no rules here, everything those apps do. " +
            "app[tag=web]:example.com is a site for the apps with that tag only, ${if (there == null) "app:(id:com.android.chrome):example.com" else "app:(name:curl):example.com"} for one app that needs no line above.",
    )
    val lists = p.rules.filter { it.kind == RuleKind.RuleList }
    if (lists.isNotEmpty()) {
        SectionTitle("Rule lists")
        RuleRows(model, lists) { set(p.without(it)) }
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
            title = if (leftOut) "Exclude apps" else "Choose apps",
            chosen = current.mapNotNull { packageOfRule(it) }.toSet(),
            onDismiss = { picking = null },
            onChosen = { packages ->
                rules.setApps(RuleText.choosing(rules.apps, packages, p, leftOut))
                picking = null
            },
        )
    }
}

/** Rule rows with a button to remove each. */
@Composable
private fun RuleRows(model: AppModel, rules: List<Rule>, onRemove: (Rule) -> Unit) {
    if (rules.isEmpty()) return
    Group {
        rules.forEachIndexed { i, rule ->
            val pkg = if (rule.kind == RuleKind.App || rule.kind == RuleKind.ExcludedApp) packageOfRule(rule.value) else null
            val title = when {
                pkg != null -> model.label(pkg)
                rule.kind == RuleKind.Asn -> "AS${rule.value}"
                else -> rule.value
            }
            GroupItem(
                index = i,
                count = rules.size,
                title = title,
                supporting = when {
                    pkg != null -> "${rule.kind.label} · $pkg"
                    locationOf(rule.value) == "folder" -> "${rule.kind.label}s installed in this folder"
                    locationOf(rule.value) == "exact" -> "${rule.kind.label} with exactly this file"
                    locationOf(rule.value) == "where" -> "${rule.kind.label}s whose install path fits this pattern"
                    else -> rule.kind.label
                },
                leading = if (pkg != null) {
                    { AppIcon(model.icon(pkg), title) }
                } else {
                    null
                },
                trailing = {
                    IconButton(onClick = { onRemove(rule) }) { Icon(Icons.Filled.Close, contentDescription = "Remove") }
                },
            )
        }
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
        title = { Text("Add folder") },
        text = {
            Column {
                Choice(
                    listOf("/system" to "/system", "/product" to "/product", "/system_ext" to "/system_ext", "/vendor" to "/vendor", "/data/app" to "/data/app"),
                    path.trim(),
                ) { path = it }
                OutlinedTextField(
                    value = path,
                    onValueChange = { path = it },
                    label = { Text("Folder") },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 8.dp),
                )
                Note("/system, /product, /system_ext and /vendor hold the apps that came with the phone; /data/app the ones installed later.")
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .toggleable(value = exclude, role = Role.Checkbox, onValueChange = { exclude = it }),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(checked = exclude, onCheckedChange = null)
                    Text("Exclude these apps instead", modifier = Modifier.padding(start = 12.dp))
                }
            }
        },
        confirmButton = {
            Button(onClick = { onAdd(Rule(if (exclude) RuleKind.ExcludedApp else RuleKind.App, "folder:" + path.trim().trimEnd('/'))) }, enabled = ok) {
                Text("Add")
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** Away from every saved router: this device's tunnels, through a router, direct or blocked. */
@Composable
private fun AwayTab(model: AppModel, config: Config, p: Policy, set: (Policy) -> Unit) {
    Note("What happens to this policy's connections on networks that have none of your saved routers.", Modifier.padding(bottom = 4.dp))
    Choice(
        listOf(ACTION_TUNNEL to ownTunnels(model), ACTION_VIA to "Through a router", ACTION_DIRECT to "Direct", ACTION_BLOCK to "Block"),
        p.effectiveAction,
    ) { set(p.copy(action = if (it == ACTION_TUNNEL) "" else it)) }

    val inherited = config.inherited(p)
    val above = if (config.folder(p.folder) != null) "As the folder" else "As the global settings"
    val usesTunnels = p.effectiveAction == ACTION_TUNNEL || (p.effectiveAction == ACTION_VIA && p.viaFallback != FALLBACK_BLOCK)

    if (p.effectiveAction == ACTION_VIA) {
        SectionTitle("Which router")
        if (config.routers.isEmpty()) {
            Note("No router is saved yet. Save one on the ${routersPage(model)} while ${model.here} is on its network.")
        } else {
            Choice(config.routers.map { it.key to it.label }, p.via) { set(p.copy(via = it)) }
            val r = config.savedRouter(p.via)
            Note(
                when {
                    r == null -> "Choose the router that routes these connections by its own policies."
                    r.tunnel.isEmpty() -> "${r.label} has no tunnel of ${model.here} that reaches it yet (${routersPage(model)}, tap the router). Until then the choice below is used."
                    else -> "These connections go to ${r.label} through the tunnel ${config.tunnelName(r.tunnel)}, and it routes them by its own policies."
                },
            )
        }
        SectionTitle("When that router cannot be reached")
        Choice(
            listOf(FALLBACK_TUNNELS to if (model.there == null) "Use my tunnels" else "Use its tunnels", FALLBACK_BLOCK to "Block"),
            p.viaFallback.ifEmpty { FALLBACK_TUNNELS },
        ) { set(p.copy(viaFallback = if (it == FALLBACK_TUNNELS) "" else it)) }
    }

    if (usesTunnels) {
        SectionTitle("Tunnels, in the order they are tried")
        TunnelOrder(model, config, p.tunnels) { set(p.copy(tunnels = it)) }
        if (p.tunnels.isEmpty() && config.tunnels.isNotEmpty()) {
            Note(
                if (inherited.tunnels.isEmpty()) "No tunnel is chosen, here or in the settings above this policy."
                else "None chosen here, so it uses ${inherited.tunnels.joinToString(", then ") { config.tunnelName(it) }} (${above.lowercase()} says).",
            )
        }
        TriState(
            "Kill switch",
            "When none of the tunnels works, block these connections instead of letting them out directly.",
            p.killSwitch, inherited.killSwitch ?: false, above,
        ) { set(p.copy(killSwitch = it)) }
    }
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
    Note("What happens to this policy's connections while ${model.here} is on a saved router's network.", Modifier.padding(bottom = 4.dp))
    Choice(
        config.routers.map { r ->
            val chosen = p.atRouters[r.key]?.isSet == true
            r.key to (r.label + if (chosen) " (set up)" else "")
        } + (OTHER_ROUTERS to "Other routers"),
        picked,
    ) { picked = it }

    val r = config.savedRouter(picked)
    if (r == null) {
        SectionTitle("At other routers")
        val names = config.routers.flatMap { it.offered }.distinct()
        PlaceChooser(model, config, p.otherRouters, null, "Not chosen", names) { set(p.copy(otherRouters = it)) }
        Note(
            "Holds at saved routers that have no choice of their own here, and at routers you save later. " +
                if (p.otherRouters.isSet) {
                    "A router that does not have the named policy handles these connections by itself."
                } else if (p.effectiveAction == ACTION_TUNNEL) {
                    "Not chosen: the router decides, as a policy with tunnels always did at home."
                } else {
                    "Not chosen: the same as away (${placeText(com.ariuan.snake.Place(p.effectiveAction, p.via), config, model.here)})."
                },
        )
        if (config.routers.isEmpty()) {
            Note("No router is saved yet. On a network with a snake router, save it on the ${routersPage(model)}; then it shows in the picker above.")
        }
        return
    }
    val here = home.state == "home" && home.key == r.key
    SectionTitle("At " + r.label + (if (r.group.isNotEmpty() && r.group != r.name) " (${r.group})" else "") + if (here) " · here now" else "")
    val names = ((if (here) home.policies.map { it.name } else emptyList()) + r.offered).distinct()
    val place = p.atRouters[r.key] ?: com.ariuan.snake.Place()
    if (!place.isSet) {
        // Not set up: it does what "Other routers" says.
        Note("Not set up for this router, so it does as for other routers: ${placeText(p.placeAt(r.key), config, model.here)}.")
        FilledTonalButton(
            onClick = { set(p.copy(atRouters = p.atRouters + (r.key to p.placeAt(r.key)))) },
            modifier = Modifier.padding(top = 4.dp),
        ) { Text("Set up for this router") }
        return
    }
    PlaceChooser(model, config, place, r, null, names) { pl -> set(p.copy(atRouters = p.atRouters + (r.key to pl))) }
    if (names.isEmpty()) Note("This router's policies show here once ${model.here} has been on its network with Snake on.")
    TextButton(onClick = { set(p.copy(atRouters = p.atRouters - r.key)) }) { Text("Do as for other routers instead") }
}

/** Leak protection of this policy's traffic. */
@Composable
private fun LeakTab(config: Config, p: Policy, set: (Policy) -> Unit) {
    val above = if (config.folder(p.folder) != null) "As the folder" else "As the global settings"
    Note(
        "Covers this policy's apps (every app when it names none) while the policy sends traffic through a tunnel.",
        Modifier.padding(bottom = 4.dp),
    )
    LeakFields(p.leak, config.inherited(p).leak, above) { set(p.copy(leak = it)) }
    val wide = buildList {
        if (config.blockDot == BLOCK_ALWAYS) add("DNS over TLS is refused for every app")
        if (config.blockDot == BLOCK_NEVER) add("DNS over TLS is never refused")
        if (config.blockDoh == BLOCK_ALWAYS) add("DNS over HTTPS is refused for every app")
        if (config.blockDoh == BLOCK_NEVER) add("DNS over HTTPS is never refused")
    }
    if (wide.isNotEmpty()) Note("The device-wide settings win here: " + wide.joinToString("; ") + ".")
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
                    placeholder = { Text("Search") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                val all = apps
                if (all == null) {
                    Text("Reading the installed apps…", modifier = Modifier.padding(top = 16.dp))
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
        confirmButton = { if (!single) Button(onClick = { onChosen(picked) }) { Text("Done") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
