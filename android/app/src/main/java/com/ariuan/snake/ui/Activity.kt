@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.Config
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.ariuan.snake.AppModel
import com.ariuan.snake.Record

private const val PREFS = "activity"
private const val SHOW_LOOKUPS = "show_lookups"

@Composable
fun ActivityScreen(records: List<Record>, routing: Boolean, model: AppModel) {
    val config by model.config.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE) }
    // Whether name lookups show between the connections: remembered.
    var lookups by remember { mutableStateOf(prefs.getBoolean(SHOW_LOOKUPS, true)) }
    var query by remember { mutableStateOf("") }
    var shown by remember { mutableStateOf<Record?>(null) }
    shown?.let { r -> RecordDetails(r, model, config) { shown = null } }

    val q = query.trim().lowercase()
    // Keys from the whole list, so a search or the DNS switch does not change them.
    val keyed = remember(records) { records.zip(Record.rowKeys(records)) }
    val rows = keyed.filter { (r, _) ->
        (lookups || !r.lookup) && (q.isEmpty() || matches(r, q, model, config))
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("Search") },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = {
                    if (query.isNotEmpty()) IconButton(onClick = { query = "" }) { Icon(Icons.Filled.Close, contentDescription = "Clear") }
                },
                singleLine = true,
                modifier = Modifier.weight(1f),
            )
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
        when {
            records.isEmpty() -> Note(
                if (routing) "Nothing yet. Each new connection and name lookup shows here with the app that made it and where it went."
                else "Connections show here while Snake is on.",
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )

            rows.isEmpty() -> Note(
                if (q.isNotEmpty()) "No results" else "Only name lookups so far. Turn on DNS to see them.",
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )

            else -> LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                // Stable keys keep the rows (and the scroll place) as new records come in.
                items(rows, key = { it.second }) { (r, _) -> RecordRow(r, model, config) { shown = r } }
            }
        }
    }
}

/** Search: the app, name, address, policy, where it went; "dns" finds the lookups. */
private fun matches(r: Record, q: String, model: AppModel, config: Config): Boolean {
    if (r.lookup && ("dns".startsWith(q) || "lookup".startsWith(q))) return true
    val text = listOf(
        r.name, r.dst, r.app, if (r.app.isNotEmpty()) model.label(r.app) else "", r.policyName, r.via, config.viaName(r.via), r.error,
        r.answers.joinToString(" "), if (r.lookup) r.asked else "",
    )
    return text.any { it.lowercase().contains(q) }
}

@Composable
private fun RecordRow(r: Record, model: AppModel, config: Config, onClick: () -> Unit) {
    val known = r.app.isNotEmpty()
    val label = if (known) model.label(r.app) else "Unknown app"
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
                        listOfNotNull(r.asked(config), r.policyName.takeIf { it.isNotEmpty() }?.let { "policy $it" }, clock(r.time)).joinToString(" · "),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = color,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Took(r)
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
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        listOfNotNull(
                            r.dst.takeIf { r.name.isNotEmpty() },
                            r.network.uppercase(),
                            r.policyName.takeIf { it.isNotEmpty() }?.let { "policy $it" },
                            clock(r.time),
                        ).joinToString(" · "),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Took(r)
                }
                if (r.abandoned) {
                    Text("Not used: the app connected another way", color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else if (r.error.isNotEmpty()) {
                    Text(r.error.replaceFirstChar { it.uppercase() }, color = MaterialTheme.colorScheme.error)
                } else if (r.noAnswer) {
                    Text("No answer: it connected, but nothing came back", color = MaterialTheme.colorScheme.error)
                }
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
private fun RecordDetails(r: Record, model: AppModel, config: Config, onClose: () -> Unit) {
    val rows = buildList {
        add("App" to if (r.app.isEmpty()) "Unknown (Android could not name it)" else "${model.label(r.app)}\n${r.app}")
        if (r.lookup) {
            add("Lookup" to r.name)
            add("Server asked" to r.dst.ifEmpty { "None" })
            add(
                "Answer" to when {
                    r.via == "block" -> "No such name"
                    r.answers.isEmpty() -> "No address"
                    else -> r.answers.joinToString("\n")
                },
            )
            add("Went" to r.asked(config))
        } else {
            if (r.name.isNotEmpty()) add("Name" to r.name)
            add("Address" to "${r.dst} · ${r.network.uppercase()}")
        }
        add("Time" to (clock(r.time) ?: r.time))
        r.tookText?.let { add("Answered in" to it) }
        if (!r.lookup) {
            add(
                "Decision" to when (r.action) {
                    "block" -> "Block"
                    "direct" -> "Direct"
                    else -> "Tunnel" + if (r.tunnels.isNotEmpty()) ": " + r.tunnels.joinToString(", then ") { config.tunnelName(it) } else ""
                } + if (r.killSwitch) " · kill switch on" else "",
            )
        }
        add("Policy" to r.policyName.ifEmpty { "None matched" })
        if (r.rule.isNotEmpty()) add("Matched by" to r.rule)
        if (!r.lookup) add("Went" to if (r.abandoned) "Not used: the app connected another way" else config.viaName(r.via).ifEmpty { "nowhere" })
        if (r.error.isNotEmpty() && !r.abandoned) add("Problem" to r.error.replaceFirstChar { it.uppercase() })
        if (r.noAnswer && r.error.isEmpty() && !r.abandoned) add("Problem" to "No answer: it connected, but nothing came back")
    }
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text("Close") } },
        title = { Text(r.name.ifEmpty { r.dst }, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                rows.forEach { (title, value) ->
                    Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(value, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(bottom = 10.dp))
                }
            }
        },
    )
}

@Composable
private fun via(r: Record, config: Config): Pair<String, Color> = when {
    r.abandoned -> "Not used" to MaterialTheme.colorScheme.onSurfaceVariant
    r.via == "block" -> "Blocked" to MaterialTheme.colorScheme.error
    r.via == "direct" -> "Direct" to MaterialTheme.colorScheme.onSurfaceVariant
    r.via.startsWith("router") -> "Router" to MaterialTheme.colorScheme.tertiary
    else -> config.viaName(r.via) to MaterialTheme.colorScheme.primary
}

/** " · 182 ms" after a row's line: how long the answer took, orange from one second (as on the Mac). */
@Composable
private fun Took(r: Record) {
    val took = r.tookText ?: return
    Text(
        " · $took",
        maxLines = 1,
        color = if (r.slow) SLOW else Color.Unspecified,
        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"),
    )
}

/** Orange for a slow answer: Material has no orange role, so the colour is fixed (readable on light and dark). */
private val SLOW = Color(0xFFE8710A)

/** The lock of protected traffic (through a tunnel or the router), as on the Tunnels tab. */
@Composable
private fun LockIcon(tint: Color = MaterialTheme.colorScheme.primary) {
    Icon(
        Icons.Filled.Lock,
        contentDescription = "Protected",
        tint = tint,
        modifier = Modifier.padding(end = 4.dp).size(14.dp),
    )
}

/** "09:40:07" out of an RFC 3339 time. */
private fun clock(time: String): String? {
    val t = time.indexOf('T')
    return if (t >= 0 && time.length >= t + 9) {
        try {
            java.time.OffsetDateTime.parse(time).atZoneSameInstant(java.time.ZoneId.systemDefault())
                .toLocalTime().withNano(0).toString()
        } catch (e: Exception) {
            time.substring(t + 1, t + 9)
        }
    } else {
        null
    }
}
