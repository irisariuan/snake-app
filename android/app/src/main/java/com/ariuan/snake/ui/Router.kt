@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.HomeStatus
import com.ariuan.snake.MODE_CONNECTED
import com.ariuan.snake.MODE_ISOLATED
import com.ariuan.snake.OLD_ROUTER_GROUP
import com.ariuan.snake.RouterLink
import com.ariuan.snake.Status

@Composable
fun RouterScreen(config: Config, status: Status, routing: Boolean, model: AppModel) {
    val connected = config.mode == MODE_CONNECTED
    val home = status.home
    Column(
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
        ) {
            ToggleButton(
                checked = !connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_ISOLATED)) },
                shapes = ButtonGroupDefaults.connectedLeadingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text("Alone") }
            ToggleButton(
                checked = connected,
                onCheckedChange = { if (it) model.save(config.copy(mode = MODE_CONNECTED)) },
                shapes = ButtonGroupDefaults.connectedTrailingButtonShapes(),
                modifier = Modifier.weight(1f),
            ) { Text("With a snake router") }
        }
        Note(
            if (connected) {
                "On the home network the router carries the traffic, and this device only tells it which of the router's policies a connection follows. Away from home this device uses its own tunnels. The router never gives its tunnel keys to this device."
            } else {
                "This device routes by itself, with its own tunnels, everywhere."
            },
        )
        if (!connected) return@Column

        SectionTitle("This network")
        Group {
            val rows = buildList {
                add(
                    when {
                        !routing -> "Snake is off" to "Switch Snake on to look for the router."
                        home.state == "home" -> homeTitle(home) to when (home.marking) {
                            "tag" -> "Connections are handed to the router by a tag on their packets."
                            "register" -> "Tags do not arrive, so the router is told about each connection."
                            else -> "The router cannot be told which policy a connection follows."
                        }

                        home.state == "found" -> "A snake router is here" to "It is not one of your saved routers."
                        else -> "Away from home" to home.error.ifEmpty { "No snake router on this network." }.replaceFirstChar { it.uppercase() }
                    },
                )
                if (home.router.isNotEmpty()) add("Router" to listOf(home.router, home.version).filter { it.isNotEmpty() }.joinToString(" · "))
                if (home.fingerprint.isNotEmpty()) add("Key fingerprint" to home.fingerprint)
            }
            rows.forEachIndexed { i, (title, text) -> GroupItem(index = i, count = rows.size, title = title, supporting = text) }
        }
        if (home.state == "home" && home.error.isNotEmpty()) Note(home.error.replaceFirstChar { it.uppercase() })

        Row(modifier = Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (home.state == "found" && home.key.isNotEmpty()) {
                // Saved into the group "Home"; groups are what policies
                // choose a router policy for.
                Button(onClick = {
                    model.save(config.copy(routers = config.routers + RouterLink(key = home.key, name = "Home", group = OLD_ROUTER_GROUP)))
                }) {
                    Text("Use this router as home")
                }
            }
            if (routing) FilledTonalButton(onClick = { model.checkHome() }) { Text("Look again") }
            if (home.state == "home" && config.savedRouter(home.key) != null) {
                OutlinedButton(onClick = { model.save(config.copy(routers = config.routers.filter { it.key != home.key })) }) {
                    Text("Forget this router")
                }
            }
        }
        if (home.state == "found") {
            Note("Compare the fingerprint with the one the router shows in its policy editor (\"Offer to the snake app on devices\") before you use it.")
        }

        if (home.policies.isNotEmpty()) {
            SectionTitle("Policies the router offers")
            Group {
                home.policies.forEachIndexed { i, p ->
                    val used = config.policies.filter { it.routerPolicyFor(home.group) == p.name }.map { it.name }
                    GroupItem(
                        index = i,
                        count = home.policies.size,
                        title = p.name,
                        supporting = (if (used.isEmpty()) "Not used by a policy of this device" else "Used by " + used.joinToString(", ")) +
                            if (p.restricted) " · only for some devices" else "",
                    )
                }
            }
            Note("Choose one in a policy of this device (\"At home, use the router's policy\").")
        }
        if (config.routers.isNotEmpty()) {
            SectionTitle("Saved routers")
            Group {
                config.routers.forEachIndexed { i, r ->
                    GroupItem(
                        index = i,
                        count = config.routers.size,
                        title = r.name.ifEmpty { "Router" },
                        supporting = (listOf(r.group.ifEmpty { "No group" }) + r.tags).joinToString(" · ") +
                            if (home.state == "home" && r.key == home.key) " · here now" else "",
                    )
                }
            }
        }
        if (home.missing.isNotEmpty()) {
            Note("Not offered by the router any more: " + home.missing.joinToString(", ") + ". Those policies follow their kill switch at home.")
        }
    }
}

/** "At Flat (Home)": the saved router's name and group, when it has them. */
private fun homeTitle(home: HomeStatus): String {
    val name = home.name.ifEmpty { "home" }
    return if (home.group.isNotEmpty() && home.group != home.name) "At $name (${home.group})" else "At $name"
}
