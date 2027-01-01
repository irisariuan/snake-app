package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppRelease
import com.ariuan.snake.AppUpdater
import com.ariuan.snake.Snake
import com.ariuan.snake.bytesText
import com.ariuan.snake.tr
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

/** While the app is on screen: the daily look, and Android's question about an update. */
@Composable
internal fun UpdateRounds() {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val ask = AppUpdater.state.collectAsStateWithLifecycle().value.ask
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                AppUpdater.lookIfDue(context)
                delay(3_600_000)
            }
        }
    }
    LaunchedEffect(owner, ask) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (ask != null) {
                context.startActivity(ask)
                AppUpdater.asked()
            } else {
                while (true) {
                    delay(15_000)
                    AppUpdater.back(context)
                }
            }
        }
    }
}

/** What the Update button does. The first time, Android has to let Snake install apps. */
@Composable
private fun rememberUpdate(): () -> Unit {
    val context = LocalContext.current
    val allow = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (AppUpdater.mayInstall(context)) AppUpdater.update(context)
    }
    return {
        if (AppUpdater.mayInstall(context)) AppUpdater.update(context)
        else try {
            allow.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
        } catch (e: ActivityNotFoundException) {
            AppUpdater.trouble(tr("Android\u2019s settings could not be opened."))
        }
    }
}

/** On the Overview: there is a newer Snake. */
@Composable
internal fun UpdateCard() {
    val s by AppUpdater.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    // Not with the daily look off, unless it is being installed.
    val busy = s.work == AppUpdater.Work.DOWNLOADING || s.work == AppUpdater.Work.INSTALLING
    val new = AppUpdater.behind ?: return
    if (!busy && !AppUpdater.looks(context)) return
    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 8.dp, bottom = 8.dp),
    ) {
        Column(Modifier.padding(16.dp)) {
            Text(tr("A newer Snake is available"), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
            UpdatePart(new, s)
        }
    }
}

/** The version, and the button or how far it is. */
@Composable
private fun UpdatePart(new: AppRelease, s: AppUpdater.State) {
    val update = rememberUpdate()
    val routing by Snake.routing.collectAsStateWithLifecycle()
    val lockdown by Snake.lockdown.collectAsStateWithLifecycle()
    val small = MaterialTheme.typography.bodyMedium
    Text(tr("Version {0}, {1}", new.number, bytesText(new.size)), style = small)
    when (s.work) {
        AppUpdater.Work.DOWNLOADING -> {
            Text(tr("Downloading…"), style = small, modifier = Modifier.padding(top = 8.dp))
            LinearProgressIndicator(progress = { s.done }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp))
        }
        AppUpdater.Work.INSTALLING -> Text(tr("Installing… Snake closes when it is done."), style = small, modifier = Modifier.padding(top = 8.dp))
        else -> {
            s.problem?.let { Text(it, style = small, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 8.dp)) }
            Text(
                when {
                    !routing -> tr("Snake closes while Android installs it.")
                    lockdown -> tr("Snake closes while Android installs it. Routing stops for a moment and comes back on by itself; until then Android blocks all connections.")
                    else -> tr("Snake closes while Android installs it. Routing stops for a moment and comes back on by itself; in that moment apps connect directly, without kill switches.")
                },
                style = small,
                modifier = Modifier.padding(top = 8.dp),
            )
            FilledTonalButton(onClick = update, enabled = s.work == null, modifier = Modifier.padding(top = 8.dp)) { Text(tr("Update")) }
        }
    }
}

/** In the settings: the daily look, and looking now. */
@Composable
internal fun UpdateSettings() {
    val context = LocalContext.current
    val mine = AppUpdater.mine ?: return
    val s by AppUpdater.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var looks by remember { mutableStateOf(AppUpdater.looks(context)) }
    SectionTitle(tr("Updates"))
    SwitchRow(
        tr("Look for a newer Snake every day"),
        tr("While the app is open, Snake asks GitHub once a day, which sees your address. It downloads nothing until you press Update."),
        looks,
    ) {
        looks = it
        AppUpdater.setLooks(context, it)
    }
    val new = AppUpdater.behind
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        if (new != null) {
            Text(tr("A newer Snake is available"), style = MaterialTheme.typography.titleMedium)
            UpdatePart(new, s)
        } else {
            val small = MaterialTheme.typography.bodyMedium
            Text(s.problem ?: if (s.checked == null) tr("Not checked yet.") else tr("This app is up to date."), style = small)
            FilledTonalButton(onClick = { scope.launch { AppUpdater.look(context) } }, enabled = s.work == null, modifier = Modifier.padding(top = 8.dp)) {
                Text(if (s.work == AppUpdater.Work.LOOKING) tr("Checking…") else tr("Check now"))
            }
        }
        Text(
            listOfNotNull(
                tr("Version {0}", AppRelease.numberOf(mine)),
                s.checked?.let { tr("Last checked {0}", DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(it))) },
            ).joinToString("\n"),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 8.dp),
        )
    }
}
