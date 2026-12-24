@file:OptIn(ExperimentalMaterial3Api::class)

package com.ariuan.snake.ui

import android.content.ActivityNotFoundException
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.ariuan.snake.AppModel
import com.ariuan.snake.Exchange
import com.ariuan.snake.ParsedExchange
import com.ariuan.snake.bytesText
import com.ariuan.snake.controlsShown
import com.ariuan.snake.tr
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException

/** The headers and bodies of a request and its answer, parsed or as they came. */
internal fun LazyListScope.exchangeContents(e: Exchange, model: AppModel, dark: Boolean, raw: Boolean, onRaw: (Boolean) -> Unit) {
    val requestHeaders = listOf(e.requestHeaders.joinToString("\n") { it.controlsShown() })
    val answerHeaders = listOf(e.answerHeaders.joinToString("\n") { it.controlsShown() })
    val parsed = e.parsed
    if (parsed == null) {
        // The list has no contents, and an older core does not parse.
        rawText(tr("Request headers"), requestHeaders)
        rawText(tr("Request body"), listOf(e.requestBody))
        rawText(tr("Answer headers"), answerHeaders)
        rawText(tr("Answer body"), listOf(e.answerBody))
        return
    }
    item(key = "how") {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
            listOf(tr("Parsed") to false, tr("Raw") to true).forEachIndexed { i, (text, value) ->
                SegmentedButton(selected = raw == value, onClick = { onRaw(value) }, shape = SegmentedButtonDefaults.itemShape(i, 2)) { Text(text) }
            }
        }
    }
    if (raw) {
        rawText(tr("Request headers"), requestHeaders)
        rawBody(tr("Request body"), parsed.requestBody, e.wholeRequest)
        saveBody(e, e.wholeRequest, true, model)
        rawText(tr("Answer headers"), answerHeaders)
        rawBody(tr("Answer body"), parsed.answerBody, e.wholeAnswer)
        saveBody(e, e.wholeAnswer, false, model)
    } else {
        fields(tr("Parameters in the address"), parsed.query)
        fields(tr("Request headers"), parsed.requestHeaders)
        parsedBody(tr("Request body"), parsed.requestBody, dark, e.wholeRequest)
        saveBody(e, e.wholeRequest, true, model)
        fields(tr("Answer headers"), parsed.answerHeaders)
        parsedBody(tr("Answer body"), parsed.answerBody, dark, e.wholeAnswer)
        saveBody(e, e.wholeAnswer, false, model)
    }
}

private fun LazyListScope.title(text: String) = item {
    Text(text, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 12.dp, bottom = 4.dp))
}

private fun LazyListScope.rawText(title: String, blocks: List<String>) {
    if (blocks.all { it.isEmpty() }) return
    title(title)
    items(blocks) { Code(AnnotatedString(it.removeSuffix("\n"))) }
}

private fun LazyListScope.rawBody(title: String, body: ParsedExchange.Body?, whole: Exchange.Whole?) {
    if (body == null) return
    if (body.raw.isEmpty()) title(title) else rawText(title, body.raw)
    if (body.raw.isNotEmpty()) copyButton(title) { body.raw.joinToString("") }
    note(body, whole)
}

private const val MOST_COPIED = 200_000

/** Copies all of a body: a selection reaches only what is on the screen. */
private fun LazyListScope.copyButton(title: String, text: () -> String) = item {
    val context = LocalContext.current
    TextButton(onClick = { copySecret(context, title, text()) }) { Text(tr("Copy")) }
}

/** Saves a whole body where the person chooses. */
private fun LazyListScope.saveBody(e: Exchange, whole: Exchange.Whole?, sent: Boolean, model: AppModel) {
    if (whole == null) return
    item {
        val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { to ->
            if (to != null) model.saveBody(e.id, sent, to)
        }
        TextButton(onClick = {
            try {
                saver.launch(e.fileName(sent))
            } catch (_: ActivityNotFoundException) {
                model.message.value = tr("No app here can save a file.")
            }
        }) { Text(tr("Save body ({0})", bytesText(whole.size))) }
    }
}

/** What of a body is not there. */
private fun LazyListScope.note(body: ParsedExchange.Body, whole: Exchange.Whole?) {
    val all = whole != null && !whole.cut
    val text = when {
        all && body.kind == ParsedExchange.LEFT_OUT -> tr("This is not a text or picture that can be shown. Save it to open it with another app.")
        whole != null && body.kind == ParsedExchange.LEFT_OUT -> tr("Only the start is kept, and it cannot be shown. Save it to open it with another app.")
        all && body.cut -> tr("Only the start is shown. Save it to see all of it.")
        body.kind == ParsedExchange.LEFT_OUT -> tr("Not kept. Snake keeps only texts, and a few pictures that are not too large.")
        body.cut -> tr("Only the start is kept.")
        else -> return
    }
    item { Note(text) }
}

private fun LazyListScope.fields(title: String, list: List<ParsedExchange.Field>) {
    if (list.isEmpty()) return
    title(title)
    fields(list)
}

private fun LazyListScope.fields(list: List<ParsedExchange.Field>) = items(list) { f ->
    NamedText(f.name) {
        if (f.parts.isEmpty()) {
            Text(f.value, style = MaterialTheme.typography.bodyMedium)
        } else {
            val quiet = MaterialTheme.colorScheme.onSurfaceVariant
            f.parts.forEach { p ->
                Text(
                    buildAnnotatedString {
                        if (p.value.isEmpty()) {
                            append(p.name)
                        } else {
                            withStyle(SpanStyle(color = quiet)) { append(p.name) }
                            append("  " + p.value)
                        }
                    },
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
        }
    }
}

private fun LazyListScope.parsedBody(title: String, body: ParsedExchange.Body?, dark: Boolean, whole: Exchange.Whole?) {
    if (body == null) return
    title(if (body.format.isEmpty()) title else title + " \u00b7 " + body.format)
    when (body.kind) {
        ParsedExchange.TEXT -> {
            items(body.blocks) { b -> Code(remember(b, dark) { coloured(b, dark) }) }
            // The clipboard takes up to about 1 MB: laid out, a text can be too long.
            copyButton(title) {
                val length = body.blocks.sumOf { b -> b.sumOf { it.text.length } }
                if (length <= MOST_COPIED) body.blocks.joinToString("") { b -> b.joinToString("") { it.text } } else body.raw.joinToString("")
            }
        }
        ParsedExchange.FORM -> fields(body.fields)
        ParsedExchange.IMAGE -> item { SitePicture(body.data) }
        ParsedExchange.LEFT_OUT -> {}
        else -> items(body.raw) { Code(AnnotatedString(it.removeSuffix("\n"))) }
    }
    note(body, whole)
}

/** A small title over what it names. */
@Composable
internal fun NamedText(title: String, content: @Composable () -> Unit) {
    Column(Modifier.padding(bottom = 10.dp)) {
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        content()
    }
}

@Composable
private fun Code(text: AnnotatedString) = Text(text, style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))

private fun coloured(runs: List<ParsedExchange.Run>, dark: Boolean) = buildAnnotatedString {
    runs.forEachIndexed { i, r ->
        // The block's last line break would show as an empty line.
        val text = if (i == runs.lastIndex) r.text.removeSuffix("\n") else r.text
        val colour = colour(r.kind, dark)
        if (colour == null) append(text) else withStyle(SpanStyle(color = colour)) { append(text) }
    }
}

/** The same colours in every app. */
private fun colour(kind: String, dark: Boolean): Color? = when (kind) {
    "key" -> if (dark) Color(0xFF79C0FF) else Color(0xFF0550AE)
    "string" -> if (dark) Color(0xFF7EE787) else Color(0xFF116329)
    "number" -> if (dark) Color(0xFFFFA657) else Color(0xFF953800)
    "word" -> if (dark) Color(0xFFD2A8FF) else Color(0xFF8250DF)
    "comment" -> if (dark) Color(0xFF9198A1) else Color(0xFF59636E)
    "tag" -> if (dark) Color(0xFFFF9BCE) else Color(0xFFA0306B)
    else -> null
}

private class Opened(val bitmap: Bitmap?, val width: Int = 0, val height: Int = 0)

/** A picture from a site. Nothing is loaded: it is what went through. */
@Composable
private fun SitePicture(data: ByteArray) {
    val opened by produceState<Opened?>(null, data) { value = withContext(Dispatchers.Default) { openPicture(data) } }
    val o = opened ?: return
    if (o.bitmap == null) {
        AboutPicture(tr("This picture cannot be shown."))
        return
    }
    Column {
        Image(
            remember(o) { o.bitmap.asImageBitmap() },
            contentDescription = tr("Picture"),
            contentScale = ContentScale.Inside,
            alignment = Alignment.CenterStart,
            modifier = Modifier.heightIn(max = 360.dp),
        )
        AboutPicture("${o.width} \u00d7 ${o.height} \u00b7 ${bytesText(data.size.toLong())}")
    }
}

/** In line with the picture, unlike a Note. */
@Composable
private fun AboutPicture(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 4.dp),
    )
}

/** A small file can claim to be a huge picture, which takes that much memory to open. */
private const val MOST_PIXELS = 64_000_000L

/** No larger than it is shown. */
private const val MOST_SHOWN = 2048

private fun openPicture(data: ByteArray): Opened {
    var width = 0
    var height = 0
    return try {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(data)) { decoder, info, _ ->
            width = info.size.width
            height = info.size.height
            if (width.toLong() * height > MOST_PIXELS) throw IOException("too large")
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetSampleSize((maxOf(width, height) + MOST_SHOWN - 1) / MOST_SHOWN)
        }
        Opened(bitmap, width, height)
    } catch (e: Exception) { // whatever the decoder thinks of it
        Opened(null)
    }
}
