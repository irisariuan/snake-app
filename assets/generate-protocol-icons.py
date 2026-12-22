#!/usr/bin/env python3
"""Copies the snakey protocol icons (assets/protocols/*.svg) into each app.

The SVG files are the source: they are drawn by hand and are not changed
here. Each app gets the same path data in the form its platform reads:

  Mac and iPhone  mac/Sources/SnakeKit/ProtocolIconData.swift
  Android         android/app/src/main/res/drawable/ic_protocol_*.xml
                  (VectorDrawable: pathData is SVG path data)
  Windows         windows/SnakeKit/ProtocolIconData.cs
                  (XAML path markup; F0 is the even-odd rule)

The fill colour of the files is left out on purpose: every app paints
the icons in the colour of the text beside them, so they follow light
and dark mode.

    python3 assets/generate-protocol-icons.py           # write the files
    python3 assets/generate-protocol-icons.py --check   # fail if they are stale
"""
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SVG = "{http://www.w3.org/2000/svg}"
# File name -> (Swift case, Kotlin/C# member). Viper and Boa are named
# quic and ws in the tunnel settings.
PROTOCOLS = [
    ("mamba", "mamba", "Mamba"),
    ("krait", "krait", "Krait"),
    ("cobra", "cobra", "Cobra"),
    ("viper", "quic", "Viper"),
    ("boa", "ws", "Boa"),
]
HEADER = "Made by assets/generate-protocol-icons.py from assets/protocols/{}.svg. Do not edit."


def read(name):
    path = ROOT / "assets" / "protocols" / f"{name}.svg"
    root = ET.parse(path).getroot()
    if root.get("viewBox") != "0 0 32 32":
        sys.exit(f"{path}: the apps expect viewBox 0 0 32 32, found {root.get('viewBox')}")
    paths = root.findall(f"{SVG}path")
    if len(paths) != 1:
        sys.exit(f"{path}: the apps expect one <path>, found {len(paths)}")
    p = paths[0]
    if p.get("fill-rule") != "evenodd":
        sys.exit(f"{path}: the apps fill with the even-odd rule, the file says {p.get('fill-rule')}")
    data = " ".join(p.get("d").split())
    if not re.fullmatch(r"[MLHVCQZmlhvcqz0-9.,\- ]+", data):
        sys.exit(f"{path}: path data uses a command the Swift reader does not know (it knows M L H V C Q Z)")
    return data


def outputs():
    data = {name: read(name) for name, _, _ in PROTOCOLS}
    out = {}

    swift = ["// " + HEADER.format("*"), "", "extension SnakeyProtocol {",
             "    /// The protocol's icon: SVG path data in a 32 x 32 box, filled with",
             "    /// the even-odd rule. ProtocolIcon reads it.",
             "    public var iconPath: String {", "        switch self {"]
    for name, case, _ in PROTOCOLS:
        swift.append(f'        case .{case}: "{data[name]}"')
    swift += ["        }", "    }", "}", ""]
    out["mac/Sources/SnakeKit/ProtocolIconData.swift"] = "\n".join(swift)

    for name, _, _ in PROTOCOLS:
        out[f"android/app/src/main/res/drawable/ic_protocol_{name}.xml"] = "\n".join([
            "<?xml version=\"1.0\" encoding=\"utf-8\"?>",
            f"<!-- {HEADER.format(name)} -->",
            "<!-- Black here; Icon() tints it with the colour of the text beside it. -->",
            "<vector xmlns:android=\"http://schemas.android.com/apk/res/android\"",
            "    android:width=\"24dp\"",
            "    android:height=\"24dp\"",
            "    android:viewportWidth=\"32\"",
            "    android:viewportHeight=\"32\">",
            "    <path",
            "        android:fillColor=\"#FF000000\"",
            "        android:fillType=\"evenOdd\"",
            f"        android:pathData=\"{data[name]}\" />",
            "</vector>",
            "",
        ])

    cs = ["// " + HEADER.format("*"), "", "namespace SnakeKit;", "",
          "public static class ProtocolIconData", "{",
          "    /// The protocol's icon as XAML path markup in a 32 x 32 box (F0: even-odd fill).",
          "    public static string IconPath(this SnakeyProtocol p) => p switch", "    {"]
    for name, _, member in PROTOCOLS:
        cs.append(f'        SnakeyProtocol.{member} => "F0 {data[name]}",')
    cs += ["        _ => \"\",", "    };", "}", ""]
    out["windows/SnakeKit/ProtocolIconData.cs"] = "\n".join(cs)
    return out


def main():
    check = "--check" in sys.argv
    stale = []
    for rel, text in outputs().items():
        path = ROOT / rel
        if check:
            if not path.exists() or path.read_text() != text:
                stale.append(rel)
        else:
            path.write_text(text)
            print("wrote", rel)
    if stale:
        sys.exit("out of date with assets/protocols (run python3 assets/generate-protocol-icons.py): " + ", ".join(stale))
    if check:
        print("protocol icons in the apps match assets/protocols")


if __name__ == "__main__":
    main()
