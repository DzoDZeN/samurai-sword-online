#!/usr/bin/env python3
"""Publishes the client build as a GitHub Release (used by the in-game updater).

The updater checks GitHub /releases/latest and downloads the asset named
"SamuraiSwordOnline.exe". This script creates (or updates) release v<version>
from project.godot and uploads the client artifacts.

Usage:
    python tools/publish_release.py --notes "Что нового"
    python tools/publish_release.py --notes-file release-notes.txt
    python tools/publish_release.py --notes "..." --repo owner/name
    python tools/publish_release.py --dry-run

Token: env GITHUB_TOKEN / GH_TOKEN, otherwise `git credential fill` for
github.com. The token is never printed.

Exit code: 0 on success, 1 on error.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_REPO = "DzoDZeN/samurai-sword-online"
API = "https://api.github.com"
EXE_ASSET = "SamuraiSwordOnline.exe"
ZIP_ASSET = "SamuraiSwordOnline-windows-x64.zip"
EXE_PATH = ROOT / "export" / "client" / EXE_ASSET
ZIP_PATH = ROOT / "export" / "client" / ZIP_ASSET
USER_AGENT = "samurai-sword-release-publisher"


def out(text: str = "") -> None:
    try:
        print(text, flush=True)
    except UnicodeEncodeError:
        enc = sys.stdout.encoding or "ascii"
        print(text.encode(enc, errors="replace").decode(enc, errors="replace"), flush=True)


def usage() -> str:
    return __doc__ or ""


def parse(argv: list[str]) -> dict:
    opts = {
        "notes": "",
        "notes_file": "",
        "repo": DEFAULT_REPO,
        "tag": "",
        "target": "",
        "name": "",
        "dry_run": False,
    }
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("-h", "--help"):
            out(usage())
            raise SystemExit(0)
        if arg == "--dry-run":
            opts["dry_run"] = True
            i += 1
            continue
        if arg.startswith("--") and "=" in arg:
            key, value = arg[2:].split("=", 1)
            i += 1
        elif arg.startswith("--") and arg[2:] in ("notes", "notes-file", "repo", "tag", "target", "name"):
            if i + 1 >= len(argv):
                raise SystemExit(f"Missing value for {arg}\n\n{usage()}")
            key, value = arg[2:], argv[i + 1]
            i += 2
        else:
            raise SystemExit(f"Unknown argument: {arg}\n\n{usage()}")
        if key == "notes":
            opts["notes"] = value
        elif key == "notes-file":
            opts["notes_file"] = value
        elif key == "repo":
            opts["repo"] = value
        elif key == "tag":
            opts["tag"] = value
        elif key == "target":
            opts["target"] = value
        elif key == "name":
            opts["name"] = value
        else:
            raise SystemExit(f"Unknown argument: --{key}\n\n{usage()}")
    return opts


def read_version() -> str:
    text = (ROOT / "project.godot").read_text(encoding="utf-8")
    m = re.search(r'^config/version\s*=\s*"([^"]+)"', text, re.M)
    if not m:
        raise SystemExit("Не найдена версия application/config/version в project.godot")
    return m.group(1).strip()


def read_notes(opts: dict, version: str) -> str:
    if opts["notes_file"]:
        return Path(opts["notes_file"]).read_text(encoding="utf-8").strip()
    if opts["notes"]:
        return opts["notes"].strip()
    return f"Samurai Sword Online {version}. Обновление внутри игры."


def get_token() -> str:
    for key in ("GITHUB_TOKEN", "GH_TOKEN"):
        value = os.environ.get(key, "").strip()
        if value:
            return value
    proc = subprocess.run(
        ["git", "credential", "fill"],
        input="protocol=https\nhost=github.com\n\n",
        capture_output=True,
        text=True,
        cwd=str(ROOT),
        timeout=30,
    )
    if proc.returncode == 0:
        for line in proc.stdout.splitlines():
            if line.startswith("password="):
                token = line.split("=", 1)[1].strip()
                if token:
                    return token
    raise SystemExit("Не найден GitHub-токен (env GITHUB_TOKEN или git credential).")


def api_request(token: str, method: str, url: str, payload: dict | None = None) -> tuple[int, dict]:
    data = None
    headers = {
        "Authorization": "Bearer " + token,
        "Accept": "application/vnd.github+json",
        "User-Agent": USER_AGENT,
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            body = json.loads(raw.decode("utf-8")) if raw else {}
            return resp.status, body
    except urllib.error.HTTPError as err:
        raw = err.read()
        try:
            body = json.loads(raw.decode("utf-8")) if raw else {}
        except Exception:
            body = {"message": raw.decode("utf-8", errors="replace")[:500]}
        return err.code, body


def upload_asset(token: str, upload_url: str, path: Path, name: str) -> dict:
    size = path.stat().st_size
    out(f"  Загрузка {name} ({size / 1048576.0:.1f} МБ)...")
    base = upload_url.split("{", 1)[0]
    url = base + "?name=" + urllib.parse.quote(name)
    headers = {
        "Authorization": "Bearer " + token,
        "Accept": "application/vnd.github+json",
        "User-Agent": USER_AGENT,
        "Content-Type": "application/octet-stream",
        "Content-Length": str(size),
    }
    with path.open("rb") as fh:
        req = urllib.request.Request(url, data=fh, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=900) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as err:
            raw = err.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"GitHub отклонил загрузку {name} ({err.code}): {raw[:500]}") from err


def main(argv: list[str]) -> int:
    opts = parse(argv)
    version = read_version()
    tag = opts["tag"] or f"v{version}"
    name = opts["name"] or f"Samurai Sword Online {version}"
    notes = read_notes(opts, version)
    repo = opts["repo"]
    target = opts["target"]

    assets: list[tuple[Path, str]] = []
    if not EXE_PATH.exists():
        raise SystemExit(f"Не найден клиентский exe: {EXE_PATH}\nСначала выполните экспорт Windows Client.")
    assets.append((EXE_PATH, EXE_ASSET))
    if ZIP_PATH.exists():
        assets.append((ZIP_PATH, ZIP_ASSET))
    else:
        out(f"[WARN] Нет {ZIP_PATH} — релиз будет только с exe.")

    out(f"Релиз: {tag} ({name})")
    out(f"Репозиторий: {repo}")
    out(f"Ассеты: {', '.join(a[1] for a in assets)}")
    if opts["dry_run"]:
        out("DRY RUN: публикация не выполнялась.")
        return 0

    token = get_token()
    status, body = api_request(token, "GET", f"{API}/repos/{repo}/releases/tags/{urllib.parse.quote(tag)}")
    if status == 200:
        release_id = body.get("id")
        out(f"Найден релиз {tag} (id={release_id}), обновляю описание...")
        patch: dict = {"name": name, "body": notes, "draft": False, "prerelease": False}
        if target:
            patch["target_commitish"] = target
        status, body = api_request(token, "PATCH", f"{API}/repos/{repo}/releases/{release_id}", patch)
        if status != 200:
            raise SystemExit(f"Не удалось обновить релиз: HTTP {status} {body.get('message', '')}")
    elif status == 404:
        payload = {
            "tag_name": tag,
            "name": name,
            "body": notes,
            "draft": False,
            "prerelease": False,
        }
        if target:
            payload["target_commitish"] = target
        out(f"Создаю релиз {tag}...")
        status, body = api_request(token, "POST", f"{API}/repos/{repo}/releases", payload)
        if status != 201:
            raise SystemExit(f"Не удалось создать релиз: HTTP {status} {body.get('message', '')}")
    else:
        raise SystemExit(f"Ошибка запроса релиза: HTTP {status} {body.get('message', '')}")

    release_id = body.get("id")
    upload_url = str(body.get("upload_url", ""))
    if not release_id or not upload_url:
        raise SystemExit("GitHub не вернул id/upload_url релиза.")
    existing = {str(a.get("name", "")): a for a in body.get("assets", []) if isinstance(a, dict)}
    for path, asset_name in assets:
        old = existing.get(asset_name)
        if old is not None:
            out(f"  Удаляю старый ассет {asset_name} (id={old.get('id')})...")
            st, _ = api_request(token, "DELETE", f"{API}/repos/{repo}/releases/assets/{old.get('id')}")
            if st not in (204, 404):
                raise SystemExit(f"Не удалось удалить старый ассет {asset_name}: HTTP {st}")
        upload_asset(token, upload_url, path, asset_name)

    status, final = api_request(token, "GET", f"{API}/repos/{repo}/releases/tags/{urllib.parse.quote(tag)}")
    if status == 200:
        out(f"Готово: {final.get('html_url', '')}")
        for a in final.get("assets", []):
            out(f"  - {a.get('name')} ({a.get('size')} байт)")
    else:
        out(f"Релиз {tag} опубликован (не удалось перечитать его: HTTP {status}).")
    out("Проверка автообновления: GET /repos/%s/releases/latest → %s" % (repo, tag))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv[1:]))
    except RuntimeError as exc:
        out(f"[ERROR] {exc}")
        raise SystemExit(1)
