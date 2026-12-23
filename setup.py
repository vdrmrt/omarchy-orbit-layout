"""Install Orbit into the current user's Omarchy session."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

src = Path(__file__).resolve().parent
home = Path.home()
config = home / ".config"
state = Path(os.getenv("XDG_STATE_HOME") or home / ".local/state") / "omarchy"
plugin_id = "io.github.vdrmrt.orbit"
legacy_id = "vdrmrt.workspaces"
plugin = config / "omarchy/plugins" / plugin_id
previous_plugin = plugin.with_name(legacy_id)
main = config / "hypr/hyprland.lua"
bindings = config / "hypr/bindings.lua"
shell = config / "omarchy/shell.json"
payload = ["manifest.json", "hypr/layout.lua", "hypr/bindings.lua", "hypr/orbit.sh", "Workspaces.qml"]
toggle = 'require("default.hypr.toggles")\n'
base = f'os.getenv("HOME") .. "/.config/omarchy/plugins/{plugin_id}/hypr/'
old_base = base.replace(plugin_id, legacy_id)
old_layout = f'local applyOrbitAspect = dofile({old_base}layout.lua")\n{toggle}applyOrbitAspect()\n'
old_keys = f'dofile({old_base}bindings.lua")\n'

# The manager can remove its checkout without calling uninstall.sh.
layout = (f'local orbitLoader = loadfile({base}layout.lua"); local applyOrbitAspect = orbitLoader and orbitLoader()\n'
          f'{toggle}if applyOrbitAspect then applyOrbitAspect() end\n')
keys = f'do local orbitKeys = loadfile({base}bindings.lua"); if orbitKeys then orbitKeys() end end\n'


def run(*args):
    return subprocess.check_output(args, text=True, timeout=60).strip()


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def legacy(text, start, count, checksum, replacement):
    # Only migrate exact known blocks. Never swallow unrelated personal bindings.
    if start not in text:
        return text
    pos = text.index(start)
    old = ''.join(text[pos:].splitlines(True)[:count])
    check(hashlib.sha256(old.encode()).hexdigest() == checksum,
          "Unrecognized legacy Orbit customization, refusing to overwrite it")
    return text[:pos] + replacement + text[pos + len(old):]


# Keep line numbers stable while ignoring Lua comments and long strings.
# Quoted text must be skipped by the scanner so "--" inside a string is safe.
lua_tokens = re.compile(
    r"""(?P<quoted>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')"""
    r"""|(?:--)?\[(?P<eq>=*)\[.*?\](?P=eq)\]|--[^\n]*""", re.S)
toggle_statement = re.compile(r"""require\s*\(\s*(['"])default\.hypr\.toggles\1\s*\)\s*;?""")


def active_lines(text):
    def mask(match):
        if match.group('quoted'):
            return match.group()
        return re.sub(r'[^\n]', ' ', match.group())
    return [line.strip() for line in lua_tokens.sub(mask, text).split('\n')]


def loaders(text, remove):
    lines = text.split('\n')
    code = active_lines(text)
    matches = [i for i, line in enumerate(code) if toggle_statement.fullmatch(line)]
    check(len(matches) == 1 and 'require("hypr.orbit")' not in code,
          'Expected one active Omarchy toggle statement and no legacy Orbit import')
    index = matches[0]
    start, _, end = layout.splitlines()
    managed = (0 < index < len(code)-1 and code[index-1] == start and code[index+1] == end)
    before, _, after = old_layout.splitlines()
    if not remove and 0 < index < len(code)-1 and code[index-1] == before and code[index+1] == after:
        lines[index-1:index+2] = [start, lines[index], end]
    elif remove:
        check(managed, 'No managed Orbit installation found')
        lines[index-1:index+2] = [lines[index]]
    elif not managed:
        check(not any('applyOrbitAspect' in line for line in code), 'Edited Orbit loader')
        lines[index:index+1] = [start, lines[index], end]
    return '\n'.join(lines)


def key_loader(text, remove):
    lines = text.split('\n')
    code = active_lines(text)
    matches = [i for i, line in enumerate(code) if line in (keys.strip(), old_keys.strip())]
    check(len(matches) <= 1, 'Duplicate Orbit bindings')
    if matches and code[matches[0]] == old_keys.strip():
        check(not remove, 'Install the new version before removing a legacy installation')
        lines[matches[0]] = keys.strip()
        return '\n'.join(lines)
    if remove:
        check(matches, 'No managed Orbit bindings found')
        del lines[matches[0]]
        return '\n'.join(lines)
    if not matches:
        check(not any(token in line for line in code for token in ('orbit.sh', 'orbit-swap', legacy_id, plugin_id)),
              'Unexpected Orbit bindings')
        return text.rstrip('\n') + '\n\n' + keys
    return text


def plan(remove):
    a, b, s = (p.read_text() for p in (main, bindings, shell))
    changes = {}
    if remove:
        for path in (state / 'workspace-layouts').glob('*.lua'):
            if 'lua:orbit' in path.read_text():
                check(path.stem.isdigit() and path.read_text().strip() ==
                      f'o.workspace_mode({{ workspace = "{path.stem}", mode = "lua:orbit" }})',
                      f'Custom workspace rule in {path}, review manually')
                changes[path] = None
    else:
        a = legacy(a, '-- Register Orbit before saved workspace layouts', 22,
                   '9545dfc61758b464b4052e4febdccf6ab6832e476aadbf5ff8b1761c648236e3', toggle)
        b = legacy(b, 'o.bind("SUPER + CTRL + SHIFT + BACKSPACE", "Cycle single-window aspect ratio"', 17,
                   '6b952afb7cb73fa691712c141cf2dd416049bbb68d20c393b04a43abec01c5b8', '')
    a = loaders(a, remove)
    b = key_loader(b, remove)

    stock = 'omarchy.workspaces'
    new = stock if remove else plugin_id
    ids = [w.get('id') for group in json.loads(s)['bar']['layout'].values()
           if isinstance(group, list) for w in group if isinstance(w, dict)]
    widgets = [name for name in ids if name in (stock, plugin_id, legacy_id)]
    check(len(widgets) == 1, 'Expected one workspace widget in shell.json')
    old = widgets[0]
    if old != new:
        pattern = r'("id"\s*:\s*")' + re.escape(old) + '"'
        check(len(re.findall(pattern, s)) == 1, 'Ambiguous widget ID')
        s = re.sub(pattern, lambda m: m[1] + new + '"', s)
    if plugin.exists() and any(p.is_file() for p in plugin.rglob("*")):
        manifest = json.loads((plugin / 'manifest.json').read_text())
        check(manifest['id'] == plugin_id and manifest['name'] in ('My Workspaces', 'Orbit Workspaces'),
              'Unrecognized workspace plugin')
    # The plugin manager owns its checkout, including any uncommitted edits.
    files = {}
    if src != plugin:
        check(not (plugin / '.git').exists(), f'Run setup from the installed checkout at {plugin}')
        files = {plugin / name: None if remove else (src / name).read_bytes() for name in payload}
    configs = {main: a.encode(), bindings: b.encode(), shell: s.encode()}
    changes.update(configs if remove else files)
    changes.update(files if remove else configs)
    if not remove and old == legacy_id and previous_plugin.exists():
        previous = [previous_plugin / name for name in payload]
        digest = hashlib.sha256(b''.join(p.read_bytes() for p in previous)).hexdigest()
        check(not (previous_plugin / '.git').exists() and
              digest == '28f46733735e633aebfc7c2392f4864fe310f21ba9ae991123837ec322e7be50',
              'Legacy Orbit files differ from 0.1.0. Back up your changes and move the old plugin first.')
        changes.update(dict.fromkeys(previous))
    for p in changes:
        check(not p.is_symlink() and p.resolve() == p, f'Refusing to replace linked path {p}')
    return {p: data for p, data in changes.items() if (p.read_bytes() if p.exists() else None) != data}


def write(path, data, mode):
    if data is None:
        path.unlink(missing_ok=True)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
    tmp = Path(f.name)
    tmp.chmod(mode)
    tmp.replace(path)


def clean_empty_dirs(directory):
    for path in (directory / "hypr", directory):
        if path.is_dir() and not any(path.iterdir()):
            path.rmdir()


stock_widget = Path('/usr/share/omarchy/shell/plugins/bar/widgets/Workspaces.qml')


def check_compatibility():
    # Orbit overrides these methods and shares its cache with the base widget.
    check(stock_widget.is_file(), f'Missing Omarchy workspace widget: {stock_widget}')
    # Check declarations rather than literal spelling or references in comments.
    tokens = re.compile(r"""("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|//[^\n]*|/\*.*?\*/""", re.S)
    code = tokens.sub(lambda m: m.group(1) or ' ', stock_widget.read_text())
    functions = set(re.findall(r'\bfunction\s+(\w+)\s*\(', code))
    properties = set(re.findall(r'\bproperty\s+\w+\s+(\w+)\b', code))
    required = {'activeWorkspaceId', 'readMode', 'showActiveMode', 'modeGlyph', 'cycleLayout'}
    fields = {'modeCache', 'modeGeneration', 'modeProcWorkspace', 'modeProcGeneration',
              'modeStale', 'monitor', 'monitorName', 'activeMode'}
    missing = (required - functions) | (fields - properties)
    if not re.search(r"""\btarget\s*:\s*["']omarchy\.workspaces["']""", code):
        missing.add('omarchy.workspaces')
    # The stock button must call the overrides, regardless of the component ID.
    for name in ('cycleLayout', 'modeGlyph'):
        if len(re.findall(rf'\b{name}\s*\(', code)) < 2:
            missing.add(name + ' call')
    check(not missing, 'Omarchy workspace API changed. Missing ' + ', '.join(sorted(missing)))


def wait_for_widget(orbit):
    # Quiet IPC deliberately returns success even for a missing target.
    # The base refresh route is shared, so Orbit must also identify itself.
    deadline = time.monotonic() + 10
    last = 'no response'
    while time.monotonic() < deadline:
        try:
            if orbit:
                last = run('omarchy-shell', plugin_id, 'status')
                if last != 'orbit':
                    time.sleep(.25)
                    continue
            run('omarchy-shell', 'omarchy.workspaces', 'refresh')
            return
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            last = str(exc)
        time.sleep(.25)
    raise RuntimeError(f'Workspace widget failed its health check ({last})')


def reload_desktop(orbit=False):
    run('hyprctl', 'reload')
    time.sleep(.5)
    errors = run('hyprctl', 'configerrors')
    check(not errors, errors)
    run('omarchy', 'restart', 'shell')
    wait_for_widget(orbit)


def main_setup():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['install', 'uninstall'])
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args()
    remove = args.action == 'uninstall'
    if not remove:
        check_compatibility()
        run('omarchy', 'plugin', 'validate', str(src))
        run('bash', 'tests/check.sh')
    changes = plan(remove)
    if not changes:
        if not args.dry_run:
            if src == plugin:
                check(not run('hyprctl', 'configerrors'), 'Resolve existing config errors first')
                reload_desktop(orbit=True)
            else:
                wait_for_widget(True)
        print('Orbit already up to date')
        return
    for p, data in changes.items():
        print('Remove' if data is None else 'Write', p)
        if data and p.suffix == '.lua':
            subprocess.run(['luac', '-p', '-'], input=data, check=True)
    if args.dry_run:
        return
    check(not run('hyprctl', 'configerrors'), 'Resolve existing config errors first')
    root = state / 'orbit/backups'
    root.mkdir(parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix=time.strftime('%Y%m%d-%H%M%S-'), dir=root))
    print('Backup', backup, flush=True)
    saved = {}
    for p in set(changes) | {main, bindings, shell} | {plugin / n for n in payload}:
        dest = backup / ('config' if p.is_relative_to(config) else 'state') / p.relative_to(
            config if p.is_relative_to(config) else state)
        if p.exists():
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(p, dest)
            saved[p] = dest
    applied = []
    try:
        for p, data in changes.items():
            write(p, data, 0o755 if p.suffix == '.sh' else
                  (saved[p].stat().st_mode & 0o777 if p in saved else 0o644))
            applied.append(p)
        if remove:
            if src != plugin:
                clean_empty_dirs(plugin)
        else:
            run('omarchy', 'plugin', 'validate', str(plugin))
        reload_desktop(orbit=not remove)
        if previous_plugin / 'manifest.json' in changes:
            clean_empty_dirs(previous_plugin)
    except BaseException:
        print('Restoring previous setup', flush=True)
        for p in reversed(applied):
            old = saved.get(p)
            write(p, old.read_bytes() if old else None, old.stat().st_mode & 0o777 if old else 0)
        if src != plugin:
            clean_empty_dirs(plugin)
        # Older installations only expose the inherited refresh route.
        previous = saved.get(plugin / 'Workspaces.qml')
        reload_desktop(orbit=bool(plugin_id in saved[shell].read_text() and previous and 'function status(' in previous.read_text()))
        raise
    print('Orbit removed' if remove else 'Orbit installed')


if __name__ == '__main__':
    main_setup()
