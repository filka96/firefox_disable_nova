#!/usr/bin/env python3
import argparse
import os
from pathlib import Path
import shutil
import sys


AUTOCONFIG = (
    'pref("general.config.filename", "mozilla.cfg");\n'
    'pref("general.config.obscure_value", 0);\n'
)
CONFIG = '// Firefox AutoConfig\nlockPref("browser.nova.enabled", false);\n'


def resources_dir(path, platform):
    path = Path(path).expanduser()
    if platform == "darwin" and path.suffix.lower() == ".app":
        path = path / "Contents" / "Resources"
    return path.resolve()


def is_firefox(path, platform):
    if platform == "darwin":
        executable = path.parent / "MacOS" / "firefox"
    elif platform == "win32":
        executable = path / "firefox.exe"
    else:
        executable = path / "firefox"
    return executable.is_file() and (path / "omni.ja").is_file()


def find_firefox(platform):
    if platform == "win32":
        candidates = [
            Path(os.environ[var]) / "Mozilla Firefox"
            for var in ("PROGRAMFILES", "PROGRAMFILES(X86)", "LOCALAPPDATA")
            if os.environ.get(var)
        ]
    elif platform == "darwin":
        candidates = [Path("/Applications/Firefox.app"), Path.home() / "Applications/Firefox.app"]
    elif platform.startswith("linux"):
        candidates = [
            Path("/usr/lib/firefox"), Path("/usr/lib64/firefox"),
            Path("/usr/local/lib/firefox"), Path("/opt/firefox"),
        ]
        executable = shutil.which("firefox")
        if executable:
            candidates.append(Path(executable).resolve().parent)
    else:
        raise ValueError("Неподдерживаемая ОС: " + platform)

    found = []
    for candidate in candidates:
        path = resources_dir(candidate, platform)
        if path not in found and is_firefox(path, platform):
            found.append(path)
    return found


def install(path):
    files = (
        (path / "mozilla.cfg", CONFIG),
        (path / "defaults" / "pref" / "autoconfig.js", AUTOCONFIG),
    )
    for target, content in files:
        if target.is_symlink() or (target.exists() and target.read_text(encoding="utf-8") != content):
            raise ValueError(f"Файл уже существует и не будет перезаписан: {target}")

    created = []
    try:
        for target, content in files:
            if target.exists():
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("x", encoding="utf-8", newline="\n") as output:
                created.append(target)
                output.write(content)
    except OSError:
        for target in reversed(created):
            target.unlink(missing_ok=True)
        raise


def main():
    parser = argparse.ArgumentParser(description="Отключить Nova через Firefox AutoConfig.")
    parser.add_argument("--firefox-dir", help="Каталог установки Firefox или Firefox.app на macOS")
    args = parser.parse_args()
    try:
        if sys.platform not in ("win32", "darwin") and not sys.platform.startswith("linux"):
            raise ValueError("Неподдерживаемая ОС: " + sys.platform)
        if args.firefox_dir:
            path = resources_dir(args.firefox_dir, sys.platform)
            if not is_firefox(path, sys.platform):
                raise ValueError(f"Каталог Firefox не найден или неполон: {path}")
        else:
            found = find_firefox(sys.platform)
            if not found:
                raise ValueError("Firefox не найден. Укажите каталог с помощью --firefox-dir.")
            if len(found) > 1:
                raise ValueError("Найдено несколько установок Firefox. Укажите --firefox-dir:\n" +
                                 "\n".join(map(str, found)))
            path = found[0]
        install(path)
    except (OSError, UnicodeError, ValueError) as error:
        print(f"Ошибка: {error}", file=sys.stderr)
        return 1
    print(f"AutoConfig установлен в {path}. Перезапустите Firefox.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
