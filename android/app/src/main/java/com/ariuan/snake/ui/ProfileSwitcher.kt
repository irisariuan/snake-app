package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Status
import com.ariuan.snake.homeRouterKey
import com.ariuan.snake.profile
import com.ariuan.snake.profileAt
import com.ariuan.snake.shownProfile
import com.ariuan.snake.tr

/**
 * The profile switcher in the top app bar, like an account switcher: it
 * names the running profile and opens a drop-down menu (Compose
 * DropdownMenu, developer.android.com "Menus") to pick another, or
 * Automatically (the router of the network chooses), and to manage
 * profiles. The pick shows at once; the policy switches follow
 * (AppModel.pickProfile).
 */
@Composable
fun ProfileSwitcher(model: AppModel, config: Config, status: Status, onManage: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val running = config.shownProfile(status)?.let { config.profile(it) }
    val title = running?.name?.ifEmpty { tr("Profile {0}", running.id) } ?: if (config.profiles.isEmpty()) tr("No profile") else tr("Every policy")
    Box {
        TextButton(
            onClick = { open = true },
            modifier = Modifier
                .testTag("profile-switcher")
                .semantics { contentDescription = tr("Profile: {0}. Switch profile", title) },
        ) {
            Text(title)
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = null)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (config.profiles.isNotEmpty()) {
                val auto = config.copy(profilePick = 0).profileAt(status.homeRouterKey())
                Choice(tr("Automatically ({0})", auto?.name ?: tr("every policy")), config.profilePick == 0 || config.profile(config.profilePick) == null) {
                    open = false
                    model.pickProfile(0)
                }
                HorizontalDivider()
                config.profiles.forEach { p ->
                    Choice(p.name.ifEmpty { tr("Profile {0}", p.id) }, config.profilePick == p.id) {
                        open = false
                        model.pickProfile(p.id)
                    }
                }
                HorizontalDivider()
            }
            DropdownMenuItem(
                text = { Text(if (config.profiles.isEmpty()) tr("Add a profile") else tr("Manage profiles")) },
                onClick = {
                    open = false
                    onManage()
                },
            )
        }
    }
}

@Composable
private fun Choice(text: String, picked: Boolean, onClick: () -> Unit) {
    DropdownMenuItem(
        text = { Text(text) },
        onClick = onClick,
        trailingIcon = { if (picked) Icon(Icons.Filled.CheckCircle, contentDescription = tr("Chosen")) },
    )
}
