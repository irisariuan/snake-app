package com.ariuan.snake.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import com.ariuan.snake.AppModel
import com.ariuan.snake.CodeColours
import com.ariuan.snake.RulePart
import com.ariuan.snake.lineRange
import kotlinx.coroutines.delay

/** The same colours in every app. null: as the other text, also for a kind that a newer core has. */
internal fun codeColour(kind: String, dark: Boolean): Color? = when (kind) {
    "key" -> if (dark) Color(0xFF79C0FF) else Color(0xFF0550AE)
    "string" -> if (dark) Color(0xFF7EE787) else Color(0xFF116329)
    "number" -> if (dark) Color(0xFFFFA657) else Color(0xFF953800)
    "word" -> if (dark) Color(0xFFD2A8FF) else Color(0xFF8250DF)
    "comment" -> if (dark) Color(0xFF9198A1) else Color(0xFF59636E)
    "tag" -> if (dark) Color(0xFFFF9BCE) else Color(0xFFA0306B)
    "call" -> if (dark) Color(0xFF76E3EA) else Color(0xFF1B7C83)
    else -> null
}

/** A text with its colours. Parts that do not fit it are left out. */
internal fun colouredCode(text: String, parts: List<RulePart>, dark: Boolean): AnnotatedString =
    AnnotatedString.Builder(text).apply { colour(parts, text.length, dark) }.toAnnotatedString()

private fun AnnotatedString.Builder.colour(parts: List<RulePart>, length: Int, dark: Boolean) {
    for (p in CodeColours.fitting(parts, length)) codeColour(p.kind, dark)?.let { addStyle(SpanStyle(color = it), p.start, p.start + p.len) }
}

/**
 * The colours of the code in a text box, and the mark of a line with an error
 * (from 1; 0: none). type: as in a Content-Type header; null: it is no code.
 * The colours follow a moment after the last key; an older core has none.
 */
@Composable
internal fun codeColours(model: AppModel, text: String, type: String?, badLine: Int = 0): VisualTransformation {
    var got by remember { mutableStateOf<CodeColours?>(null) }
    var asked by remember { mutableStateOf(false) }
    LaunchedEffect(text, type) {
        if (type == null) {
            got = null
            return@LaunchedEffect
        }
        // The first time at once; then also when the core gave none.
        if (asked) delay(150)
        asked = true
        model.colours(text, type)?.let { got = it }
    }
    val parts = remember(got, text, type) { if (type == null) emptyList() else got?.carriedTo(text).orEmpty() }
    val dark = isSystemInDarkTheme()
    val mark = MaterialTheme.colorScheme.errorContainer
    return remember(parts, badLine, mark, dark) {
        if (parts.isEmpty() && badLine == 0) VisualTransformation.None else Coloured(parts, badLine, mark, dark)
    }
}

private class Coloured(private val parts: List<RulePart>, private val badLine: Int, private val mark: Color, private val dark: Boolean) : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val out = AnnotatedString.Builder(text).apply {
            colour(parts, text.length, dark)
            if (badLine > 0) lineRange(text.text, badLine)?.let { addStyle(SpanStyle(background = mark), it.first, it.last + 1) }
        }
        return TransformedText(out.toAnnotatedString(), OffsetMapping.Identity)
    }
}
