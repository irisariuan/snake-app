package com.ariuan.snake

/** A full-screen editor, of this phone's settings or a computer's. */
sealed interface Editing {
    /** id null: a new policy. */
    data class OfPolicy(val id: Int?) : Editing

    /** id null: a new tunnel; from: "file", "pair" (pairAtOnce: connect at once) or "invite". */
    data class OfTunnel(val id: String?, val from: String = "file", val pairAtOnce: String? = null) : Editing

    /** id null: a new exit. */
    data class OfExit(val id: String?) : Editing

    /** The global settings and the list of folders. */
    data object OfSettings : Editing

    /** Syncing this phone's policies with other devices. Nothing waits to be saved there. */
    data object OfSync : Editing

    /** What stays on this phone while it syncs. */
    data object OfSyncItems : Editing

    /** The lists of encrypted DNS servers. */
    data object OfDnsLists : Editing

    /** name null: a new folder. */
    data class OfFolder(val name: String?, val fromSettings: Boolean) : Editing

    /** A saved router, by its key. */
    data class OfRouter(val key: String) : Editing

    /** Following a saved router, by its key. Nothing waits to be saved there. */
    data class OfFollow(val key: String) : Editing

    /** The list of profiles. */
    data object OfProfiles : Editing

    /** id null: a new profile. */
    data class OfProfile(val id: Int?) : Editing

    /** The rule lists. */
    data object OfLists : Editing

    /** name null: a new list (RuleListWork.opening, when it was read from somewhere). */
    data class OfList(val name: String?) : Editing

    /** name null: a new MITM rule list (MitmListWork.opening, when it was read from the web). */
    data class OfMitmList(val name: String?) : Editing

    /** A MITM rule list's new version, for the person's yes. */
    data class OfMitmUpdate(val name: String) : Editing

    /** The extensions, on this phone only: a computer is asked on itself. */
    data object OfExtensions : Editing

    /** name null: a new extension. */
    data class OfExtension(val name: String?) : Editing

    /** The question whether an extension may run here. */
    data class OfExtensionYes(val name: String) : Editing

    /** Name lookups and the log. Nothing is edited there, but it opens like an editor. */
    data object OfDiagnostics : Editing

    /** Other computers with Snake (which page: ComputersModel.pages). */
    data object OfComputers : Editing
}

/** What this editor shows is still in config (a new one always is). */
fun Editing.existsIn(config: Config): Boolean = when (this) {
    is Editing.OfPolicy -> id == null || config.policies.any { it.id == id }
    is Editing.OfTunnel -> id == null || config.tunnel(id) != null
    is Editing.OfExit -> id == null || config.exits.any { it.id == id }
    Editing.OfSettings, Editing.OfProfiles, Editing.OfLists, Editing.OfDiagnostics, Editing.OfComputers,
    Editing.OfExtensions, Editing.OfDnsLists, Editing.OfSync, Editing.OfSyncItems -> true
    is Editing.OfExtension -> name == null || config.extension(name) != null
    is Editing.OfExtensionYes -> config.extension(name) != null
    is Editing.OfFolder -> name == null || config.folder(name) != null
    is Editing.OfRouter -> config.savedRouter(key) != null
    is Editing.OfFollow -> config.savedRouter(key) != null
    is Editing.OfList -> name == null || config.ruleList(name) != null
    is Editing.OfMitmList -> name == null || config.mitmList(name) != null
    is Editing.OfMitmUpdate -> config.mitmList(name)?.waiting != null
    is Editing.OfProfile -> id == null || config.profile(id) != null
}
