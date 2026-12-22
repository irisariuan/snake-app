@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.label

import android.graphics.drawable.Drawable
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ariuan.snake.ACTION_BLOCK
import com.ariuan.snake.ACTION_DIRECT
import com.ariuan.snake.ACTION_TUNNEL
import com.ariuan.snake.ACTION_VIA
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.DNS_ANNOUNCED
import com.ariuan.snake.LEAK_IPV6_BLOCK
import com.ariuan.snake.LEAK_IPV6_TUNNEL
import com.ariuan.snake.Leak
import com.ariuan.snake.PLACE_ROUTER_DECIDES
import com.ariuan.snake.PLACE_ROUTER_POLICY
import com.ariuan.snake.Place
import com.ariuan.snake.RouterLink
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toBitmap

/** A heading over a group of rows. */
@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleSmallEmphasized,
        color = MaterialTheme.colorScheme.primary,
        modifier = modifier.padding(start = 16.dp, top = 20.dp, bottom = 8.dp),
    )
}

/** Rows that belong together: the expressive segmented list. */
@Composable
fun Group(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap),
        content = content,
    )
}

/** One row of a Group; index and count give the first and last rows their rounder corners. */
@Composable
fun GroupItem(
    index: Int,
    count: Int,
    title: String,
    modifier: Modifier = Modifier,
    supporting: String? = null,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    supportingIcon: (@Composable () -> Unit)? = null,
) {
    val shapes = ListItemDefaults.segmentedShapes(index = index, count = count)
    val sup: (@Composable () -> Unit)? = if (supporting != null) {
        {
            if (supportingIcon != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    supportingIcon()
                    Text(supporting)
                }
            } else {
                Text(supporting)
            }
        }
    } else {
        null
    }
    if (onClick != null) {
        SegmentedListItem(
            onClick = onClick,
            shapes = shapes,
            modifier = modifier,
            leadingContent = leading,
            trailingContent = trailing,
            supportingContent = sup,
        ) { Text(title) }
    } else {
        SegmentedListItem(
            shapes = shapes,
            modifier = modifier,
            leadingContent = leading,
            trailingContent = trailing,
            supportingContent = sup,
        ) { Text(title) }
    }
}

/** An app's icon, or a plain disc with its first letter. */
@Composable
fun AppIcon(icon: Drawable?, label: String, modifier: Modifier = Modifier) {
    if (icon != null) {
        val bitmap = remember(icon) { icon.toBitmap(96, 96).asImageBitmap() }
        Image(bitmap = bitmap, contentDescription = null, modifier = modifier.size(40.dp))
    } else {
        Box(
            modifier = modifier
                .size(40.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.secondaryContainer),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = label.take(1).uppercase(),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSecondaryContainer,
            )
        }
    }
}

/** Text explaining something, under a group. */
@Composable
fun Note(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier.padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

/** Chips of which one is chosen. */
@Composable
fun <T> Choice(
    options: List<Pair<T, String>>,
    chosen: T,
    modifier: Modifier = Modifier,
    icon: ((T) -> (@Composable () -> Unit)?)? = null,
    onChoose: (T) -> Unit,
) {
    FlowRow(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEach { (value, label) ->
            FilterChip(selected = value == chosen, onClick = { onChoose(value) }, label = { Text(label) }, leadingIcon = icon?.invoke(value))
        }
    }
}

/**
 * A switch that may be left to the level above. inherited is what that
 * level gives (null: there is no level above, so it is only on or off).
 */
@Composable
fun TriState(title: String, text: String, value: Boolean?, inherited: Boolean?, above: String, onChange: (Boolean?) -> Unit) {
    Column(Modifier.padding(top = 12.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (inherited == null) {
            Choice(listOf(true to "On", false to "Off"), value ?: false) { onChange(if (it) true else null) }
        } else {
            Choice(
                listOf<Pair<Boolean?, String>>(null to "$above (${if (inherited) "on" else "off"})", true to "On", false to "Off"),
                value,
                onChoose = onChange,
            )
        }
    }
}

/**
 * Tunnels in the order they are tried: the chosen ones as rows that
 * move up and down, the others as chips to add.
 */
@Composable
fun TunnelOrder(model: AppModel, config: Config, tunnels: List<String>, onChange: (List<String>) -> Unit) {
    if (config.tunnels.isEmpty()) {
        Note("There is no tunnel yet. Add one on the ${model.page("Tunnels")}.")
        return
    }
    if (tunnels.isNotEmpty()) {
        Group {
            tunnels.forEachIndexed { i, id ->
                GroupItem(
                    index = i,
                    count = tunnels.size,
                    title = config.tunnelName(id),
                    supporting = when {
                        config.tunnel(id) == null -> "This tunnel is gone"
                        i == 0 -> "Tried first"
                        else -> "Used when the ones above do not work"
                    },
                    leading = { Text("${i + 1}", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                    trailing = {
                        Row {
                            IconButton(
                                onClick = { onChange(tunnels.toMutableList().also { it.add(i - 1, it.removeAt(i)) }) },
                                enabled = i > 0,
                            ) { Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Try earlier") }
                            IconButton(
                                onClick = { onChange(tunnels.toMutableList().also { it.add(i + 1, it.removeAt(i)) }) },
                                enabled = i < tunnels.size - 1,
                            ) { Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Try later") }
                            IconButton(onClick = { onChange(tunnels - id) }) { Icon(Icons.Filled.Close, contentDescription = "Remove") }
                        }
                    },
                )
            }
        }
    }
    val others = config.tunnels.filter { it.id !in tunnels }
    if (others.isNotEmpty()) {
        FlowRow(modifier = Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            others.forEach { t ->
                FilterChip(selected = false, onClick = { onChange(tunnels + t.id) }, label = { Text("Add ${t.label}") })
            }
        }
    }
}

/**
 * Leak protection. base is what the level above gives (null: these are
 * the global settings, where unset is off).
 */
@Composable
fun LeakFields(leak: Leak, base: Leak?, above: String, onChange: (Leak) -> Unit) {
    val own = leak.dnsServer.isNotEmpty() && leak.dnsServer != DNS_ANNOUNCED
    var custom by rememberSaveable { mutableStateOf(own) }
    Column(Modifier.padding(top = 12.dp)) {
        Text("DNS server", style = MaterialTheme.typography.titleMedium)
        Text(
            "Asked through the tunnel for this traffic's names, in place of the one the tunnel's server announced.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        val options = buildList {
            if (base != null) {
                val gives = base.dnsServer.takeIf { it.isNotEmpty() && it != DNS_ANNOUNCED } ?: "the tunnel's own"
                add("" to "$above ($gives)")
                add(DNS_ANNOUNCED to "The tunnel's own")
            } else {
                add("" to "The tunnel's own")
            }
            add("custom" to "Another server")
        }
        Choice(options, if (custom) "custom" else leak.dnsServer) { pick ->
            custom = pick == "custom"
            onChange(leak.copy(dnsServer = if (pick == "custom") "" else pick))
        }
        if (custom) {
            OutlinedTextField(
                value = if (own) leak.dnsServer else "",
                onValueChange = { onChange(leak.copy(dnsServer = it.trim())) },
                label = { Text("Address") },
                placeholder = { Text("9.9.9.9") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
    TriState(
        "Refuse DNS over TLS",
        "Port 853. Apps fall back to ordinary DNS, which Snake answers through the tunnel.",
        leak.blockDot, base?.let { it.blockDot ?: false }, above,
    ) { onChange(leak.copy(blockDot = it)) }
    TriState(
        "Refuse DNS over HTTPS",
        "The well-known resolvers on port 443, so browsers do not look names up around Snake.",
        leak.blockDoh, base?.let { it.blockDoh ?: false }, above,
    ) { onChange(leak.copy(blockDoh = it)) }
    TriState(
        "Refuse QUIC",
        "UDP port 443. Browsers fall back to TCP, where Snake can read the site's name.",
        leak.blockQuic, base?.let { it.blockQuic ?: false }, above,
    ) { onChange(leak.copy(blockQuic = it)) }
    Column(Modifier.padding(top = 12.dp)) {
        Text("IPv6", style = MaterialTheme.typography.titleMedium)
        Text(
            "Through the tunnel where it can carry IPv6, or refuse every IPv6 connection.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        val options = buildList {
            if (base != null) {
                add("" to "$above (${if (base.ipv6 == LEAK_IPV6_BLOCK) "refuse" else "through the tunnel"})")
                add(LEAK_IPV6_TUNNEL to "Through the tunnel")
            } else {
                add("" to "Through the tunnel")
            }
            add(LEAK_IPV6_BLOCK to "Refuse")
        }
        Choice(options, if (base == null && leak.ipv6 == LEAK_IPV6_TUNNEL) "" else leak.ipv6) { onChange(leak.copy(ipv6 = it)) }
    }
}

/** What this phone's own tunnels, or a computer's, are called as a choice. */
internal fun ownTunnels(model: AppModel): String = if (model.there == null) "My tunnels" else "Its tunnels"

/** Where the saved routers are. */
internal fun routersPage(model: AppModel): String = model.page(if (model.there == null) "Router" else "Routers")

/** The words for a place's action, as lists and notes say it. here: the device it is about (AppModel.here). */
fun placeText(pl: Place, config: Config, here: String): String = when (pl.action) {
    PLACE_ROUTER_DECIDES -> "the router decides"
    PLACE_ROUTER_POLICY -> "the router's policy ${pl.routerPolicy}"
    ACTION_VIA -> "through the router ${config.savedRouter(pl.via)?.label ?: "that is gone"}"
    ACTION_DIRECT -> "direct"
    ACTION_BLOCK -> "blocked"
    ACTION_TUNNEL -> "the tunnels of $here"
    else -> "not chosen"
}

/**
 * What a policy does at a saved router (at: that router; null: the
 * other saved routers). unset is the label of "no choice here".
 */
@Composable
fun PlaceChooser(model: AppModel, config: Config, place: Place, at: RouterLink?, unset: String?, names: List<String>, onChange: (Place) -> Unit) {
    val options = buildList {
        if (unset != null) add(Place() to unset)
        add(Place(PLACE_ROUTER_DECIDES) to "The router decides")
        (names + listOfNotNull(place.routerPolicy.takeIf { place.action == PLACE_ROUTER_POLICY && it !in names })).forEach {
            add(Place(PLACE_ROUTER_POLICY, routerPolicy = it) to "Router's policy: $it")
        }
        add(Place(ACTION_TUNNEL) to ownTunnels(model))
        config.routers.filter { it.key != at?.key }.forEach { add(Place(ACTION_VIA, via = it.key) to "Through ${it.label}") }
        add(Place(ACTION_DIRECT) to "Direct")
        add(Place(ACTION_BLOCK) to "Block")
    }
    // A choice from another version that is none of the above stays visible.
    val all = if (options.none { it.first == place }) options + (place to placeText(place, config, model.here).replaceFirstChar { it.uppercase() }) else options
    Choice(all, place, onChoose = onChange)
}
