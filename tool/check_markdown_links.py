#!/usr/bin/env python3
"""Check that every relative link in the repo's Markdown files resolves.

It checks inline links, images, reference definitions and HTML href/src
attributes. Web links (http, https, mailto) are skipped. A `#heading`
anchor into a Markdown file must match a heading in that file.

Usage: python3 tool/check_markdown_links.py [repo-root]
Exit code 1 means at least one link is broken.
"""

import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote

INLINE = re.compile(r"!?\[(?:[^\[\]]|\[[^\]]*\])*\]\(\s*<?([^)\s>]+)>?(?:\s+[\"'][^)]*[\"'])?\s*\)")
REFDEF = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*<?(\S+?)>?(?:\s+.*)?$", re.M)
HTML = re.compile(r"""(?:href|src)\s*=\s*["']([^"']+)["']""")
FENCE = re.compile(r"^\s*(```|~~~)")
SKIP = re.compile(r"^(?:[a-z][a-z0-9+.-]*:|//)", re.I)


def markdown_files(root):
    out = subprocess.run(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.md"],
        cwd=root, capture_output=True, text=True, check=True,
    ).stdout
    return [root / p for p in sorted(set(out.splitlines())) if (root / p).is_file()]


def strip_code(text, keep_inline=False):
    lines, fenced = [], False
    for line in text.splitlines():
        if FENCE.match(line):
            fenced = not fenced
            lines.append("")
            continue
        if fenced:
            lines.append("")
        else:
            lines.append(line if keep_inline else re.sub(r"`[^`]*`", "", line))
    return "\n".join(lines)


def slug(heading):
    s = re.sub(r"<[^>]+>", "", heading).strip().lower()
    s = re.sub(r"[^\w\- ]", "", s)
    return s.replace(" ", "-")


_anchor_cache = {}


def anchors(path):
    if path not in _anchor_cache:
        found, seen = set(), {}
        text = path.read_text(encoding="utf-8", errors="replace")
        for line in strip_code(text, keep_inline=True).splitlines():
            m = re.match(r"^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$", line)
            if not m:
                continue
            heading = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", m.group(1))
            heading = heading.replace("`", "")
            base = slug(heading)
            n = seen.get(base, 0)
            seen[base] = n + 1
            found.add(base if n == 0 else f"{base}-{n}")
        for m in re.finditer(r"""<a\s+(?:name|id)=["']([^"']+)["']""", text):
            found.add(m.group(1))
        _anchor_cache[path] = found
    return _anchor_cache[path]


def check(root):
    broken, total = [], 0
    for md in sorted(markdown_files(root)):
        text = strip_code(md.read_text(encoding="utf-8", errors="replace"))
        targets = INLINE.findall(text) + REFDEF.findall(text) + HTML.findall(text)
        for target in targets:
            if SKIP.match(target):
                continue
            total += 1
            path_part, _, frag = target.partition("#")
            dest = md if not path_part else (md.parent / unquote(path_part)).resolve()
            rel = md.relative_to(root)
            if not dest.exists():
                broken.append(f"{rel}: missing {target}")
            elif frag and dest.suffix == ".md" and unquote(frag).lower() not in anchors(dest):
                broken.append(f"{rel}: no heading #{frag} in {target}")
    return total, broken


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    total, broken = check(root)
    for line in broken:
        print(line)
    print(f"Checked {total} relative links in {len(markdown_files(root))} Markdown files: {len(broken)} broken.")
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
