package com.ariuan.snake

import android.net.Uri
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The files and downloads that are being read into rule lists. Kept with
 * the model, not the page: turning the phone or leaving the page ends
 * none of them, and a list that was read waits until its page shows it.
 * Main thread only.
 */
class RuleListWork(private val model: AppModel) {
    /** What is being read, by number. */
    val reading = MutableStateFlow<Map<Int, String>>(emptyMap())
    private var readings = 0

    /** The lists that are being refreshed. */
    val refreshing = MutableStateFlow<Set<String>>(emptySet())

    /** How the last refresh of a list went. */
    val said = MutableStateFlow<Map<String, String>>(emptyMap())

    /** New lists that were read, for the page to open one after another. */
    val ready = MutableStateFlow<List<OpenList>>(emptyList())

    private var opening: OpenList? = null

    /** The editor of a new list opens next, with this in it (null: nothing). */
    fun open(draft: OpenList?) {
        opening = draft
        ready.value = ready.value.filter { it !== draft }
    }

    /** What a new list's editor starts with. */
    fun take(): OpenList = (opening ?: OpenList()).also { opening = null }

    fun download(url: URL) = read(url.host, RuleListDownload.nameOf(url), url.toString()) { RuleListDownload.text(url) }

    /** file: what the document is called. */
    fun importFile(uri: Uri, file: String) = read(file, file.substringBeforeLast('.'), null) {
        val input = model.getApplication<android.app.Application>().contentResolver.openInputStream(uri) ?: throw Exception(tr("the file cannot be opened"))
        // One byte more than is taken says that it is too long.
        RuleListDownload.text(input.use { it.readUpTo(RuleListDownload.MAX_BYTES + 1) })
    }

    private fun read(what: String, name: String, source: String?, text: () -> String) {
        val mine = ++readings
        reading.value += mine to what
        model.scope.launch {
            // Another computer takes lists for the MITM tab only from itself.
            val mitm = model.there == null && model.status.value.knows("mitm_lists")
            outcomeOf { OpenList.read(withContext(Dispatchers.IO) { text() }, name, source, model::readList, if (mitm) model::readMitmList else null) }
                .onSuccess { ready.value += it }
                .onFailure { model.report(Problem(tr("Could not read \u201c{0}\u201d", what), it.reason)) }
            reading.value -= mine
        }
    }

    /** Downloads a list again from its address. */
    fun refresh(was: RuleList) {
        // A router's list is changed there.
        if (was.from != null) return
        val url = RuleListDownload.address(was.source) ?: return
        val name = was.name
        if (name in refreshing.value) return
        refreshing.value += name
        said.value -= name
        model.scope.launch {
            var changed: Config? = null
            val why = outcomeOf { model.readList(withContext(Dispatchers.IO) { RuleListDownload.text(url) }) }.fold(
                onSuccess = { got ->
                    // The settings as they are now, not as they were when it began.
                    when (val r = model.config.value.refreshList(was, got, model.there?.let { model.here })) {
                        is RuleListRefresh.Changed -> {
                            changed = r.config
                            if (r.held.isEmpty()) tr("Refreshed") else tr("Refreshed. Its new MITM rules wait for your yes in: {0}", r.held.joinToString { it.name })
                        }
                        RuleListRefresh.Same -> tr("Nothing new")
                        RuleListRefresh.OtherList -> tr("Not refreshed: the list was changed meanwhile")
                        is RuleListRefresh.Refused -> tr("Not refreshed: {0}", r.why)
                    }
                },
                onFailure = { tr("Not refreshed: {0}", it.reason) },
            )
            said.value += name to why
            refreshing.value -= name
            // Shown at once; a refusal undoes it with a message (AppModel.save).
            // After the word above: save may refuse before it returns.
            changed?.let { c -> model.save(c) { saved -> if (!saved) said.value -= name } }
        }
    }

    fun delete(name: String) {
        val c = model.config.value.withoutList(name)
        if (c == null) return model.report(Problem(tr("Could not save"), tr("A policy uses the rule list \u201c{0}\u201d now, so it stays.", name)))
        said.value -= name
        model.save(c)
    }

    /** Writes a list as a .rules file. */
    fun export(name: String, to: Uri) {
        val list = model.config.value.ruleList(name) ?: return
        // Ends also when the screen goes meanwhile.
        Snake.scope.launch {
            val app = model.getApplication<android.app.Application>()
            outcomeOf {
                val text = model.listText(list)
                withContext(Dispatchers.IO) {
                    // "wt": a file that was there before is emptied first.
                    val out = app.contentResolver.openOutputStream(to, "wt") ?: throw Exception(tr("the file cannot be opened"))
                    out.use { it.write(text.toByteArray()) }
                }
            }.onFailure { model.report(Problem(tr("Could not save"), tr("The list was not saved: {0}", it.reason))) }
        }
    }
}
