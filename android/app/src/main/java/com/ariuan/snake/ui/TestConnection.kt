package com.ariuan.snake.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Config
import com.ariuan.snake.Verdict
import com.ariuan.snake.said
import com.ariuan.snake.tr
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Asks the core which policy a connection would follow; none is made. */
@Composable
internal fun TestConnection(model: AppModel, config: Config, sample: Boolean = false, onClose: () -> Unit) {
    var app by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf(if (sample) "mail.corp.example.com" else "") }
    var address by rememberSaveable { mutableStateOf("") }
    var picking by rememberSaveable { mutableStateOf(false) }
    var answer by remember { mutableStateOf<Result<Verdict>?>(null) }
    var asking by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()

    /** The answer is about what was asked: another question drops it. */
    fun changed() {
        asking?.cancel()
        asking = null
        answer = null
    }

    fun ask() {
        changed()
        asking = scope.launch {
            answer = model.test(app, name, address)
            asking = null
        }
    }
    LaunchedEffect(Unit) { if (sample) ask() }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Test a connection")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("See which policy a connection would follow. Fill in what you know: one is enough."))
                if (model.there == null) {
                    OutlinedButton(onClick = { picking = true }, modifier = Modifier.fillMaxWidth()) {
                        Text(if (app.isEmpty()) tr("Choose an app") else tr("App: {0}", model.label(app)))
                    }
                    if (app.isNotEmpty()) TextButton(onClick = { app = ""; changed() }) { Text(tr("Any app")) }
                } else {
                    Field(tr("App"), tr("Path of the program on {0}", model.here), app) { app = it; changed() }
                }
                Field(tr("Site"), "example.com", name, KeyboardType.Uri) { name = it; changed() }
                Field(tr("Address"), "203.0.113.7", address) { address = it; changed() }
                answer?.onSuccess { Text(it.describe(config), style = MaterialTheme.typography.bodyLarge) }
                    ?.onFailure { Text(it.message?.let(::said) ?: tr("Could not test"), color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            Button(onClick = ::ask, enabled = asking == null && listOf(app, name, address).any { it.isNotBlank() }) { Text(tr("Test")) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
    )
    // Last, so that it is on top also when the activity is made again.
    if (picking) {
        AppPicker(model, tr("Choose an app"), emptySet(), onDismiss = { picking = false }, single = true) {
            app = it.first()
            changed()
            picking = false
        }
    }
}

@Composable
private fun Field(label: String, example: String, value: String, keyboard: KeyboardType = KeyboardType.Ascii, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = { Text(example) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = keyboard),
        modifier = Modifier.fillMaxWidth(),
    )
}
