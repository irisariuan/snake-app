@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.hasExits
import com.ariuan.snake.Editing
import com.ariuan.snake.PROFILE_BY_ROUTER
import com.ariuan.snake.PROFILE_DEFAULT
import com.ariuan.snake.PROFILE_PICKED
import com.ariuan.snake.Profile
import com.ariuan.snake.ProfileStatus
import com.ariuan.snake.RouterLink
import com.ariuan.snake.Status
import com.ariuan.snake.profile
import com.ariuan.snake.profileLinkedTo
import com.ariuan.snake.routerName
import com.ariuan.snake.withMade
import com.ariuan.snake.withNewProfile
import com.ariuan.snake.withoutProfile
import com.ariuan.snake.tr

/** "Home, because this network's router is linked to it", or that every policy runs. */
internal fun runningText(running: ProfileStatus?, config: Config): String {
    if (running == null) {
        return if (config.profiles.isEmpty()) tr("No profiles: every policy runs") else tr("No profile runs here: every policy runs")
    }
    val name = running.name.ifEmpty { config.profile(running.id)?.name ?: tr("Profile {0}", running.id) }
    return name + when (running.why) {
        PROFILE_PICKED -> tr(", picked by hand")
        PROFILE_BY_ROUTER -> tr(", because this network's router is linked to it")
        PROFILE_DEFAULT -> tr(", the default profile")
        else -> ""
    }
}

private fun RouterLink.title(): String = name.ifEmpty { key.take(12) }

/**
 * The rows on top of the Policies page that open the profiles and the
 * rule lists; under them the one for the default settings, where no gear
 * opens them (onDefault).
 */
@Composable
fun ProfileRow(config: Config, status: Status, onOpen: () -> Unit, onLists: () -> Unit, onDefault: (() -> Unit)? = null, onExtensions: (() -> Unit)? = null) {
    Group {
        val count = 2 + listOfNotNull(onDefault, onExtensions).size
        GroupItem(
            index = 0,
            count = count,
            title = tr("Profiles"),
            supporting = tr("Running now: ") + runningText(status.profile, config),
            onClick = onOpen,
        )
        val lists = config.ruleLists.size
        GroupItem(
            index = 1,
            count = count,
            title = tr("Rule lists"),
            supporting = if (lists == 0) tr("Lists of sites that policies share") else if (lists == 1) tr("1 rule list") else tr("{0} rule lists", lists),
            onClick = onLists,
        )
        if (onExtensions != null) {
            val n = config.extensions.size
            GroupItem(
                index = 2,
                count = count,
                title = tr("Extensions"),
                supporting = if (n == 0) tr("Scripts of your own that rules can ask") else if (n == 1) tr("1 extension") else tr("{0} extensions", n),
                onClick = onExtensions,
            )
        }
        if (onDefault != null) GroupItem(index = count - 1, count = count, title = tr("Default"), supporting = tr("Settings for every policy, and the folders"), onClick = onDefault)
    }
}

/**
 * The profiles: which one runs and why, a pick by hand, the default and
 * the list. Changes save at once.
 */
@Composable
fun ProfilesPage(model: AppModel, config: Config, status: Status, snackbar: SnackbarHostState, onProfile: (Int?) -> Unit, onDone: () -> Unit) {
    EditorPage(title = tr("Profiles"), snackbar = snackbar, canSave = false, onSave = null, onBack = onDone) {
        Note(tr("A profile says which of your policies are on, and which exit each goes through. One profile runs at a time: the one you pick here, else the one linked to the saved router of the network you are on, else the default. Policies outside the running profile are left out. With no profile running, every policy runs."))

        SectionTitle(tr("Running now"))
        Text(runningText(status.profile, config), style = MaterialTheme.typography.bodyLarge)

        if (config.profiles.isNotEmpty()) {
            SectionTitle(tr("Choose profile"))
            Choice(listOf(0 to tr("Automatically")) + config.profiles.map { it.id to it.name }, config.profilePick.takeIf { config.profile(it) != null } ?: 0) {
                model.save(config.copy(profilePick = it))
            }
            Note(tr("Automatically follows the saved router of the network you are on, else the default profile."))

            SectionTitle(tr("Default profile"))
            Choice(listOf(0 to tr("None")) + config.profiles.map { it.id to it.name }, config.defaultProfile.takeIf { config.profile(it) != null } ?: 0) {
                model.save(config.copy(defaultProfile = it))
            }
            Note(tr("Runs where no linked router is found. None: every policy runs there."))

            if (config.policies.isNotEmpty()) {
                SectionTitle(tr("What each policy does"))
                ProfileTable(model, config, status.profile?.id)
                Note(tr("Off, or the exit it goes through. A change applies at once."))
            }

            SectionTitle(tr("Profiles"))
            Group {
                config.profiles.forEachIndexed { i, p ->
                    val marks = listOfNotNull(
                        tr("Running").takeIf { status.profile?.id == p.id },
                        tr("Default").takeIf { config.defaultProfile == p.id },
                    )
                    val routers = config.routers.filter { it.key in p.routers }.map { it.title() }
                    val text = buildList {
                        p.from?.let { add(tr("From \u201c{0}\u201d", config.routerName(it))) }
                        addAll(marks)
                        add(if (p.policies.size == 1) tr("1 policy") else tr("{0} policies", p.policies.size))
                        if (routers.isNotEmpty()) add(tr("runs on ") + routers.joinToString(", "))
                    }.joinToString(" · ")
                    GroupItem(index = i, count = config.profiles.size, title = p.name.ifEmpty { tr("Profile {0}", p.id) }, supporting = text, onClick = { onProfile(p.id) })
                }
            }
        }
        Spacer(Modifier.height(16.dp))
        FilledTonalButton(onClick = { onProfile(null) }) { Text(tr("Add profile")) }
    }
}

/** One profile: name, default, the routers that switch to it and its policies. */
@Composable
fun ProfileEditor(model: AppModel, config: Config, id: Int?, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val original = id?.let { config.profile(it) }
    var p by rememberDraft(model.drafts, "profile") { original ?: Profile(id = 0, name = "", policies = config.policies.map { it.id }) }
    var isDefault by rememberDraft(model.drafts, "profile.default") { original != null && config.defaultProfile == original.id }
    var saving by remember { mutableStateOf(false) }

    // As in the policy editor.
    fun part(c: Config, id: Int?) = id?.let { c.profile(it) }?.let { it to (c.defaultProfile == it.id) }
    val base = rememberDraft(model.drafts, "profile.base") { part(config, id) }
    // The routers it had when it opened before the settings went by exits; null: they did already.
    val linked = rememberDraft(model.drafts, "profile.linked") { original?.routers?.takeIf { !config.useExits } }
    val names = rememberDraft(model.drafts, "profile.names") { config.profiles.map { it.name }.toSet() }

    // It goes on with those.
    fun takeMade(c: Config) {
        val had = linked.value?.takeIf { c.hasExits } ?: return
        linked.value = null
        p = c.withMade(p, had)
        // That is no change made here.
        model.drafts.first("profile") { listOf(c.withMade(it[0] as Profile, had)) + it.drop(1) }
    }
    LaunchedEffect(config.hasExits) { takeMade(config) }

    val save: () -> Unit = save@{
        takeMade(model.config.value)
        var c = model.config.value
        var out = p.copy(name = p.name.trim())
        val has = part(c, base.value?.first?.id)
        if (!model.unchanged(base, has)) return@save
        if (has == null && !model.isNewName(names, c.profiles.map { it.name }, out.name)) return@save
        if (has == null) {
            val (next, made) = c.withNewProfile(out.name)
            out = out.copy(id = made.id)
            c = next
        }
        // A router is linked to one profile at most: it leaves the others.
        c = c.copy(profiles = c.profiles.map { o -> if (o.id == out.id) out else o.copy(routers = o.routers - out.routers.toSet()) })
        c = c.copy(defaultProfile = if (isDefault) out.id else if (c.defaultProfile == out.id) 0 else c.defaultProfile)
        // Shown at once; a refusal undoes it with a message (AppModel.save).
        model.save(c, edit = Editing.OfProfile(has?.first?.id))
        onDone()
    }

    EditorPage(
        title = if (original == null) tr("New profile") else p.name.ifBlank { tr("Profile") },
        snackbar = snackbar,
        canSave = !saving && p.name.isNotBlank(),
        onSave = save,
        onBack = leaving(model.drafts, "profile", { listOf(p, isDefault) }, onDone),
    ) {
        OutlinedTextField(
            value = p.name,
            onValueChange = { p = p.copy(name = it) },
            label = { Text(tr("Name")) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        SwitchRow(tr("Default profile"), tr("Runs where no linked router is found and nothing is picked by hand."), isDefault) { isDefault = it }

        SectionTitle(tr("Routers"))
        if (config.routers.isEmpty()) {
            Note(tr("No saved routers yet. Save a router on the {0} to switch to this profile on its network.", routersPage(model)))
        } else {
            Note(tr("On the network of a router switched on here, this profile runs by itself."))
            config.routers.forEach { r ->
                val other = config.profileLinkedTo(r.key)?.takeIf { it.id != p.id }
                val on = r.key in p.routers
                SwitchRow(
                    r.title(),
                    when {
                        on && other != null -> tr("Now linked to {0}: saving moves it here", other.name)
                        other != null -> tr("Now linked to {0}", other.name)
                        else -> r.group.ifEmpty { tr("Saved router") }
                    },
                    on,
                ) { p = p.copy(routers = if (it) p.routers + r.key else p.routers - r.key) }
            }
        }

        SectionTitle(tr("Policies"))
        if (config.policies.isEmpty()) {
            Note(tr("No policies yet."))
        } else {
            Note(tr("Policies are shared: one policy can be in several profiles. Their order stays the one on the Policies page."))
            ProfilePolicies(config, p) { p = it }
        }

        if (original != null) {
            val from = original.from
            val goes = from?.let { tr("The router \u201c{0}\u201d is then not followed any more, and its policies go with the profile.", config.routerName(it)) }
            var deleting by rememberSaveable { mutableStateOf(false) }
            if (deleting && from != null) {
                Confirm(tr("Delete the profile \u201c{0}\u201d?", original.name), goes.orEmpty(), tr("Delete"), onClose = { deleting = false }) {
                    model.deleteFollowed(from.router)
                    onDone()
                }
            }
            Spacer(Modifier.height(24.dp))
            OutlinedButton(
                enabled = !saving,
                onClick = {
                    if (from != null) {
                        deleting = true
                        return@OutlinedButton
                    }
                    // Shown at once; a refusal undoes it with a message (AppModel.save).
                    model.save(model.config.value.withoutProfile(original.id))
                    onDone()
                },
            ) { Text(tr("Delete profile"), color = MaterialTheme.colorScheme.error) }
            Note(goes ?: tr("Its policies stay; only this set of them goes."))
        }
    }
}
