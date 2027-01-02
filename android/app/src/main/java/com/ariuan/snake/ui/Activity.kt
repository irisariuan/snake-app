@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.Config
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.ariuan.snake.ActivityItem
import com.ariuan.snake.AppModel
import com.ariuan.snake.Exchange
import com.ariuan.snake.LiveTraffic
import com.ariuan.snake.Record
import com.ariuan.snake.RecordRule
import com.ariuan.snake.RuleUse
import com.ariuan.snake.canChangePolicies
import com.ariuan.snake.newUseOf
import com.ariuan.snake.shownProfile
import com.ariuan.snake.usesOf
import com.ariuan.snake.controlsShown
import com.ariuan.snake.intercepts
import com.ariuan.snake.rulesDisagree
import com.ariuan.snake.tr
import com.ariuan.snake.said
import com.ariuan.snake.capital

private const val PREFS = "activity"
private const val SHOW_LOOKUPS = "show_lookups"

@Composable
fun ActivityScreen(records: List<Record>, routing: Boolean, model: AppModel, test: String = "", onUse: (RuleUse) -> Unit) {
    val config by model.config.collectAsStateWithLifecycle()
    val read by model.recordsRead.collectAsStateWithLifecycle()
    val problem by model.activityProblem.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE) }
    // Whether name lookups show between the connections: remembered.
    var lookups by remember { mutableStateOf(prefs.getBoolean(SHOW_LOOKUPS, true)) }
    var query by rememberSaveable { mutableStateOf("") }
    var shown by remember { mutableStateOf<Record?>(null) }
    var request by remember { mutableStateOf<Exchange?>(null) }
    // Requests are only this phone's own.
    val own = model.there == null
    val traffic = remember { LiveState(model) }
    val scope = rememberCoroutineScope()
    val requests = if (own) traffic.live.events else emptyList()
    val showsTraffic = own && (config.intercepts.on || requests.isNotEmpty())
    if (showsTraffic && routing) Polling(1000) { traffic.read() }
    val interception = remember { InterceptionState(model, looksInStore = false) }
    val intercepts = own && config.intercepts.on
    if (intercepts) Polling(2000) { interception.read() }
    var showsLeft by rememberSaveable { mutableStateOf(false) }
    val left = intercepts && !interception.status?.list.isNullOrEmpty()
    var saving by remember { mutableStateOf<Long?>(null) } // 0: all requests
    var saveProblem by remember(request?.id) { mutableStateOf<String?>(null) }
    SavesHAR(model, saving, onDone = { saving = null }) { id, why ->
        if (id != 0L && id == request?.id) saveProblem = why else model.message.value = why // that would show behind the request
    }
    if (test in TRAFFIC_TESTS) {
        LaunchedEffect(Unit) {
            traffic.keepContent(true)
            if (test == "activity-paused") traffic.hold(listOf("example.com"))
            if (test == "activity-answer") traffic.hold(listOf("example.com"), LiveTraffic.BOTH)
            traffic.read()
            request = traffic.live.events.firstOrNull { it.id == TRAFFIC_TESTS[test]?.toLong() }
        }
    }
    shown?.let { r ->
        RecordDetails(r, model, config, requests.filter { r.conn != 0L && it.conn == r.conn }, onRequest = {
            shown = null
            request = it
        }, onUse = {
            shown = null
            onUse(it)
        }) { shown = null }
    }
    request?.let { e ->
        val on = records.firstOrNull { e.conn != 0L && it.conn == e.conn }
        ExchangeDetails(model, e, traffic.on, on?.let { wentText(it, config) }, on?.let { r -> config.policies.firstOrNull { it.name == r.policyName }?.id }, test == "activity-rule", onConnection = {
            request = null
            shown = on
        }, onSave = {
            saveProblem = null
            saving = e.id
        }, saveProblem) { request = null }
    }

    val q = query.trim().lowercase()
    // Keys from the whole list: a search or the DNS switch does not change them.
    val keyed = remember(records) { Record.rowKeys(records).zip(records) }
    val rows = remember(keyed, requests, lookups, q, config) {
        ActivityItem.list(
            keyed.filter { (_, r) -> (lookups || !r.lookup) && (q.isEmpty() || matches(r, q, model, config)) }.map { (key, r) -> ActivityItem.Connection(key, r) },
            requests.filter { q.isEmpty() || matches(it, q, model) },
        )
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SearchField(query, Modifier.weight(1f)) { query = it }
            FilterChip(
                selected = lookups,
                onClick = {
                    lookups = !lookups
                    prefs.edit { putBoolean(SHOW_LOOKUPS, lookups) }
                },
                label = { Text("DNS") },
                modifier = Modifier.padding(start = 8.dp),
            )
        }
        if (rows.isEmpty()) {
            if (showsTraffic) LiveTrafficBar(traffic, routing, scope) { saving = 0L }
            if (left) LeftAlone(model, interception, showsLeft) { showsLeft = it }
        }
        when {
            rows.isNotEmpty() -> {
                // The keys hold the rows in place while the person reads
                // further down. At the top the list stays at the top, so
                // the newest rows show (without this, the keys would hold
                // the row that was first).
                val list = rememberLazyListState()
                DisposableEffect(rows.first().key, showsTraffic, left) {
                    if (list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset == 0 && !list.isScrollInProgress) {
                        list.requestScrollToItem(0)
                    }
                    onDispose { }
                }
                LazyColumn(
                    state = list,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 24.dp),
                ) {
                    if (showsTraffic) item(key = "live") { LiveTrafficBar(traffic, routing, scope) { saving = 0L } }
                    if (left) item(key = "left") { LeftAlone(model, interception, showsLeft) { showsLeft = it } }
                    items(rows, key = { it.key }) {
                        when (it) {
                            is ActivityItem.Connection -> RecordRow(it.record, model, config) { shown = it.record }
                            is ActivityItem.Request -> RequestRow(it.exchange, model) { request = it.exchange }
                        }
                    }
                }
            }

            records.isEmpty() && problem != null -> Note(problem.orEmpty(), Modifier.padding(horizontal = 16.dp, vertical = 8.dp))

            records.isEmpty() -> if (read) Note(
                if (routing) tr("Nothing yet. Each new connection and name lookup shows here with the app that made it and where it went.")
                else tr("Connections show here while Snake is on."),
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )

            else -> Note(
                if (q.isNotEmpty()) tr("No results") else tr("Only name lookups so far. Turn on DNS to see them."),
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
        }
    }
}

/** The pictures of CI: the switch on, and the request with this number open. */
private val TRAFFIC_TESTS = mapOf("activity-live" to 0, "activity-request" to 1, "activity-picture" to 2, "activity-blocked" to 3, "activity-messages" to 4, "activity-paused" to 5, "activity-rule" to 1, "activity-answer" to 7)

private fun matches(e: Exchange, q: String, model: AppModel): Boolean =
    listOf(e.method, e.address, e.app, if (e.app.isNotEmpty()) model.label(e.app) else "", e.outcome).any { it.lowercase().contains(q) }

/** Search: the app, name, address, policy, where it went; "dns" finds the lookups. */
private fun matches(r: Record, q: String, model: AppModel, config: Config): Boolean {
    if (r.lookup && ("dns".startsWith(q) || "lookup".startsWith(q))) return true
    val text = listOf(
        r.name, r.reverseName, r.dst, r.app, r.program, if (r.app.isNotEmpty()) model.label(r) else "", r.policyName, r.via, config.viaName(r.via), r.error,
        r.answers.joinToString(" "), if (r.lookup) r.asked else "",
    )
    return text.any { it.lowercase().contains(q) }
}

@Composable
private fun RecordRow(r: Record, model: AppModel, config: Config, onClick: () -> Unit) {
    val known = r.app.isNotEmpty()
    val label = if (known) model.label(r) else tr("Unknown app")
    if (r.lookup) {
        val color = if (r.via == "block") MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
        ListItem(
            headlineContent = {
                Text(
                    "DNS  " + r.name + if (r.answers.isNotEmpty()) "  →  " + r.answers.joinToString(", ") else "",
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            },
            leadingContent = { AppIcon(if (known) model.icon(r.app) else null, label) },
            overlineContent = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            supportingContent = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (r.locked) LockIcon()
                    Text(
                        listOfNotNull(r.asked(config), r.policyName.takeIf { it.isNotEmpty() }?.let { tr("policy {0}", it) }, r.took, clock(r.time)).joinToString(" · "),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = color,
                    )
                }
            },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            modifier = Modifier.clickable(onClick = onClick),
        )
        return
    }
    val (viaText, viaColor) = via(r, config)
    ListItem(
        headlineContent = { Text(r.name.ifEmpty { r.dst }, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingContent = { AppIcon(if (known) model.icon(r.app) else null, label) },
        overlineContent = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Column {
                Text(
                    listOfNotNull(
                        r.dst.takeIf { r.name.isNotEmpty() },
                        r.network.uppercase(),
                        r.policyName.takeIf { it.isNotEmpty() }?.let { tr("policy {0}", it) },
                        r.took,
                        clock(r.time),
                    ).joinToString(" · "),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (r.abandoned) {
                    Text(tr("Not used: the app connected another way"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else if (r.error.isNotEmpty()) {
                    Text(capital(r.error), color = MaterialTheme.colorScheme.error)
                } else if (r.noAnswer) {
                    Text(tr("No answer: it connected, but nothing came back"), color = MaterialTheme.colorScheme.error)
                }
                // How it went, in the phrases of the Policies tab.
                if (r.went.isNotEmpty()) Text(said(r.went), maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        },
        trailingContent = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (r.locked) LockIcon(viaColor)
                Text(viaText, color = viaColor, style = MaterialTheme.typography.labelLarge)
            }
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.clickable(onClick = onClick),
    )
}

/** Everything the core recorded about one connection or lookup. */
@Composable
private fun RecordDetails(r: Record, model: AppModel, config: Config, requests: List<Exchange>, onRequest: (Exchange) -> Unit, onUse: (RuleUse) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val rows = buildList {
        add(
            tr("App") to when {
                r.app.isEmpty() -> tr("Unknown ({0} could not name it)", if (model.there == null) tr("Android") else tr("the system there"))
                r.program.isNotEmpty() -> "${model.label(r)}\n${r.program}"
                else -> "${model.label(r)}\n${r.app}"
            },
        )
        if (r.lookup) {
            add(tr("Lookup") to r.name)
            add(tr("Server asked") to r.dst.ifEmpty { tr("None") })
            add(
                tr("Answer") to when {
                    r.via == "block" -> tr("No such name")
                    r.answers.isEmpty() -> tr("No address")
                    else -> r.answers.joinToString("\n")
                },
            )
            add(tr("Went") to r.asked(config))
        } else {
            if (r.name.isNotEmpty()) add(tr("Name") to r.name)
            add(tr("Address") to "${r.dst} · ${r.network.uppercase()}")
            if (r.reverseName.isNotEmpty()) add(tr("Reverse DNS name") to r.reverseName)
        }
        add(tr("Time") to (clock(r.time) ?: r.time))
        r.took?.let { add(tr("Answered in") to it) }
        if (!r.lookup) {
            add(
                tr("Decision") to when (r.action) {
                    "block" -> tr("Block")
                    "direct" -> tr("Direct")
                    else -> tr("Tunnel") + if (r.tunnels.isNotEmpty()) ": " + r.tunnels.joinToString(tr(", then ")) { config.tunnelName(it) } else ""
                } + if (r.killSwitch) tr(" · kill switch on") else "",
            )
        }
        if (r.intercepted) add(tr("Opened by Snake") to tr("Yes, for HTTPS interception"))
        add(tr("Policy") to r.policyName.ifEmpty { tr("None matched") })
        if (r.rule.isNotEmpty()) add(tr("Matched by") to r.rule)
        if (r.against.isNotEmpty()) add(tr("Problem") to rulesDisagree(r.rule, r.against))
        if (!r.lookup) add(tr("Went") to wentText(r, config))
        if (r.error.isNotEmpty() && !r.abandoned) add(tr("Problem") to capital(r.error))
        if (r.noAnswer && r.error.isEmpty() && !r.abandoned) add(tr("Problem") to tr("No answer: it connected, but nothing came back"))
    }
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
        title = { Text(r.name.ifEmpty { r.dst }, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                rows.forEach { (title, value) ->
                    Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(value, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(bottom = 10.dp))
                }
                if (requests.isNotEmpty()) {
                    Text(tr("Requests"), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    requests.forEach { e ->
                        Column(Modifier.fillMaxWidth().clickable { onRequest(e) }.padding(vertical = 6.dp)) {
                            Text("${e.method} ${e.path}".controlsShown().take(300), style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(e.detail(""), style = MaterialTheme.typography.bodySmall, color = if (e.failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
                val rules = r.rules(model.label(r))
                if (rules.isNotEmpty()) {
                    Text(tr("Use in a policy"), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    rules.forEach { rule ->
                        if (r.canChangePolicies) UseRule(rule, rules, r, model, config, onUse)
                        else TextButton(onClick = { copyText(context, tr("Rule"), rule.second) }) { Text(tr("Copy rule for {0}", rule.first)) }
                    }
                    Text(if (r.canChangePolicies) tr("The policy opens with the rule added. Nothing changes until you save it.") else tr("Paste a copied rule into a policy\u2019s rules."), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        },
    )
}

/** "Add github.com to…": the policies that can take the rule, a new one, and the rule to copy. */
@Composable
private fun UseRule(rule: RecordRule, all: List<RecordRule>, r: Record, model: AppModel, config: Config, onUse: (RuleUse) -> Unit) {
    val context = LocalContext.current
    val status by model.status.collectAsStateWithLifecycle()
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { open = true }) { Text(tr("Add {0} to\u2026", rule.first)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            val profile = config.shownProfile(status)
            remember(config, rule, all, r.policy, profile) { config.usesOf(rule, all, r.policy, profile) }.forEach { use ->
                DropdownMenuItem(text = { Text(use.policy.name.ifBlank { tr("Policy") }) }, onClick = {
                    open = false
                    onUse(use)
                })
            }
            HorizontalDivider()
            DropdownMenuItem(text = { Text(tr("New policy\u2026")) }, onClick = {
                open = false
                onUse(config.newUseOf(rule, all, r.policy, profile, intercepts = model.there == null))
            })
            DropdownMenuItem(text = { Text(tr("Copy rule")) }, onClick = {
                open = false
                copyText(context, tr("Rule"), rule.second)
            })
        }
    }
}

private fun wentText(r: Record, config: Config): String =
    if (r.abandoned) tr("Not used: the app connected another way") else said(r.went).ifEmpty { config.viaName(r.via).ifEmpty { tr("nowhere") } }

@Composable
private fun via(r: Record, config: Config): Pair<String, Color> = when {
    r.abandoned -> tr("Not used") to MaterialTheme.colorScheme.onSurfaceVariant
    r.via == "block" -> tr("Blocked") to MaterialTheme.colorScheme.error
    r.via == "direct" -> tr("Direct") to MaterialTheme.colorScheme.onSurfaceVariant
    r.straight -> tr("Server") to MaterialTheme.colorScheme.tertiary
    r.via.startsWith("router") -> tr("Router") to MaterialTheme.colorScheme.tertiary
    else -> config.viaName(r.via) to MaterialTheme.colorScheme.primary
}

/** The lock of protected traffic (through a tunnel or the router), as on the Tunnels tab. */
@Composable
private fun LockIcon(tint: Color = MaterialTheme.colorScheme.primary) {
    Icon(
        Icons.Filled.Lock,
        contentDescription = tr("Protected"),
        tint = tint,
        modifier = Modifier.padding(end = 4.dp).size(14.dp),
    )
}

/** The time of day out of an RFC 3339 time, as this device writes it: "9:40:07 AM". */
private fun clock(time: String): String? {
    val t = time.indexOf('T')
    return if (t >= 0 && time.length >= t + 9) {
        try {
            java.time.OffsetDateTime.parse(time).toInstant().clock()
        } catch (e: Exception) {
            time.substring(t + 1, t + 9)
        }
    } else {
        null
    }
}
