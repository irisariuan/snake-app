@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import com.ariuan.snake.label

import com.ariuan.snake.PAUSE_MEANS
import com.ariuan.snake.PAUSE_CHOICES
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenu
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ariuan.snake.Config
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.R
import com.ariuan.snake.Status
import com.ariuan.snake.bytesText
import com.ariuan.snake.healthText
import com.ariuan.snake.tr
import com.ariuan.snake.said

@Composable
fun OverviewScreen(
    status: Status,
    config: Config,
    routing: Boolean,
    starting: Boolean,
    startError: String?,
    alwaysOn: Boolean,
    lockdown: Boolean,
    demo: Boolean,
    onToggle: () -> Unit,
    onVpnSettings: () -> Unit,
    onPause: (Int) -> Unit = {},
    onResume: () -> Unit = {},
    restarting: Set<String> = emptySet(),
    onRestart: (String, String) -> Unit = { _, _ -> },
    checking: Set<String> = emptySet(),
    onCheck: (String, String) -> Unit = { _, _ -> },
    onPath: (String, String) -> Unit = { _, _ -> },
    onDiagnostics: () -> Unit = {},
    onInterception: () -> Unit = {},
) {
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(8.dp))
        PowerButton(routing = routing, starting = starting, onClick = onToggle)
        Spacer(Modifier.height(16.dp))
        Text(
            text = when {
                starting -> tr("Starting…")
                routing && status.paused != null -> tr("Paused")
                routing -> tr("Routing")
                else -> tr("Off")
            },
            style = MaterialTheme.typography.headlineLargeEmphasized,
        )
        Text(
            text = stateLine(status, config, routing),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 4.dp),
        )

        if (routing && !starting) {
            val paused = status.paused
            if (paused != null) {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 16.dp),
                ) {
                    Column(Modifier.padding(16.dp)) {
                        Text(paused.text(), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
                        Text(
                            tr("{0}. Tunnels stay connected, so Resume is instant.", PAUSE_MEANS),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSecondaryContainer,
                        )
                        FilledTonalButton(onClick = onResume, modifier = Modifier.padding(top = 8.dp)) { Text(tr("Resume")) }
                    }
                }
            } else {
                var menu by remember { mutableStateOf(false) }
                Box(Modifier.padding(top = 12.dp)) {
                    OutlinedButton(onClick = { menu = true }) { Text(tr("Pause")) }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        Text(
                            PAUSE_MEANS,
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                        PAUSE_CHOICES.forEach { (minutes, label) ->
                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                menu = false
                                onPause(minutes)
                            })
                        }
                    }
                }
            }
        }

        if (startError != null) {
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 16.dp),
            ) {
                Text(
                    text = tr("Could not start: {0}", said(startError)),
                    color = MaterialTheme.colorScheme.onErrorContainer,
                    modifier = Modifier.padding(16.dp),
                )
            }
        }

        if (routing) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 20.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Count(tr("Direct"), status.stats.direct, Modifier.weight(1f))
                    Count(tr("Tunnel"), status.stats.tunnel, Modifier.weight(1f))
                    Count(tr("Blocked"), status.stats.blocked, Modifier.weight(1f))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Count(tr("Failed"), status.stats.failed, Modifier.weight(1f))
                    Count(tr("Lookups"), status.stats.dns, Modifier.weight(1f))
                }
            }
        }

        if (status.tunnels.isNotEmpty()) {
            SectionTitle(tr("Tunnels"), Modifier.fillMaxWidth())
            Group {
                status.tunnels.forEachIndexed { i, t ->
                    val state = if (!routing) tr("Off") else t.stateText(t.id in restarting)
                    GroupItem(
                        index = i,
                        count = status.tunnels.size,
                        title = t.label,
                        supporting = listOfNotNull(state, if (routing) t.healthText(t.id in checking) else null).joinToString("\n"),
                        supportingIcon = protocolIconSlot(protocolNamedIn(state), 16.dp),
                        trailing = if (routing && t.canRestart) {
                            {
                                TunnelMenu(
                                    t.label,
                                    restart = t.id !in restarting && !t.isRestarting,
                                    check = t.running && t.id !in checking,
                                    onRestart = { onRestart(t.id, t.label) },
                                    onCheck = { onCheck(t.id, t.label) },
                                    onPath = { onPath(t.id, t.label) },
                                )
                            }
                        } else null,
                    )
                }
            }
        }

        SectionTitle(tr("When Snake is off"), Modifier.fillMaxWidth())
        Group {
            GroupItem(
                index = 0,
                count = 1,
                title = when {
                    lockdown -> tr("Android blocks everything outside Snake")
                    alwaysOn -> tr("Android keeps Snake always on")
                    else -> tr("Kill switch for the whole device")
                },
                supporting = when {
                    lockdown -> tr("Always-on VPN with \"Block connections without VPN\" is on.")
                    alwaysOn -> tr("Snake starts with the phone. Turn on \"Block connections without VPN\" to stop traffic whenever Snake is not running.")
                    else -> tr("Each policy's kill switch works while Snake routes. To stop all traffic when Snake is off, turn on Always-on VPN and \"Block connections without VPN\" for Snake in Android's settings.")
                },
            )
        }
        FilledTonalButton(onClick = onVpnSettings, modifier = Modifier.padding(top = 12.dp)) {
            Text(tr("Open Android's VPN settings"))
        }

        Group(Modifier.padding(top = 20.dp)) {
            GroupItem(index = 0, count = 2, title = tr("Diagnostics"), supporting = tr("Look up a name in DNS, and read what Snake did lately."), onClick = onDiagnostics)
            GroupItem(index = 1, count = 2, title = tr("HTTPS interception"), supporting = tr("Look into the secure connections to sites you list, and change them."), onClick = onInterception)
        }

        if (status.unsupported.isNotEmpty()) {
            SectionTitle(tr("Rules not applied"), Modifier.fillMaxWidth())
            Note(status.unsupported.joinToString("\n") { said(it) }, Modifier.fillMaxWidth())
        }
        if (demo) {
            Note(tr("This is the demo build: it shows sample data and routes nothing."), Modifier.fillMaxWidth())
        }
    }
}

private fun stateLine(status: Status, config: Config, routing: Boolean): String = when {
    !routing && config.policies.isEmpty() -> tr("Add a tunnel and a policy, then switch on.")
    !routing -> tr("Traffic goes out as usual.")
    config.mode != MODE_CONNECTED -> tr("Working alone, with this device's own tunnels.")
    status.home.state == "home" -> tr("At home: the router carries the traffic.")
    status.home.state == "found" -> tr("A Snake router is here, but it is not one of your saved routers.")
    else -> tr("Away from home: using this device's own tunnels.")
}

/**
 * The switch: a round button that becomes a slowly turning scalloped
 * shape while routing (Material 3 Expressive shapes).
 */
@Composable
private fun PowerButton(routing: Boolean, starting: Boolean, onClick: () -> Unit) {
    val turn = rememberInfiniteTransition(label = "turn")
    val angle by turn.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(durationMillis = 24_000, easing = LinearEasing), RepeatMode.Restart),
        label = "angle",
    )
    val container by animateColorAsState(
        if (routing) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest,
        label = "container",
    )
    val content by animateColorAsState(
        if (routing) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurfaceVariant,
        label = "content",
    )
    val shape = if (routing) MaterialShapes.Cookie9Sided.toShape() else MaterialShapes.Circle.toShape()
    Box(
        modifier = Modifier
            .size(208.dp)
            .clip(CircleShape)
            .clickable(
                onClickLabel = if (routing) tr("Turn off") else tr("Turn on"),
                role = Role.Switch,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(196.dp)
                .graphicsLayer { rotationZ = if (routing) angle else 0f }
                .clip(shape)
                .background(container),
        )
        if (starting) {
            LoadingIndicator(modifier = Modifier.size(96.dp), color = content)
        } else {
            Icon(
                painter = painterResource(R.drawable.ic_notification),
                contentDescription = if (routing) tr("Snake is on") else tr("Snake is off"),
                tint = content,
                modifier = Modifier.size(104.dp),
            )
        }
    }
}

@Composable
private fun Count(label: String, value: Long, modifier: Modifier = Modifier) {
    Card(
        modifier = modifier,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh),
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 12.dp)) {
            Text(text = value.toString(), style = MaterialTheme.typography.titleLargeEmphasized, maxLines = 1)
            Text(
                text = label,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
    }
}
