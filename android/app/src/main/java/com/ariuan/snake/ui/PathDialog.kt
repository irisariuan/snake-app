package com.ariuan.snake.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ariuan.snake.AppModel
import com.ariuan.snake.NetworkPath
import com.ariuan.snake.ShownPath
import com.ariuan.snake.controlsShown
import com.ariuan.snake.said
import com.ariuan.snake.tr
import kotlinx.coroutines.delay

/** Keeps the open dialog when the activity is made again. */
internal val ShownPathSaver = listSaver<ShownPath?, String>(
    save = { if (it == null) emptyList() else listOf(it.query, it.name) },
    restore = { if (it.size == 2) ShownPath(it[0], it[1]) else null },
)

/**
 * The way of a policy's, an exit's or a tunnel's connections, drawn from this
 * device to the last server: which servers are skipped, and why the others are not.
 * Read again while it is open.
 */
@Composable
internal fun PathDialog(model: AppModel, shown: ShownPath, onClose: () -> Unit) {
    var path by remember(shown) { mutableStateOf<NetworkPath?>(null) }
    var complaint by remember(shown) { mutableStateOf<String?>(null) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner, shown) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                model.path(shown.query).onSuccess {
                    path = it
                    complaint = null
                }.onFailure { complaint = it.message }
                delay(5000)
            }
        }
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Path of \u201c{0}\u201d", shown.name)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val now = path
                if (now == null && complaint == null) Text(tr("Finding the path\u2026"))
                if (now != null && now.text.isNotEmpty()) Text(said(now.text).controlsShown())
                if (now != null && now.hops.isNotEmpty()) {
                    Column {
                        Step(if (model.there == null) tr("This phone") else model.here, null, now.hops.first())
                        now.hops.forEachIndexed { i, hop -> Step(hop.name.controlsShown(), hop, now.hops.getOrNull(i + 1)) }
                    }
                    Text(
                        tr("The servers your connections pass, in order. With fast hop, Snake connects straight to the last one it can and skips those before it."),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                complaint?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(tr("Close")) } },
    )
}

/** One server with the line to the next: dotted where servers are skipped. */
@Composable
private fun Step(name: String, hop: NetworkPath.Hop?, next: NetworkPath.Hop?) {
    val scheme = MaterialTheme.colorScheme
    val past = hop?.isSkipped == true || next?.isSkipped == true
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).semantics(mergeDescendants = true) {}) {
        Canvas(Modifier.width(20.dp).fillMaxHeight()) {
            val at = Offset(size.width / 2, 12.dp.toPx())
            val r = 6.dp.toPx()
            if (next != null) {
                drawLine(
                    if (past) scheme.primary else scheme.outline, Offset(at.x, at.y + r + 3.dp.toPx()), Offset(at.x, size.height + at.y - r - 3.dp.toPx()),
                    strokeWidth = 2.dp.toPx(), cap = StrokeCap.Round,
                    pathEffect = if (past) PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 6.dp.toPx())) else null,
                )
            }
            if (hop?.isSkipped == true) drawCircle(scheme.outline, r - 1.dp.toPx(), at, style = Stroke(2.dp.toPx()))
            else drawCircle(if (hop == null || hop.isStraight) scheme.primary else scheme.outline, r, at)
        }
        Column(Modifier.padding(start = 12.dp, bottom = if (next == null) 0.dp else 16.dp)) {
            Text(name, style = MaterialTheme.typography.titleSmall, color = if (hop?.isSkipped == true) scheme.onSurfaceVariant else scheme.onSurface)
            if (hop != null) {
                Text(hop.stateText, style = MaterialTheme.typography.bodyMedium, color = if (hop.isStraight) scheme.primary else scheme.onSurfaceVariant)
                hop.notes.forEach { Text(said(it).controlsShown(), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant) }
            }
        }
    }
}
