#!/usr/bin/env python3
"""The translations of every Snake app.

    python3 i18n/phrases.py            write the files the apps read
    python3 i18n/phrases.py --check    fail when a text has no translation,
                                       or the written files are out of date
    python3 i18n/phrases.py --missing  print the texts without a translation

The apps' code holds the English texts. This script collects them (see
README.md here for how a text is marked), looks them up in the language
files next to it (zh-Hans.json, zh-Hant.json, ja.json, ko.json) and
writes each app's own files from them.
"""

import itertools
import json
import re
import sys
from pathlib import Path

from literals import literals

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
LANGUAGES = ["zh-Hans", "zh-Hant", "ja", "ko"]

# SwiftUI, AppIntents: a literal right after these is looked up by the
# system itself, when nothing else is made of it (a comma or the closing
# bracket follows).
SWIFT_VIEWS = (
    "Text|Button|Label|Toggle|Section|Picker|TextField|SecureField|LabeledContent|Menu|ProgressView|Window"
    "|ControlWidgetToggle|DisclosureGroup|Link|Stepper|NavigationLink|Tab|ContentUnavailableView"
)
SWIFT_MODIFIERS = (
    "help|navigationTitle|navigationSubtitle|accessibilityLabel|accessibilityHint|accessibilityValue"
    "|alert|confirmationDialog|badge|configurationDisplayName|displayName|description"
)
SWIFT_DIRECT = re.compile(
    rf"(?<![\w.])(?:{SWIFT_VIEWS})\(\s*$|\.(?:{SWIFT_MODIFIERS})\(\s*$"
    r"|\.searchable\(text: [$\w.]+, (?:placement: [^\"]*, )?prompt: $"
    r"|(?:LocalizedStringResource|LocalizedStringKey|TypeDisplayRepresentation|IntentDialog) = "
    r'(?:[^"\n]* \? (?:"[^"]*" : )?)?$'
    r"|IntentDescription\(\s*$|Summary\($|dialog: $|shortTitle: $|@Parameter\(title: $"
)
# Swift: the cases of a property that is a LocalizedStringKey, or of an
# AppEnum's representations.
SWIFT_BLOCK = re.compile(
    r"(?:: LocalizedStringKey(?: \{|\? \{)|caseDisplayRepresentations: \[\w+: DisplayRepresentation\] = \[)"
)
CALL = {
    "swift": re.compile(r"(?<!\w)tr\(\s*$"),
    "kt": re.compile(r"(?<!\w)(?:tr|mark)\(\s*$"),
    "cs": re.compile(r"(?<!\w)Tr\.[TF]\(\s*$"),
    "js": re.compile(r"(?<![\w.])tr\(\s*$"),
}
# Names, and examples of what to type: the same in every language.
SAME = re.compile(
    r"(?:Snake|Snakey|WireGuard|OpenVPN|Mamba|Cobra|Viper|Boa|UDP|TCP|DNS|IPv6|OK|MTU|PID .*|IP"
    r"|[\w.\-+*/:=]*[./:=][\w.\-+*/:=…]*|(?:\{\d+\}|[\W\d])*)"
)
# Looks like something a person reads: two words, or an ellipsis.
WORDS = re.compile(r"[a-z,):] [a-zA-Z“(]|\b[A-Z] [a-z]|\bA [A-Z]|[a-z]…|\([a-z]")
NOT_SHOWN = re.compile(
    r"(?:fatalError|precondition|assert|print|NSLog|error|Log\.\w|log\.\w+|IllegalStateException|Exception|contains)\(.*$|debugDescription: $"
)

# Texts with a space in them that nobody reads: names of background
# tasks, fonts, formats, searches, samples of the test pictures.
NOT_TEXTS = {
    # Rules as they are written.
    "@place mitm {",
    """example.com/ads -> drop
example.com and anywhere contains 'secret' -> drop
example.com -> record
example.com -> replace('old', 'new')
example.com -> set_header('User-Agent', 'Test')
example.com/api -> fake('not here', status: 404)
example.com/v1 -> rewrite('/v2')
example.com/video -> slow(delay: 2s, speed: 50KB)""",
    "@place mitm {", r"(?<![\w.-])(on\s+time|turn_on|turn_off)\s*\(",
    '<Setter Property="{0}" Value="{ThemeResource {1}}"/>',
    # What the signature of a Windows release signs.
    "snake update\n{0}\n{1}\n{2}\n",
    "dns lookup", "dns lookup ", "exa mple.com", "\nbad site.com\napp:(name:curl):example.com\na", "app:C:\\Program Files\\App\\app.exe", "C:\\Program Files\\App\\app.exe",
    "\n**.video.example # streaming\n=example.org\nexa mple.com", "Cascadia Mono, Consolas", "ddd HH:mm",
    "%.1f s", "%.1f GB", "%.1f MB", "%.0f KB", "folder arrow", "Library/Application Support/Snake", "Library/Application Support/",
    'do shell script "{0}" with administrator privileges', "Snake on this Mac", "Change Snake on another computer", "Make a tunnel to another computer",
    "Add a device", "Pair with a computer", "Save Default settings", "Sync policies", "Office Files", "Hand the certificate to Safari", "Snake tunnels in iCloud", ", such as ", "routing is stopped",
    "Could Not Save", "Saving “{0}” was undone. Unknown tunnel “old”.", "Home Server", "Living Room PC", "Home PC", "Work (Laptop)", "Work (Pixel)",
    "settings changed meanwhile",  # looked for in an answer
    "start: {0} (not told: another switch followed)", "DNS over TLS", "DNS over HTTPS",
    "the tunnel does not lead to the internet", "this can only be done on the computer itself", "no such policy", "this is no longer kept", "there is no such copy",  # compared with an answer, or said by the stand-in
    "The core did not answer.", "no routing core", "this device does not have the key for what your devices share", "another device is the link to iCloud",  # looked up in core.txt when shown
    # What a signature must be (AppUpdater.swift).
    "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists", ' and identifier "{0}"',
    ' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "{0}"',
    # Rules in version 2: looked for, or examples to type.
    r"(->|,|(^|\s)(and|or|not))$", r"(?<![\w.-])(app|device|group)\s*\(", "app(id: 'com.android.chrome') and example.com", "app('curl') and example.com",
    # Examples of rules to type.
    "app:(id:com.android.chrome):example.com", "app:(name:curl):example.com",
}


class App:
    def __init__(self, name, sources, skip=(), plist=None):
        self.name = name
        # Info.plist key -> text: the questions the system asks for the app.
        self.plist = plist and dict(re.findall(r'INFOPLIST_KEY_(NS\w+UsageDescription) = "([^"]+)"', (ROOT / plist).read_text()))
        self.direct = {}  # key -> where: looked up by SwiftUI
        self.called = {}  # key -> where: tr("…")
        self.spoken = {}  # key -> where: phrases of App Shortcuts
        self.unmarked = []
        for folder in sources:
            for path in sorted((ROOT / folder).rglob("*")):
                if path.suffix in (".swift", ".kt", ".cs", ".js") and "obj" not in path.parts and "bin" not in path.parts:
                    self.read(path, path.name in skip)

    def read(self, path, skipped):
        language = path.suffix[1:]
        source = path.read_text(encoding="utf-8-sig")
        blocks = list(self.blocks(source)) if language == "swift" else []
        for l in literals(source, language):
            where = f"{path.relative_to(ROOT)}:{source.count(chr(10), 0, l.start) + 1}"
            before = source[max(0, l.start - 200) : l.start]
            after = source[l.end : l.end + 60].lstrip()[:1]
            line = source[source.rfind("\n", 0, l.start) + 1 : l.start]
            if CALL[language].search(before):
                self.called.setdefault(l.key, where)
            elif language == "swift" and re.search(r"phrases: \[[^\]]*$", before):
                self.spoken.setdefault(l.key, (where, l.args))
            elif language == "swift" and l.depth == 0 and (
                (SWIFT_DIRECT.search(before) and after in (",", ")", "\n", "")) or
                (SWIFT_DIRECT.search(before) and re.search(r'= [^\n]*$', before)) or
                any(a < l.start < b for a, b in blocks)
            ):
                if not SAME.fullmatch(l.key):
                    self.direct.setdefault(l.key, (where, l.args))
            elif (
                not skipped and WORDS.search(l.key) and not NOT_SHOWN.search(line)
                and l.key not in NOT_TEXTS and not re.search(r"SNAKE_|^/|^Content-|^\^|xmlns=|^\s*// ", l.key)
            ):
                self.unmarked.append(f"{where}: {l.key[:80]!r}")

    @staticmethod
    def blocks(source):
        for m in SWIFT_BLOCK.finditer(source):
            end = re.compile(r"\n {4,8}[}\]]\n").search(source, m.end())
            yield m.start(), end.start() if end else m.end()

    def keys(self):
        """Every text of the app -> where it is."""
        named = {k: w for k, (w, _) in {**self.direct, **self.spoken}.items()}
        if self.plist:
            named.update((t, "Info.plist") for t in self.plist.values())
        if self.name == "android":
            named[TILE] = "res/values/strings.xml"
        if self.name == "browser":
            named[EXTENSION] = "browser/src/manifest.json"
        return {**named, **self.called}


def apps():
    demo = {"Demo.swift", "DemoServer.swift", "DemoInterception.swift", "DemoComputers.swift", "DemoFollow.swift", "DemoExtensions.swift", "DemoBrowserPages.swift", "PairingIconData.swift", "UnixHTTP.swift"}
    yield App("mac", ["mac/Sources/Snake", "mac/Sources/SnakeKit"], skip=demo)
    yield App("ios", ["ios/App", "ios/Shared", "ios/Kit/Sources/SnakeMobile", "mac/Sources/SnakeKit"],
              skip=demo | {"SelfTest.swift", "FileCore.swift"}, plist="ios/Snake.xcodeproj/project.pbxproj")
    # The iPhone app's widget extension reads its own bundle's files.
    yield App("ios-widgets", ["ios/Widgets", "ios/WidgetViews", "ios/Shared"])
    yield App("mac-widgets", ["mac/Widgets", "ios/WidgetViews"])
    # The Focus filter's too.
    yield App("ios-focus", ["ios/Focus", "ios/Kit/Sources/SnakeFocus"])
    yield App("android", ["android/app/src/main/java"], skip={"PairingIconData.kt"})
    yield App("windows", ["windows/Snake", "windows/SnakeKit"],
              skip={"Demo.cs", "DemoServer.cs", "DemoFollow.cs", "DemoExtensions.cs", "DemoBrowserPages.cs", "DemoInterception.cs", "DemoMitmLists.cs", "PairingIconData.cs", "ProtocolIconData.cs"})
    # The extension for Chrome, Firefox and Safari.
    yield App("browser", ["browser/src"])


def core_keys():
    """The helper's texts (core.txt), one a line."""
    lines = (HERE / "core.txt").read_text(encoding="utf-8").splitlines()
    return [l for l in lines if l and not l.startswith("#")]


# --- what each app reads ---


def strings_file(pairs):
    def quote(s):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'

    return "// Written by i18n/phrases.py.\n" + "".join(f"{quote(k)} = {quote(v)};\n" for k, v in sorted(pairs.items()))


def apple_strings(key, args, text):
    """The lines of Localizable.strings for a literal SwiftUI looks up.
    A value in it is %@ or, for a whole number, %lld in the key, which
    the source alone does not tell: one line for each way."""
    if not args:
        yield key, text
        return
    if any(a.startswith("\\.$") for a in args):  # an App Intents summary: ${length}
        names = [a[3:] for a in args]
        yield fill(key, ["${%s}" % n for n in names]), fill(text, ["${%s}" % n for n in names])
        return
    key, text = key.replace("%", "%%"), text.replace("%", "%%")
    for kinds in itertools.product(["@", "lld"], repeat=len(args)):
        yield fill(key, ["%" + k for k in kinds]), fill(text, [f"%{i + 1}${k}" for i, k in enumerate(kinds)])


def fill(text, values):
    return re.sub(r"\{(\d+)\}", lambda m: values[int(m[1])], text)


def phrases_json(app, core):
    return json.dumps({"app": app, "core": core}, ensure_ascii=False, indent=0, sort_keys=True) + "\n"


APPLE_FOLDERS = {
    "mac": "mac/Support/Localization", "ios": "ios/App/Localization", "ios-widgets": "ios/Widgets/Localization",
    "mac-widgets": "mac/Widgets/Localization",
    "ios-focus": "ios/Focus/Localization",
}


def outputs(app, language, words, core):
    """path -> content of the files the app reads for one language."""
    called = {k: words[k] for k in app.called if k in words}
    if app.name in APPLE_FOLDERS:
        folder = APPLE_FOLDERS[app.name] + f"/{language}.lproj"
        system = {}
        for key, (_, args) in app.direct.items():
            if key in words:
                system.update(apple_strings(key, args, words[key]))
        yield f"{folder}/Localizable.strings", strings_file(system)
        if app.name in ("ios-widgets", "mac-widgets"):  # no tr() and no texts of the core there
            return
        yield f"{folder}/phrases.json", phrases_json(called, {} if app.name == "ios-focus" else core)
        if app.name == "ios-focus":  # nothing to say to Siri
            return
        spoken = {spoken_text(k, a): spoken_text(words[k], a) for k, (_, a) in app.spoken.items() if k in words}
        yield f"{folder}/AppShortcuts.strings", strings_file(spoken)
        if app.plist:
            yield f"{folder}/InfoPlist.strings", strings_file({n: words[t] for n, t in app.plist.items() if t in words})
    elif app.name == "android":
        res = "android/app/src/main/res"
        qualifier = {"zh-Hans": "b+zh+Hans", "zh-Hant": "b+zh+Hant"}.get(language, language)
        yield f"{res}/raw-{qualifier}/phrases.json", phrases_json(called, core)
        yield f"{res}/values-{qualifier}/strings.xml", (
            '<?xml version="1.0" encoding="utf-8"?>\n<!-- Written by i18n/phrases.py. -->\n<resources>\n'
            f'    <string name="pause_tile">{words.get(TILE, TILE)}</string>\n</resources>\n'
        )
    elif app.name == "browser":
        yield f"browser/src/phrases/{language}.json", phrases_json(called, {k: v for k, v in core.items() if BROWSER_CORE.match(k)})
        yield f"browser/src/_locales/{BROWSER_LOCALES[language]}/messages.json", messages(words.get(EXTENSION, EXTENSION))
    else:
        yield f"windows/SnakeKit/Phrases/{language}.json", phrases_json(called, core)


def messages(description):
    """The browser's own file of texts, for the manifest."""
    return json.dumps({"description": {"message": description}}, ensure_ascii=False, indent=2) + "\n"


def spoken_text(key, args):
    """An App Shortcut's phrase the way AppShortcuts.strings writes it: ${applicationName}, ${length}."""
    return fill(key, ["${%s}" % re.sub(r"^\\?\.\$?", "", a) for a in args])


# --- checks ---

# The Quick Settings tile on Android.
TILE = "Pause Snake"
# What the browsers' stores and settings say about the extension.
EXTENSION = "Shows how the site you are on goes through Snake, and adds it to a policy."
BROWSER_LOCALES = {"en": "en", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "ja": "ja", "ko": "ko"}
# Of the helper's texts it shows the ways (daemon/way.go) and the answers of
# daemon/browser.go: a popup should not read the thousand others.
BROWSER_CORE = re.compile(r"(?:Off|Paused|Blocked|Not tunnelled|Connect(?:ed|ing) \w+)\b|\{0\}(?:;| and) .*straight|router “|tunnel “|no tunnel |this |these |a pause ")
# Apple refuses an iPhone app whose Shortcuts texts name one of its
# products (see ios/scripts/check-intents.sh).
APPLE = re.compile(
    r"iphones?|ipads?|ipods?|ipados|\bios\b|\bmacs?\b|macos|macbooks?|imacs?|apple|siri|airpods?|homepods?|watchos"
    "|\u82f9\u679c|\u860b\u679c|\u30a2\u30c3\u30d7\u30eb|\uc560\ud50c|\uc544\uc774\ud3f0|\uc544\uc774\ud328\ub4dc|\uc2dc\ub9ac",
    re.I,
)


def problems_of(key, text):
    if sorted(set(re.findall(r"\{\d+\}", key))) != sorted(set(re.findall(r"\{\d+\}", text))):
        yield "has other values in it than the English text"
    if not text.strip():
        yield "is empty"
    if re.match(r"\n*", key)[0] != re.match(r"\n*", text)[0]:
        yield "starts with other line breaks than the English text"


def checked(language, words, core, found, core_list):
    """What is wrong with one language file."""
    used = {k: w for app in found for k, w in app.keys().items()}
    for name, texts in (("app", words), ("core", core)):
        for key, text in texts.items():
            if key not in (used if name == "app" else core_list):
                yield f"no code has this text any more, remove it: {key!r}"
            for problem in problems_of(key, text):
                yield f"the translation {problem}: {key!r}"
    if len(words.get(TILE, "")) > 18:
        yield f"longer than the 18 characters a tile's name may have: {words[TILE]!r}"
    # The apps find the protocol a tunnel uses by these words in its state.
    over, connected = words.get(" over {0}"), words.get("Connected over {0}")
    if over and connected and over not in connected:
        yield f"{over!r} (\" over {{0}}\") has to be a part of {connected!r} (\"Connected over {{0}}\")"
    for app in found:
        for key, where in app.keys().items():
            if (app.name == "ios-focus" or app.name == "ios" and "Intents.swift" in where) and APPLE.search(words.get(key, "")):
                yield f"names an Apple product in a Shortcuts text, which Apple refuses: {words[key]!r}"
        for key, (_, args) in app.spoken.items():
            if key in words and "applicationName" not in spoken_text(words[key], args):
                yield f"a Shortcuts phrase needs the app's name: {words[key]!r}"


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode not in ("", "--check", "--missing"):
        sys.exit(__doc__)
    found, core_list = list(apps()), core_keys()
    wrong = [f"{u}: is it shown? Mark it for the translations (i18n/README.md)" for app in found for u in app.unmarked]
    files = {}
    for app in found:
        if app.name in APPLE_FOLDERS:
            # English too: without its folder a system set to English and
            # then Japanese would pick Japanese.
            for path, content in outputs(app, "en", {}, {}):
                if path.endswith(("Localizable.strings", "phrases.json")):
                    files[path] = content
    files["browser/src/_locales/en/messages.json"] = messages(EXTENSION)
    for language in LANGUAGES:
        path = HERE / f"{language}.json"
        file = json.loads(path.read_text(encoding="utf-8"))
        words, core = file["app"], file["core"]
        missing = [(k, w) for app in found for k, w in app.keys().items() if k not in words]
        missing += [(k, "i18n/core.txt") for k in core_list if k not in core]
        if mode == "--missing":
            print(f"{language}: {len(dict(missing))} without a translation")
            for key, where in dict(missing).items():
                print(f"  {where}: {key!r}")
            continue
        wrong += [f"{path.name}: no translation of {k!r} ({w})" for k, w in dict(missing).items()]
        wrong += [f"{path.name}: {p}" for p in checked(language, words, core, found, core_list)]
        for app in found:
            files.update(outputs(app, language, words, core))
    if mode == "--missing":
        return
    for name, content in files.items():
        path = ROOT / name
        if mode == "--check":
            if not path.exists() or path.read_text(encoding="utf-8") != content:
                wrong.append(f"{name}: out of date, run python3 i18n/phrases.py")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8", newline="\n")
    print("\n".join(dict.fromkeys(wrong)))
    if wrong and mode == "--check":
        sys.exit(1)
    print(f"{len({k for app in found for k in app.keys()})} texts of the apps and {len(core_list)} of the core, {len(LANGUAGES)} languages")


if __name__ == "__main__":
    main()
