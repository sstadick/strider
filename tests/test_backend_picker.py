"""Keep the backend picker usable when opened by the composer send mapping."""
from pathlib import Path
import unittest

from tests.support.project_copy import FixtureProject
from tests.support.tmux_nvim import TmuxNvimHarness


class BackendPickerTests(unittest.TestCase):
    def test_compose_does_not_reclaim_picker_focus(self):
        root = Path(__file__).resolve().parents[1]
        with FixtureProject(root / "tests/fixtures/app") as project:
            with TmuxNvimHarness(root, project) as h:
                h.ex("StriderChat")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose")
                for command in ("/backends", "/backend"):
                    h.send(command, "C-s", pause=0.5)
                    self.assertEqual("TelescopePrompt", h.expr("&filetype"))
                    h.send("pi", pause=0.2)
                    self.assertEqual("TelescopePrompt", h.expr("&filetype"))
                    h.send("Enter", pause=0.3)
                    self.assertEqual("pi", h.lua("require('strider.backends').current()"))
                    h.wait_until(lambda: h.current_state()["buf"] == "strider://compose")
                    h.send("Escape", "i")
                h.send("ordinary prompt", "C-s", pause=0.5)
                self.assertEqual("strider://compose", h.current_state()["buf"])
                self.assertEqual("i", h.expr("mode()"))
