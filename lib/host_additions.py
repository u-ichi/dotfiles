"""dotfiles の管理部分と、他のツールが先頭・末尾に追記した部分を分ける。"""
import difflib
import hashlib
import os
from pathlib import Path
import re
import sys


DOCKER = re.compile(
    rb"\A# The following lines were added by Docker Desktop to add commands to your PATH\.\n"
    rb'export PATH="\$PATH:[^"\n]+/\.docker/bin"\n'
    rb"# End of Docker Desktop section\.\n\n?"
)
MARKERS = {
    ".zshenv": (b"agent-host: local-bin PATH", b"agent-host: T3 Code telemetry"),
    ".zprofile": (b"Codex installer",),
}
GIT_LOCAL = re.compile(
    rb'(?m)(?:^\[credential "https://(?:gist\.)?github\.com"\]\n(?:[ \t]+helper[ \t]*=[^\n]*\n)+'
    rb'|^\[author\]\n(?:[ \t]+(?:email|name)[ \t]*=[^\n]*\n)+)+\Z'
)


def parts(dest):
    path = Path(dest)
    data = path.read_bytes()
    head = tail = b""
    name = os.path.relpath(path, Path.home())
    if name in (".zprofile", ".bash_profile", ".config/fish/config.fish"):
        match = DOCKER.match(data)
        if match:
            head, data = match.group(), data[match.end():]
    if name == ".gitconfig":
        match = GIT_LOCAL.search(data)
        if match:
            data, tail = data[:match.start()], match.group()
    remaining = list(MARKERS.get(name, ()))
    while remaining:
        marker = next((m for m in remaining if data.endswith(b"# <<< " + m + b" <<<\n")), None)
        if not marker:
            break
        remaining.remove(marker)
        begin = b"# >>> " + marker + b" >>>\n"
        end = b"# <<< " + marker + b" <<<\n"
        if data.count(begin) != 1 or data.count(end) != 1:
            break
        before, _, after = data.partition(begin)
        if before and not before.endswith(b"\n"):
            break
        data, tail = before, begin + after + tail
    return head, data, tail


def managed_hash(dest, sha256_file):
    if os.path.relpath(dest, Path.home()) in (
        ".gitconfig", ".zshenv", ".zprofile", ".bash_profile", ".config/fish/config.fish"
    ):
        return hashlib.sha256(parts(dest)[1]).hexdigest()
    return sha256_file(dest)


if __name__ == "__main__":
    action, src, dest = sys.argv[1:]
    head, body, tail = parts(dest)
    if action == "render":
        source = Path(src).read_bytes()
        if tail and source and not source.endswith(b"\n"):
            sys.exit("追記を残すには管理ファイルの末尾に改行が必要です")
        sys.stdout.buffer.write(head + source + tail)
    elif action in ("diff", "pull"):
        source = Path(src)
        if action == "pull" and not body and (head or tail):
            sys.exit("実機に追記しかないため逆同期しません")
        original = source.read_bytes() if source.exists() else b""
        if original != body:
            sys.stdout.buffer.writelines(difflib.diff_bytes(
                difflib.unified_diff, original.splitlines(True), body.splitlines(True),
                os.fsencode(src), os.fsencode(dest)))
            if action == "pull":
                source.write_bytes(body)
