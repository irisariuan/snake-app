@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Record

@Composable
fun ActivityScreen(records: List<Record>, routing: Boolean, model: AppModel) {
    if (records.isEmpty()) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            Note(
                if (routing) "No connection yet. Each new connection shows here with the app that made it and where it went."
                else "Connections show here while Snake is on.",
            )
        }
        return
    }
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 24.dp),
    ) {
        itemsIndexed(records) { _, r ->
            val known = r.app.isNotEmpty()
            val label = if (known) model.label(r.app) else "Unknown app"
            val (viaText, viaColor) = via(r)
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
                                r.policyName.takeIf { it.isNotEmpty() }?.let { "policy $it" },
                                clock(r.time),
                            ).joinToString(" · "),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (r.error.isNotEmpty()) {
                            Text(r.error.replaceFirstChar { it.uppercase() }, color = MaterialTheme.colorScheme.error)
                        }
                    }
                },
                trailingContent = { Text(viaText, color = viaColor, style = MaterialTheme.typography.labelLarge) },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            )
        }
    }
}

@Composable
private fun via(r: Record): Pair<String, Color> = when {
    r.via == "block" -> "Blocked" to MaterialTheme.colorScheme.error
    r.via == "direct" -> "Direct" to MaterialTheme.colorScheme.onSurfaceVariant
    r.via.startsWith("router") -> "Router" to MaterialTheme.colorScheme.tertiary
    else -> r.via to MaterialTheme.colorScheme.primary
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
