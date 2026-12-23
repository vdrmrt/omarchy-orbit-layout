"""Exercise the actual installer in a temporary home with simulated desktop IPC."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


class Installation(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Path(temp.name)
        spec = importlib.util.spec_from_file_location('orbit_setup', Path(__file__).resolve().parents[1] / 'setup.py')
        self.app = a = importlib.util.module_from_spec(spec)
        with patch.dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(home/'state')):
            spec.loader.exec_module(a)
        self.assertTrue(a.config.is_relative_to(home) and a.state.is_relative_to(home))
        a.main.parent.mkdir(parents=True)
        a.shell.parent.mkdir(parents=True)
        a.main.write_text('-- personal\n' + a.toggle)
        a.bindings.write_text('-- personal\n')
        a.shell.write_text('{"bar":{"layout":{"left":[{"id":"omarchy.workspaces"}]}}}')
        self.stock = self.snapshot()
        self.missing = False
        self.bad_reload = False

    def snapshot(self):
        return {p:p.read_bytes() for p in self.app.config.rglob('*') if p.is_file()}

    def desktop(self, *args):
        if args == ('omarchy-shell', 'io.github.vdrmrt.orbit', 'status'):
            if self.missing:
                raise subprocess.CalledProcessError(1, args)
            return 'orbit'
        if args == ('hyprctl', 'configerrors') and self.bad_reload and self.app.plugin.exists():
            return 'bad config'
        if args[0] == 'omarchy-shell':
            self.assertEqual(args, ('omarchy-shell', 'omarchy.workspaces', 'refresh'))
        return ''

    def invoke(self, *args):
        # Keep real file writes and Lua parsing. Stub recursive preflight and desktop commands.
        with patch.object(self.app, 'run', self.desktop), patch.object(sys, 'argv', ['setup', *args]), \
             patch.object(self.app.time, 'sleep'), patch.object(self.app.time, 'monotonic', side_effect=range(0,10000,3)), \
             contextlib.redirect_stdout(io.StringIO()):
            self.app.main_setup()

    def test_disabled_loaders(self):
        a = self.app
        comments = '-- ' + a.toggle + '--[=[\n' + a.layout + ']=]\n' + 'local sample = [[\n' + a.toggle + ']]\n'
        a.main.write_text(comments)
        with self.assertRaisesRegex(RuntimeError, 'active Omarchy toggle'):
            self.invoke('install')
        self.assertEqual(a.main.read_text(), comments)
        original = comments + "  require( 'default.hypr.toggles' ) -- enabled\n"
        a.main.write_text(original)
        a.bindings.write_text('-- ' + a.keys)
        self.invoke('install')
        self.assertTrue(a.main.read_text().startswith(comments))
        self.assertEqual(a.active_lines(a.bindings.read_text()).count(a.keys.strip()), 1)
        self.invoke('uninstall')
        self.assertEqual(a.main.read_text(), original)
        self.assertTrue(a.bindings.read_text().startswith('-- ' + a.keys))

    def test_manager_checkout(self):
        a = self.app
        for name in a.payload:
            path = a.plugin/name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(a.src/name, path)
        (a.plugin/'.git').mkdir()
        with self.assertRaisesRegex(RuntimeError, 'installed checkout'):
            self.invoke('install')
        a.src = a.plugin
        self.invoke('install')
        (a.plugin/'hypr/layout.lua').write_text('-- local edit')
        with patch.object(a, 'reload_desktop') as reload:
            self.invoke('install')
            reload.assert_called_once_with(orbit=True)
        a.shell.write_bytes(self.stock[a.shell])  # Already disabled by Omarchy.
        self.invoke('uninstall')
        self.assertEqual((a.plugin/'hypr/layout.lua').read_text(), '-- local edit')
        self.assertEqual(a.main.read_bytes(), self.stock[a.main])

    def test_legacy_loaders_and_missing_checkout(self):
        a = self.app
        a.main.write_text(a.old_layout)
        a.bindings.write_text(a.old_keys)
        a.shell.write_text(a.shell.read_text().replace('omarchy.workspaces', a.legacy_id))
        self.invoke('install')
        self.assertEqual(a.main.read_text(), a.layout)
        self.assertEqual(a.bindings.read_text(), a.keys)
        self.assertIn(a.plugin_id, a.shell.read_text())
        shutil.rmtree(a.plugin)
        script = 'package.preload["default.hypr.toggles"] = function() ran=true end\n'
        subprocess.run(['lua', '-'], input=script+a.keys+a.layout+'assert(ran)', text=True,
                       check=True, env=dict(os.environ, HOME=str(a.home)))
        self.invoke('uninstall')

    def test_preserve_modified_legacy_files(self):
        a = self.app
        a.main.write_text(a.old_layout)
        a.bindings.write_text(a.old_keys)
        a.shell.write_text(a.shell.read_text().replace('omarchy.workspaces', a.legacy_id))
        for name in a.payload:
            path = a.previous_plugin/name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('personal changes')
        before = self.snapshot()
        with self.assertRaisesRegex(RuntimeError, 'Legacy Orbit files differ'):
            self.invoke('install')
        self.assertEqual(self.snapshot(), before)

    def test_roundtrip(self):
        a = self.app
        self.invoke('install', '--dry-run')
        self.assertEqual(self.stock, self.snapshot())
        self.invoke('install')
        installed = self.snapshot()
        self.invoke('install')
        self.assertEqual(installed, self.snapshot())
        (a.plugin/'hypr/layout.lua').write_text('-- old version')
        self.invoke('install')
        self.assertEqual(installed, self.snapshot())
        a.bindings.write_text(a.bindings.read_text()+'-- custom\n')
        rules = a.state/'workspace-layouts'
        rules.mkdir()
        (rules/'1.lua').write_text('o.workspace_mode({ workspace = "1", mode = "lua:orbit" })')
        (rules/'2.lua').write_text('-- other')
        self.invoke('uninstall')
        self.assertFalse((rules/'1.lua').exists())
        self.assertTrue((rules/'2.lua').exists())
        self.assertFalse(a.plugin.exists())
        self.assertIn('-- custom', a.bindings.read_text())
        self.assertEqual(a.shell.read_bytes(), self.stock[a.shell])
        self.assertEqual(a.main.read_bytes(), self.stock[a.main])
        self.invoke('install')

    def test_missing_orbit_even_when_stock_responds(self):
        self.missing = True
        with self.assertRaisesRegex(RuntimeError, 'health check'):
            self.invoke('install')
        self.assertEqual(self.stock, self.snapshot())

    def test_config_error(self):
        self.bad_reload = True
        with self.assertRaisesRegex(RuntimeError, 'bad config'):
            self.invoke('install')
        self.assertEqual(self.stock, self.snapshot())

    def test_widget_formatting_and_comments(self):
        a = self.app
        text = a.stock_widget.read_text()
        a.stock_widget = a.config / 'Stock.qml'
        text = text.replace('function cycleLayout(', 'function   cycleLayout (')
        text = text.replace('root.cycleLayout()', 'panel.cycleLayout ()')
        a.stock_widget.write_text(text)
        a.check_compatibility()
        a.stock_widget.write_text(text.replace('panel.cycleLayout ()', 'other()') +
                                  '\n// root.cycleLayout()\n')
        with self.assertRaisesRegex(RuntimeError, 'cycleLayout call'):
            a.check_compatibility()

    def test_incompatible_widget(self):
        self.app.stock_widget = self.app.main
        with self.assertRaisesRegex(RuntimeError, 'workspace API changed'):
            self.invoke('install')
        self.assertEqual(self.stock, self.snapshot())


if __name__ == '__main__':
    unittest.main()
