@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)

package com.ariuan.snake.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.getValue
import com.ariuan.snake.ACTION_BLOCK
import com.ariuan.snake.ACTION_DIRECT
import com.ariuan.snake.ACTION_TUNNEL
import com.ariuan.snake.ACTION_VIA
import com.ariuan.snake.AppModel
import com.ariuan.snake.BLOCK_ALWAYS
import com.ariuan.snake.BLOCK_NEVER
import com.ariuan.snake.Config
import com.ariuan.snake.DNS_ANNOUNCED
import com.ariuan.snake.DnsChoice
import com.ariuan.snake.DnsDraft
import com.ariuan.snake.LEAK_IPV6_BLOCK
import com.ariuan.snake.LEAK_IPV6_TUNNEL
import com.ariuan.snake.Leak
import com.ariuan.snake.PLACE_ROUTER_DECIDES
import com.ariuan.snake.PLACE_ROUTER_POLICY
import com.ariuan.snake.RouterPolicy
import com.ariuan.snake.Status
import com.ariuan.snake.Place
import com.ariuan.snake.RouterLink
import com.ariuan.snake.routerTunnelLabel
import com.ariuan.snake.tr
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
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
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

/** Help that is long: its title opens and closes it. */
@Composable
internal fun Folded(title: String, content: @Composable () -> Unit) {
    var open by rememberSaveable { mutableStateOf(false) }
    val turn by animateFloatAsState(if (open) 180f else 0f, label = "turn")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button) { open = !open }
            .semantics { stateDescription = if (open) tr("Expanded") else tr("Collapsed") }
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
        Icon(Icons.Filled.KeyboardArrowDown, contentDescription = null, modifier = Modifier.rotate(turn))
    }
    AnimatedVisibility(open) { Column { content() } }
}

/** What is shown can only be looked at: a followed policy that is changed on its router alone. */
internal val LocalLocked = staticCompositionLocalOf { false }

/** Chips of which one is chosen. */
@Composable
fun <T> Choice(
    options: List<Pair<T, String>>,
    chosen: T,
    modifier: Modifier = Modifier,
    icon: ((T) -> (@Composable () -> Unit)?)? = null,
    enabled: Boolean = true,
    onChoose: (T) -> Unit,
) {
    FlowRow(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEach { (value, label) ->
            FilterChip(selected = value == chosen, onClick = { onChoose(value) }, label = { Text(label) }, enabled = enabled && !LocalLocked.current, leadingIcon = icon?.invoke(value))
        }
    }
}

/**
 * A switch that may be left to the level above. inherited is what that
 * level gives (null: there is no level above, so it is only on or off).
 */
@Composable
fun TriState(title: String, text: String, value: Boolean?, inherited: Boolean?, above: String, enabled: Boolean = true, onChange: (Boolean?) -> Unit) {
    Column(Modifier.padding(top = 12.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (inherited == null) {
            Choice(listOf(true to tr("On"), false to tr("Off")), value ?: false, enabled = enabled) { onChange(if (it) true else null) }
        } else {
            Choice(
                listOf<Pair<Boolean?, String>>(null to tr("{0} ({1})", above, if (inherited) tr("on") else tr("off")), true to tr("On"), false to tr("Off")),
                value,
                enabled = enabled,
                onChoose = onChange,
            )
        }
    }
}

/**
 * Whether what runs the policies keeps a setting (Status.knows), as it says now. This phone's own
 * core came with the app.
 */
@Composable
internal fun knows(model: AppModel, feature: String): Boolean {
    val status by model.status.collectAsStateWithLifecycle()
    return model.there == null || status.knows(feature)
}

/** What is said of a setting that would be lost (knows). */
internal fun olderText(): String = tr("The Snake that runs the policies is older and would not keep this. Update it first.")

/**
 * Tunnels in the order they are tried: the chosen ones as rows that
 * move up and down, the others as chips to add. ordered false: the
 * fastest of them goes first, so the rows do not say when each is used.
 */
@Composable
fun TunnelOrder(model: AppModel, config: Config, tunnels: List<String>, ordered: Boolean = true, onChange: (List<String>) -> Unit) {
    if (config.tunnels.isEmpty()) {
        Note(tr("There is no tunnel yet. Add one on the {0}.", model.page(tr("Tunnels"))))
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
                        config.tunnel(id) == null -> tr("This tunnel is gone")
                        !ordered -> null
                        i == 0 -> tr("Tried first")
                        else -> tr("Used when the ones above do not work")
                    },
                    leading = { Text("${i + 1}", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                    trailing = {
                        Row {
                            IconButton(
                                onClick = { onChange(tunnels.toMutableList().also { it.add(i - 1, it.removeAt(i)) }) },
                                enabled = i > 0,
                            ) { Icon(Icons.Filled.KeyboardArrowUp, contentDescription = tr("Try earlier")) }
                            IconButton(
                                onClick = { onChange(tunnels.toMutableList().also { it.add(i + 1, it.removeAt(i)) }) },
                                enabled = i < tunnels.size - 1,
                            ) { Icon(Icons.Filled.KeyboardArrowDown, contentDescription = tr("Try later")) }
                            IconButton(onClick = { onChange(tunnels - id) }) { Icon(Icons.Filled.Close, contentDescription = tr("Remove")) }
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
                FilterChip(selected = false, onClick = { onChange(tunnels + t.id) }, label = { Text(tr("Add {0}", t.label)) })
            }
        }
    }
}

/** How a DNS server of one's own is asked. known: what runs the policies keeps it. */
@Composable
private fun Encryption(dns: DnsChoice, known: Boolean, type: (DnsChoice) -> Unit) {
    Text(tr("Ask it"), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 8.dp))
    Text(
        if (known) tr("Through the tunnel either way. Encrypted, the tunnel's server cannot read or change the lookups.") else olderText(),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Choice(listOf("" to tr("Unencrypted"), DnsChoice.TLS to tr("Over TLS"), DnsChoice.HTTPS to tr("Over HTTPS")), dns.over, enabled = known) {
        type(dns.copy(over = it))
    }
    if (dns.over.isEmpty()) return
    OutlinedTextField(
        value = dns.name,
        enabled = !LocalLocked.current,
        onValueChange = { type(dns.copy(name = it.trim())) },
        label = { Text(tr("Certificate name")) },
        placeholder = { Text(dns.usualName ?: "dns.example.org") },
        supportingText = dns.missing?.let { { Text(it) } },
        isError = dns.nameMissing,
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    if (dns.over == DnsChoice.HTTPS) {
        OutlinedTextField(
            value = dns.path,
            enabled = !LocalLocked.current,
            onValueChange = { type(dns.copy(path = it.trim())) },
            label = { Text(tr("Path")) },
            placeholder = { Text("/dns-query") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/**
 * Leak protection. base is what the level above gives (null: these are
 * the global settings, where unset is off). draft lives with the page's
 * other drafts: half a choice outlives a change of tab, and the page does
 * not save while something of it is missing.
 */
@Composable
fun LeakFields(model: AppModel, config: Config, leak: Leak, inherited: Leak?, above: String, draft: DnsDraft, onDraft: (DnsDraft) -> Unit, onChange: (Leak) -> Unit) {
    val base = inherited?.let(config::withDeviceDns)
    // A value that a device-wide "for all" wins over shows as inherited, which is what it does.
    val shown = if (base == null) leak else config.chosen(leak)
    val dns = draft.shown(leak)
    fun type(c: DnsChoice) {
        val next = c.putInto(leak)
        onDraft(DnsDraft(c, DnsChoice.of(next)))
        onChange(next)
    }
    val knowsOwn = knows(model, "own_dns")
    // Whether a value picked here counts: an older Snake lets a device-wide "for all" win over it.
    fun takes(mode: String) = base == null || knowsOwn || (mode != BLOCK_ALWAYS && mode != BLOCK_NEVER)
    Column(Modifier.padding(top = 12.dp)) {
        Text(tr("DNS server"), style = MaterialTheme.typography.titleMedium)
        Text(
            tr("Asked through the tunnel for this traffic's names, in place of the one the tunnel's server announced."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        val options = buildList {
            if (base != null) {
                add("" to tr("{0} ({1})", above, DnsChoice.of(base).text))
                add(DNS_ANNOUNCED to tr("The tunnel's own"))
            } else {
                add("" to tr("The tunnel's own"))
            }
            add("custom" to tr("Another server"))
        }
        Choice(options, if (dns.own) "custom" else dns.server) { pick ->
            if (pick != "custom") type(DnsChoice(pick)) else if (!dns.own) type(DnsChoice(own = true))
        }
        if (dns.own) {
            OutlinedTextField(
                value = dns.server,
                enabled = !LocalLocked.current,
                onValueChange = { type(dns.copy(server = it.trim())) },
                label = { Text(tr("Address")) },
                placeholder = { Text("9.9.9.9") },
                supportingText = dns.missing?.takeIf { !dns.nameMissing }?.let { { Text(it) } },
                isError = dns.incomplete && !dns.nameMissing,
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            if (dns.hasServer) Encryption(dns, knows(model, "dns_protocol")) { type(it) }
        }
    }
    TriState(
        tr("Refuse DNS over TLS"),
        tr("Port 853. Apps fall back to ordinary DNS, which Snake answers through the tunnel."),
        shown.blockDot, base?.let { it.blockDot ?: false }, above, enabled = takes(config.blockDot),
    ) { onChange(if (base == null) leak.copy(blockDot = it) else leak.choosingDot(it)) }
    TriState(
        tr("Refuse DNS over HTTPS"),
        tr("The well-known resolvers on port 443, so browsers do not look names up around Snake."),
        shown.blockDoh, base?.let { it.blockDoh ?: false }, above, enabled = takes(config.blockDoh),
    ) { onChange(if (base == null) leak.copy(blockDoh = it) else leak.choosingDoh(it)) }
    if (base != null) {
        TriState(
            tr("Ask browsers to use ordinary DNS"),
            if (knowsOwn) tr("Firefox and iCloud Private Relay. For the names this policy takes, or its apps look up, with or without a tunnel.") else olderText(),
            leak.dohCanary, base.dohCanary ?: true, above, enabled = knowsOwn,
        ) { onChange(leak.copy(dohCanary = it)) }
    }
    TriState(
        tr("Refuse QUIC"),
        tr("UDP port 443. Browsers fall back to TCP, where Snake can read the site's name."),
        leak.blockQuic, base?.let { it.blockQuic ?: false }, above,
    ) { onChange(leak.copy(blockQuic = it)) }
    val knowsCalls = knows(model, "webrtc")
    TriState(
        tr("Calls follow the policy"),
        if (knowsCalls) tr("WebRTC. Calls and video chats begun on the policy's sites go its way too, not around it.") else olderText(),
        leak.webRtc, base?.let { it.webRtc ?: false }, above, enabled = knowsCalls,
    ) { onChange(leak.copy(webRtc = it)) }
    Column(Modifier.padding(top = 12.dp)) {
        Text("IPv6", style = MaterialTheme.typography.titleMedium)
        Text(
            tr("Through the tunnel where it can carry IPv6, or refuse every IPv6 connection."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        val options = buildList {
            if (base != null) {
                add("" to tr("{0} ({1})", above, if (base.ipv6 == LEAK_IPV6_BLOCK) tr("refuse") else tr("through the tunnel")))
                add(LEAK_IPV6_TUNNEL to tr("Through the tunnel"))
            } else {
                add("" to tr("Through the tunnel"))
            }
            add(LEAK_IPV6_BLOCK to tr("Refuse"))
        }
        Choice(options, if (base == null && leak.ipv6 == LEAK_IPV6_TUNNEL) "" else leak.ipv6) { onChange(leak.copy(ipv6 = it)) }
    }
}

/** What this phone's own tunnels, or a computer's, are called as a choice. */
internal fun ownTunnels(model: AppModel): String = if (model.there == null) tr("My tunnels") else tr("Its tunnels")

/** Where the saved routers are. */
internal fun routersPage(model: AppModel): String = model.page(if (model.there == null) tr("Router") else tr("Routers"))

/** Why a saved router has no policy to choose. */
internal fun nothingOffered(model: AppModel, status: Status, r: RouterLink): String =
    if (status.offered(r) != null) tr("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
    else tr("This router's policies show here once {0} has been on its network with Snake on, or has reached it through the tunnel to it.", model.here)

/** The words for a place's action, as lists and notes say it. here: the device it is about (AppModel.here). */
fun placeText(pl: Place, config: Config, here: String): String = when (pl.action) {
    PLACE_ROUTER_DECIDES -> tr("the router decides")
    PLACE_ROUTER_POLICY ->
        if (pl.routerTunnel.isEmpty()) tr("the router's policy {0}", pl.routerPolicy)
        else tr("the router's policy {0}, tunnel {1}", pl.routerPolicy, routerTunnelLabel(pl.routerTunnel))
    ACTION_VIA -> tr("through the router {0}", config.savedRouter(pl.via)?.label ?: tr("that is gone"))
    ACTION_DIRECT -> tr("direct")
    ACTION_BLOCK -> tr("blocked")
    ACTION_TUNNEL -> tr("the tunnels of {0}", here)
    else -> tr("not chosen")
}

/**
 * What a policy does at a saved router (at: that router; null: the
 * other saved routers). unset is the label of "no choice here". live
 * are the router's policies when the device is on its network: they say
 * which tunnels may be picked.
 */
@Composable
fun PlaceChooser(model: AppModel, config: Config, place: Place, at: RouterLink?, unset: String?, names: List<String>, live: List<RouterPolicy>, onChange: (Place) -> Unit) {
    val options = buildList {
        if (unset != null) add(Place() to unset)
        add(Place(PLACE_ROUTER_DECIDES) to tr("The router decides"))
        (names + listOfNotNull(place.routerPolicy.takeIf { place.action == PLACE_ROUTER_POLICY && it !in names })).forEach {
            add(Place(PLACE_ROUTER_POLICY, routerPolicy = it) to tr("Router's policy: {0}", it))
            live.firstOrNull { p -> p.name == it }?.choices.orEmpty().forEach { c ->
                add(Place(PLACE_ROUTER_POLICY, routerPolicy = it, routerTunnel = c.tunnel) to tr("Router's policy: {0}, tunnel {1}", it, routerTunnelLabel(c.tunnel, c.name)))
            }
        }
        add(Place(ACTION_TUNNEL) to ownTunnels(model))
        config.routers.filter { it.key != at?.key }.forEach { add(Place(ACTION_VIA, via = it.key) to tr("Through {0}", it.label)) }
        add(Place(ACTION_DIRECT) to tr("Direct"))
        add(Place(ACTION_BLOCK) to tr("Block"))
    }
    // What this app does not know of the place stays with it, until another is chosen.
    val known = place.copy(rest = emptyMap())
    // A choice from another version that is none of the above stays visible.
    val all = if (options.none { it.first == known }) options + (known to placeText(place, config, model.here).replaceFirstChar { it.uppercase() }) else options
    Choice(all, known) { onChange(if (it == known) place else it) }
    val policy = live.firstOrNull { it.name == place.routerPolicy }
    if (place.action == PLACE_ROUTER_POLICY && place.routerTunnel.isNotEmpty() && policy != null) {
        when (policy.choices.firstOrNull { it.tunnel == place.routerTunnel }?.usable) {
            null -> Note(tr("The router does not offer this tunnel any more. Its policy chooses the tunnel."))
            false -> Note(tr("This tunnel cannot be used now. The router's policy chooses another one until it works again."))
            true -> {}
        }
    }
}

/** The text to look for in a list. */
@Composable
internal fun SearchField(query: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = query,
        onValueChange = onChange,
        placeholder = { Text(tr("Search")) },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = {
            if (query.isNotEmpty()) IconButton(onClick = { onChange("") }) { Icon(Icons.Filled.Close, contentDescription = tr("Clear")) }
        },
        singleLine = true,
        modifier = modifier,
    )
}

/**
 * A page that comes on screen: it fades in and rises a little, once per
 * key. The page before it is gone at once: two editors must not be on
 * screen together, since they share their drafts.
 */
@Composable
internal fun Arriving(key: Any?, content: @Composable () -> Unit) {
    val there = remember(key) { Animatable(0f) }
    LaunchedEffect(there) { there.animateTo(1f, tween(durationMillis = 200)) }
    Box(
        Modifier.fillMaxSize().graphicsLayer {
            alpha = there.value
            translationY = (1 - there.value) * 12.dp.toPx()
        },
    ) { content() }
}
