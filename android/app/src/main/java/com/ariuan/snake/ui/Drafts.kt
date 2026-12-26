package com.ariuan.snake.ui

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.ariuan.snake.tr

/**
 * What the open editor holds and has not saved yet: the policy, tunnel,
 * folder, profile, router or settings being changed, and the text typed
 * for them.
 *
 * A configuration change (rotating the phone, dark theme, font size, a
 * window resized on a foldable or tablet) makes the activity again, and
 * plain remember starts over. These values live in the AppModel instead,
 * a ViewModel, which the new activity gets back unchanged. They are not
 * put in the saved-instance Bundle (rememberSaveable): a whole
 * configuration can be large, and tunnel keys and passwords should not
 * leave the app's memory. The open editor itself is saved
 * (rememberSaveable in SnakeApp), so after the system ends the process
 * it opens again, from the saved configuration.
 *
 * Emptied whenever another editor, or none, opens (SnakeApp's edit()).
 * Used on the main thread only.
 */
class Drafts {
    private val values = HashMap<String, MutableState<*>>()

    /** Another one after each restore: an editor already on screen starts over with what came back (see EditorOf). */
    var restored by mutableIntStateOf(0)
        private set

    @Suppress("UNCHECKED_CAST")
    fun <T> state(name: String, init: () -> T): MutableState<T> =
        values.getOrPut(name) { mutableStateOf(init()) } as MutableState<T>

    fun remove(name: String) {
        values.remove(name)
    }

    fun clear() = values.clear()

    /** Changes what leaving() compares with, when something else than the person changed the draft. */
    @Suppress("UNCHECKED_CAST")
    fun first(name: String, change: (List<Any?>) -> List<Any?>) {
        val first = values["$name.first"] as? MutableState<List<Any?>> ?: return
        first.value = change(first.value)
    }

    /** What is typed now, for restore: a refused save's editor opens with it again. */
    fun copy(): Map<String, Any?> = values.mapValues { it.value.value }

    fun restore(typed: Map<String, Any?>) {
        values.clear()
        typed.forEach { (name, value) -> values[name] = mutableStateOf(value) }
        restored++
    }
}

/**
 * Like remember { mutableStateOf(init()) }, but kept in drafts: it
 * outlives the activity being made again. name is unique within an
 * editor; init runs only when the editor has no such value yet.
 */
@Composable
fun <T> rememberDraft(drafts: Drafts, name: String, init: () -> T): MutableState<T> =
    // No remember: after drafts.clear() the next composition must see the
    // new value, not a state object that is no longer in the map.
    drafts.state(name, init)

/**
 * What Back does in an editor: leave, after a question when something was
 * typed since it opened and is not saved. name is the editor's in drafts;
 * typed gives the values that its Save would use; first the ones to compare
 * with, when it opens with something typed already.
 */
@Composable
internal fun leaving(drafts: Drafts, name: String, typed: () -> List<Any?>, leave: () -> Unit, first: List<Any?>? = null): () -> Unit {
    val before = rememberDraft(drafts, "$name.first") { first ?: typed() }
    var asking by rememberSaveable { mutableStateOf(false) }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(tr("Discard the changes?")) },
            text = { Text(tr("What you changed here is not saved yet.")) },
            confirmButton = {
                TextButton(onClick = {
                    asking = false
                    leave()
                }) { Text(tr("Discard Changes"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("Keep Editing")) } },
        )
    }
    return { if (typed() == before.value) leave() else asking = true }
}

/** A set of strings (package names, choices) for rememberSaveable. */
val StringSetSaver: Saver<Set<String>, Any> = listSaver<Set<String>, String>(
    save = { it.toList() },
    restore = { it.toSet() },
)
