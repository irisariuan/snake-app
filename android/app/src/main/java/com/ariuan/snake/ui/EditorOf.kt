package com.ariuan.snake.ui

import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.Editing
import com.ariuan.snake.followedRouter

/**
 * The full-screen editor e of this phone's settings, or of a computer's.
 * open: another one over it; replace: another one in its place; back:
 * this one is done.
 */
@Composable
internal fun EditorOf(
    model: AppModel,
    e: Editing,
    snackbar: SnackbarHostState,
    open: (Editing) -> Unit,
    replace: (Editing) -> Unit,
    back: () -> Unit,
    /** Pictures of the demo build: a policy's tab and sample rules. */
    startTab: Int = 0,
    sampleRules: Boolean = false,
    startTrying: Boolean = false,
    /** The Default page starts at HTTPS interception. */
    atInterception: Boolean = false,
) {
    val config by model.config.collectAsStateWithLifecycle()
    val status by model.status.collectAsStateWithLifecycle()
    // Each editor is keyed by what it edits: switching between two of the
    // same kind starts the new one fresh (its drafts were just emptied).
    // So does "Edit again" on the editor that is open: what it holds was replaced.
    key(model.drafts.restored) {
        when (e) {
            is Editing.OfPolicy -> {
                key(e) {
                    PolicyEditor(
                        model = model,
                        config = config,
                        status = status,
                        original = e.id?.let { id -> config.policies.firstOrNull { it.id == id } },
                        snackbar = snackbar,
                        startTab = startTab,
                        sampleRules = sampleRules,
                        onDone = back,
                    )
                }
            }

            Editing.OfProfiles -> ProfilesPage(model, config, status, snackbar, onProfile = { open(Editing.OfProfile(it)) }, onDone = back)

            is Editing.OfProfile -> key(e) { ProfileEditor(model, config, e.id, snackbar, onDone = back) }

            Editing.OfLists -> RuleListsPage(model, config, snackbar, open = open, onDone = back)

            is Editing.OfList -> key(e) { RuleListEditor(model, config, e.name, snackbar, replace = replace, onDone = back) }

            is Editing.OfMitmList -> key(e) { MitmListEditor(model, config, e.name, snackbar, replace = replace, onDone = back) }

            is Editing.OfMitmUpdate -> key(e) { MitmUpdatePage(model, config, e.name, snackbar, onDone = back) }

            Editing.OfExtensions -> ExtensionsPage(model, config, snackbar, open = open, onDone = back)

            is Editing.OfExtension -> key(e) { ExtensionEditor(model, config, e.name, snackbar, startTrying = startTrying, onDone = back) }

            is Editing.OfExtensionYes -> key(e) { ExtensionQuestion(model, e.name, snackbar, onDone = back) }

            Editing.OfDiagnostics -> DiagnosticsPage(model, config, snackbar, onDone = back)

            Editing.OfSettings -> SettingsEditor(model, config, snackbar, atInterception = atInterception, onFolder = { open(Editing.OfFolder(it, true)) }, onDnsLists = { open(Editing.OfDnsLists) }, onSync = { open(Editing.OfSync) }, onDone = back)

            Editing.OfSync -> model.sync?.let { SyncPage(model, it, snackbar, onChoose = { open(Editing.OfSyncItems) }, onDone = back) }

            Editing.OfSyncItems -> model.sync?.let { SyncItemsPage(it, snackbar, onDone = back) }

            Editing.OfDnsLists -> DnsListsEditor(model, config, snackbar, onDone = back)

            is Editing.OfFolder -> key(e) {
                // The folder of a router's policies has no settings of its
                // own: what is followed. Also when that ends meanwhile.
                val router = rememberSaveable { e.name?.let { config.followedRouter(it) }?.key.orEmpty() }
                if (router.isNotEmpty()) FollowPage(model, config, status, router, snackbar, onDone = back)
                else FolderEditor(model, config, e, snackbar, onDone = back)
            }

            is Editing.OfExit -> key(e) { ExitEditor(model, config, status, e.id, snackbar, onDone = back) }

            is Editing.OfRouter -> key(e) { RouterEditor(model, config, status, e.key, snackbar, onDone = back) }

            is Editing.OfFollow -> key(e) { FollowPage(model, config, status, e.key, snackbar, onDone = back) }

            is Editing.OfTunnel -> {
                // A fresh editor for each tunnel: after an invite, the new tunnel's page opens.
                key(e.id) {
                    TunnelEditor(
                        model = model,
                        config = config,
                        status = status,
                        // The shown config can be a frame behind the model's right after a save.
                        original = e.id?.let { config.tunnel(it) ?: model.config.value.tunnel(it) },
                        snackbar = snackbar,
                        onDone = back,
                        onOpen = { replace(Editing.OfTunnel(it)) },
                        startFrom = e.from,
                        pairAtOnce = e.pairAtOnce,
                    )
                }
            }

            // The computers have pages of their own (ComputersPages).
            Editing.OfComputers -> {}
        }
    }
}
