"""Finds the string literals of a Swift, Kotlin or C# source file.

Used by phrases.py. A literal's key is its text with every value put
into it written as {0}, {1}, ...: "Delete \\(name)?" (Swift), "Delete
$name?" (Kotlin) and $"Delete {name}?" (C#) are all "Delete {0}?", which
is how the translations name it.
"""

import re
from dataclasses import dataclass, field

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\", "$": "$"}


@dataclass
class Literal:
    start: int  # offset of the first quote (or of C#'s $)
    end: int  # offset after the last quote
    key: str
    args: list = field(default_factory=list)  # source text of each value put in
    depth: int = 0  # > 0: inside a value of another literal
    kind: str = ""  # C#: "$" for an interpolated one


def literals(source, language):
    """Every literal of the file, outermost first, in order."""
    found = []
    _code(source, 0, language, found, 0, None)
    found.sort(key=lambda l: l.start)
    return found


def _code(s, i, language, found, depth, closer):
    """Reads code from i. With a closer (")" or "}"), returns the offset
    of the one that ends it; otherwise reads to the end of the file."""
    nest = 0
    opener = {")": "(", "}": "{"}.get(closer)
    while i < len(s):
        c = s[i]
        if s.startswith("//", i):
            i = s.find("\n", i)
            if i < 0:
                return len(s)
        elif s.startswith("/*", i):
            level, i = 1, i + 2
            while i < len(s) and level:
                if s.startswith("*/", i):
                    level, i = level - 1, i + 2
                elif language != "cs" and s.startswith("/*", i):
                    level, i = level + 1, i + 2
                else:
                    i += 1
        elif c == "'" and language != "swift":
            i += 1
            while s[i] != "'":
                i += 2 if s[i] == "\\" else 1
            i += 1
        elif c == '"' or (c in "$@#" and re.match(r'[$@#]+"', s[i : i + 6])):
            i = _literal(s, i, language, found, depth)
        elif closer and c == opener:
            nest, i = nest + 1, i + 1
        elif closer and c == closer:
            if nest == 0:
                return i
            nest, i = nest - 1, i + 1
        else:
            i += 1
    return i


def _literal(s, start, language, found, depth):
    prefix = re.match(r"[$@#]*", s[start:]).group()
    i = start + len(prefix)
    quotes = '"""' if s.startswith('"""', i) else '"'
    i += len(quotes)
    hashes = "#" * prefix.count("#")
    end = quotes + hashes
    verbatim = "@" in prefix or (language != "swift" and quotes == '"""')
    dollars = prefix.count("$")
    out, args = [], []

    def value(begin, closer, width=1):
        stop = _code(s, begin, language, found, depth + 1, closer)
        args.append(s[begin:stop])
        out.append("{%d}" % (len(args) - 1))
        return stop + width

    while True:
        if i >= len(s):
            raise ValueError("a string literal does not end: " + s[start : start + 60])
        if s.startswith(end, i):
            i += len(end)
            break
        c = s[i]
        if c == "\\" and not verbatim and s.startswith(hashes, i + 1):
            e = s[i + 1 + len(hashes)]
            after = i + 2 + len(hashes)
            if language == "swift" and e == "(":
                i = value(after, ")")
            elif e == "u":
                m = re.match(r"\{([0-9a-fA-F]+)\}|([0-9a-fA-F]{4})", s[after:])
                out.append(chr(int(m.group(1) or m.group(2), 16)))
                i = after + m.end()
            elif e == "\n":  # Swift: the line goes on
                i = after
            else:
                out.append(ESCAPES.get(e, e))
                i = after
        elif language == "kt" and c == "$" and s.startswith("{", i + 1):
            i = value(i + 2, "}")
        elif language == "kt" and c == "$" and re.match(r"[A-Za-z_]", s[i + 1]):
            m = re.match(r"\w+", s[i + 1 :])
            args.append(m.group())
            out.append("{%d}" % (len(args) - 1))
            i += 1 + m.end()
        elif language == "cs" and dollars and c in "{}" and s.startswith(c * 2, i) and dollars == 1:
            out.append(c)
            i += 2
        elif language == "cs" and dollars and s.startswith("{" * dollars, i):
            i = value(i + dollars, "}", dollars)
        else:
            out.append(c)
            i += 1
    key = "".join(out)
    if quotes == '"""':
        key = _multiline(key)
    found.append(Literal(start, i, key, args, depth, "$" if dollars else ""))
    return i


def _multiline(text):
    """Swift and C#: the closing quotes' indentation is not part of it."""
    if not text.startswith("\n"):
        return text
    lines = text[1:].split("\n")
    indent = lines.pop()
    if indent.strip():
        return text
    return "\n".join(line.removeprefix(indent) for line in lines)
