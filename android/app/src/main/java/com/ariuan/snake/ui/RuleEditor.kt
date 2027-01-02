package com.ariuan.snake.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.PopupProperties
import com.ariuan.snake.AppModel
import com.ariuan.snake.RuleCheck
import com.ariuan.snake.OwnTexts
import com.ariuan.snake.Problem
import com.ariuan.snake.RuleText
import com.ariuan.snake.isHiss
import com.ariuan.snake.keepingIndent
import com.ariuan.snake.pastingPlace
import com.ariuan.snake.outcomeOf
import com.ariuan.snake.reason
import com.ariuan.snake.samePlace
import com.ariuan.snake.applySuggestion
import com.ariuan.snake.forAndroid
import com.ariuan.snake.mergeCompletions
import com.ariuan.snake.packageCompletion
import com.ariuan.snake.tr
import com.ariuan.snake.said
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// A sites line that names an app rule in brackets: app:(..., in version 2 app(...
private val appSiteLine = Regex("app:?\\s*\\(", RegexOption.IGNORE_CASE)

/**
 * A rule box: one rule per line, coloured by the core's rule checker,
 * with a wavy underline under a line that needs fixing (red: saving
 * would refuse it; another colour: likely a mistake), and suggestions
 * at the cursor in a menu under the box. The keyboard's own corrections
 * are off: rules are not words.
 *
 * Rules in version 2 (Hiss.kt) also have a button that gives them the usual
 * form; there a new line begins as far in as the one above, and Tab types two spaces.
 */
@Composable
fun RuleEditor(
    model: AppModel,
    text: String,
    onChange: (String) -> Unit,
    mode: String,
    label: String,
    placeholder: String,
    onCheck: (RuleCheck?) -> Unit = {},
    /** The apps box's text, for the sites box: its lines use the tags. */
    appsText: String? = null,
    autoFocus: Boolean = false,
    /** Only to look at. */
    readOnly: Boolean = false,
) {
    val reportCheck by rememberUpdatedState(onCheck)
    var value by remember { mutableStateOf(TextFieldValue(text, TextRange(text.length))) }
    // Changed from outside (a picker added lines): take it, cursor at the end.
    val own = remember { OwnTexts() }
    LaunchedEffect(text) {
        if (own.isOthers(text, value.text)) value = TextFieldValue(text, TextRange(text.length))
    }
    val interaction = remember { MutableInteractionSource() }
    val focus = remember { FocusRequester() }
    LaunchedEffect(autoFocus) {
        if (autoFocus) focus.requestFocus()
    }
    val focused by interaction.collectIsFocusedAsState()
    var check by remember { mutableStateOf<RuleCheck?>(null) }
    // The text the check was made for: colours of an older text would land on the wrong letters.
    var checkedText by remember { mutableStateOf<String?>(null) }
    var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
    var dismissedAt by remember { mutableStateOf<TextFieldValue?>(null) }
    // The sites box needs the installed apps only for app:( lines; they
    // are this device's, so not for a computer's rules.
    val needsApps = model.there == null && (mode == com.ariuan.snake.RULES_APPS || appSiteLine.containsMatchIn(value.text))
    val apps by produceState(initialValue = emptyList<com.ariuan.snake.InstalledApp>(), needsApps) {
        if (needsApps && this.value.isEmpty()) this.value = model.installedApps()
    }

    val cursor = if (focused && value.selection.collapsed) value.selection.start else null
    LaunchedEffect(value.text, cursor, appsText) {
        delay(150)
        val t = value.text
        val result = model.checkRules(t, mode, cursor, appsText)
        check = result
        checkedText = t
        reportCheck(result)
    }

    val hiss = remember(value.text, mode) { mode != com.ariuan.snake.RULES_APPS && isHiss(value.text) }
    val scope = rememberCoroutineScope()
    var formatting by remember { mutableStateOf(false) }
    fun put(new: TextFieldValue) {
        val changed = new.text != value.text
        value = new
        if (!changed) return
        own.tell(new.text)
        onChange(new.text)
    }

    val colors = ruleColors()
    val current = check?.takeIf { checkedText == value.text }
    val transformation = remember(current, colors) {
        object : VisualTransformation {
            override fun filter(text: AnnotatedString) = TransformedText(highlight(text, current, colors), OffsetMapping.Identity)
        }
    }

    val completion = if (readOnly || cursor == null || current == null || dismissedAt == value) {
        null
    } else {
        mergeCompletions(current.completion?.let { if (model.there == null) it.forAndroid() else it }, packageCompletion(value.text, cursor, apps, mode))
    }
    val errors = current?.errors ?: 0

    Column {
        Box {
            BasicTextField(
                value = value,
                onValueChange = {
                    // Rules for one place become a block of the text.
                    val pasted = if (hiss && it.selection.collapsed) pastingPlace(value.text, value.selection.min, value.selection.max, it.text, it.selection.start) else null
                    val indented = pasted ?: if (hiss && it.selection.collapsed) keepingIndent(value.text, value.selection.min, value.selection.max, it.text, it.selection.start) else null
                    if (indented != null) {
                        put(TextFieldValue(indented.first, TextRange(indented.second)))
                    } else {
                        put(it)
                    }
                },
                readOnly = readOnly,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 112.dp)
                    // Of a keyboard with keys; Shift and Tab still leave the box.
                    .onPreviewKeyEvent {
                        if (!hiss || readOnly || it.key != Key.Tab || it.isShiftPressed || it.isCtrlPressed || it.isAltPressed) return@onPreviewKeyEvent false
                        if (it.type == KeyEventType.KeyDown) {
                            val s = value.selection
                            put(TextFieldValue(value.text.replaceRange(s.min, s.max, "  "), TextRange(s.min + 2)))
                        }
                        true
                    }
                    .focusRequester(focus),
                textStyle = MaterialTheme.typography.bodyLarge.copy(
                    fontFamily = FontFamily.Monospace,
                    color = MaterialTheme.colorScheme.onSurface,
                ),
                // Rules are not words: the keyboard's own suggestions and
                // corrections stay off. A visible-password layout is the
                // one keyboards reliably show without word suggestions
                // (a Uri layout still showed them on the emulator's Gboard).
                keyboardOptions = KeyboardOptions(
                    capitalization = KeyboardCapitalization.None,
                    autoCorrectEnabled = false,
                    // A text to look for, and the name of a network, can be in any language.
                    keyboardType = if (hiss || mode == com.ariuan.snake.RULES_INTERCEPT) KeyboardType.Text else KeyboardType.PasswordVisible,
                ),
                singleLine = false,
                visualTransformation = transformation,
                interactionSource = interaction,
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                onTextLayout = { layout = it },
                decorationBox = { inner ->
                    OutlinedTextFieldDefaults.DecorationBox(
                        value = value.text,
                        innerTextField = {
                            Box(
                                Modifier.drawWithContent {
                                    drawContent()
                                    val l = layout ?: return@drawWithContent
                                    current?.let { drawMarks(it, value.text, l, colors) }
                                },
                            ) { inner() }
                        },
                        enabled = !readOnly,
                        singleLine = false,
                        visualTransformation = transformation,
                        interactionSource = interaction,
                        isError = errors > 0,
                        label = { Text(label) },
                        placeholder = { Text(placeholder, fontFamily = FontFamily.Monospace) },
                        supportingText = { Text(RuleText.summary(RuleText.parse(value.text, mode))) },
                    )
                },
            )
            DropdownMenu(
                expanded = completion != null && completion.items.isNotEmpty(),
                onDismissRequest = { dismissedAt = value },
                // The keyboard stays: typing goes on while the menu shows.
                properties = PopupProperties(focusable = false),
                // About five rows; the rest scrolls.
                modifier = Modifier.heightIn(max = 280.dp),
                // Each new list starts at its top.
                scrollState = remember(completion?.items) { ScrollState(0) },
            ) {
                completion?.items?.forEach { item ->
                    DropdownMenuItem(
                        text = {
                            Column {
                                Text(item.text, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (item.detail.isNotEmpty()) {
                                    Text(
                                        said(item.detail),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        },
                        onClick = {
                            val (t, at) = applySuggestion(value.text, completion, item)
                            put(TextFieldValue(t, TextRange(at)))
                        },
                    )
                }
            }
        }
        if (hiss && !readOnly) {
            TextButton(enabled = !formatting, onClick = {
                val was = value.text
                formatting = true
                scope.launch {
                    outcomeOf { model.formatRules(was) }
                        // What was typed meanwhile stays.
                        .onSuccess { if (it != was && value.text == was) put(TextFieldValue(it, TextRange(samePlace(was, value.selection.start, it)))) }
                        .onFailure { model.report(Problem(tr("Could not format the rules"), it.reason)) }
                    formatting = false
                }
            }) { Text(tr("Format")) }
        }
        // What needs fixing, line by line (the first few).
        current?.lines?.filter { it.error.isNotEmpty() || it.warning.isNotEmpty() }?.take(4)?.forEach { l ->
            val err = l.error.isNotEmpty()
            Text(
                tr("Line {0}: ", l.line) + said(if (err) l.error else l.warning),
                style = MaterialTheme.typography.bodySmall,
                color = if (err) colors.error else colors.warning,
                modifier = Modifier.padding(start = 16.dp, top = 4.dp),
            )
        }
    }
}

/** Colours per part kind (snake-core rules package). */
internal data class RuleColors(
    val comment: Color,
    val keyword: Color,
    val negate: Color,
    val operator: Color,
    val regex: Color,
    val number: Color,
    val path: Color,
    val name: Color,
    val error: Color,
    val warning: Color,
)

@Composable
private fun ruleColors(): RuleColors {
    val c = MaterialTheme.colorScheme
    return RuleColors(
        comment = c.onSurfaceVariant,
        keyword = c.primary,
        negate = c.error,
        operator = c.tertiary,
        regex = c.secondary,
        number = c.tertiary,
        path = c.secondary,
        name = c.tertiary,
        error = c.error,
        warning = c.tertiary,
    )
}

/** Line start offsets of a text. */
private fun lineStarts(text: String): IntArray {
    val starts = ArrayList<Int>()
    starts += 0
    text.forEachIndexed { i, ch -> if (ch == '\n') starts += i + 1 }
    return starts.toIntArray()
}

private fun highlight(t: AnnotatedString, check: RuleCheck?, colors: RuleColors): AnnotatedString {
    if (check == null) return t
    val text = t.text
    val starts = lineStarts(text)
    return buildAnnotatedString {
        append(text)
        for (l in check.lines) {
            val i = l.line - 1
            if (i !in starts.indices) continue
            val lineEnd = if (i + 1 < starts.size) starts[i + 1] - 1 else text.length
            for (p in l.parts) {
                val s = (starts[i] + p.start).coerceIn(starts[i], lineEnd)
                val e = (s + p.len).coerceIn(s, lineEnd)
                if (e <= s) continue
                val style = when (p.kind) {
                    "comment" -> SpanStyle(color = colors.comment, fontStyle = FontStyle.Italic)
                    "keyword", "trigger" -> SpanStyle(color = colors.keyword, fontWeight = FontWeight.SemiBold)
                    "action" -> SpanStyle(color = colors.keyword, fontWeight = FontWeight.Bold)
                    "negate" -> SpanStyle(color = colors.negate, fontWeight = FontWeight.SemiBold)
                    "operator", "wildcard" -> SpanStyle(color = colors.operator)
                    "regex" -> SpanStyle(color = colors.regex)
                    "number" -> SpanStyle(color = colors.number)
                    "path", "name" -> SpanStyle(color = colors.path)
                    // Only in version 2.
                    "fact", "function", "type" -> SpanStyle(color = colors.keyword)
                    "argument" -> SpanStyle(color = colors.comment)
                    "variable" -> SpanStyle(color = colors.name, fontWeight = FontWeight.SemiBold)
                    "text" -> SpanStyle(color = colors.path)
                    "escape" -> SpanStyle(color = colors.path, fontWeight = FontWeight.SemiBold)
                    "mistake" -> SpanStyle(color = colors.error)
                    else -> null // domain, and what a newer core tells apart: plain text
                } ?: continue
                addStyle(style, s, e)
            }
        }
    }
}

/** Wavy underlines under the marked part of each line with a problem, like the system's spelling marks. */
private fun DrawScope.drawMarks(check: RuleCheck, text: String, layout: TextLayoutResult, colors: RuleColors) {
    if (layout.layoutInput.text.text != text) return
    val starts = lineStarts(text)
    for (l in check.lines) {
        if (l.error.isEmpty() && l.warning.isEmpty()) continue
        val i = l.line - 1
        if (i !in starts.indices) continue
        val lineEnd = if (i + 1 < starts.size) starts[i + 1] - 1 else text.length
        var s = starts[i]
        var e = lineEnd
        l.mark?.let { m ->
            s = (starts[i] + m.start).coerceIn(starts[i], lineEnd)
            e = (s + m.len).coerceIn(s, lineEnd)
        }
        if (e <= s) {
            // Nothing to underline (an empty line): mark one letter's width.
            if (s >= lineEnd) continue
            e = s + 1
        }
        val color = if (l.error.isNotEmpty()) colors.error else colors.warning
        val first = layout.getLineForOffset(s)
        val last = layout.getLineForOffset(e - 1)
        for (row in first..last) {
            val x0 = if (row == first) layout.getHorizontalPosition(s, true) else layout.getLineLeft(row)
            val x1 = if (row == last) layout.getHorizontalPosition(e, true) else layout.getLineRight(row)
            wave(minOf(x0, x1), maxOf(x0, x1), layout.getLineBottom(row) - 1.dp.toPx(), color)
        }
    }
}

private fun DrawScope.wave(x0: Float, x1: Float, y: Float, color: Color) {
    if (x1 - x0 < 1f) return
    val half = 2.dp.toPx()
    val amp = 1.2.dp.toPx()
    val path = Path()
    path.moveTo(x0, y)
    var x = x0
    var up = true
    while (x < x1) {
        val nx = minOf(x + half, x1)
        path.lineTo(nx, if (up) y - amp else y + amp)
        x = nx
        up = !up
    }
    drawPath(path, color, style = Stroke(width = 1.dp.toPx()))
}
