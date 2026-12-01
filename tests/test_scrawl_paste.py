import base64
from pathlib import Path
import shutil
import unittest
import uuid

from tests.support.project_copy import FixtureProject
from tests.support.tmux_nvim import TmuxNvimHarness

ROOT = Path(__file__).resolve().parents[1]

# Three different PNGs make image reordering visible in the RPC payload.
IMAGES = [
    base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM44CCJFTEMLQkAnR1GQUULFxYAAAAASUVORK5CYII="),
    base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGNQSVmFFTEMLQkAwvtMgYJ9Un0AAAAASUVORK5CYII="),
    base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEElEQVR4nGNgeGaEHQ0tCQBN3UYBEDb1dwAAAABJRU5ErkJggg=="),
]


def received_recording(key):
    packet = Path.home() / ".cache" / "strider" / "pastes" / key
    packet.mkdir(mode=0o700, parents=True)
    for i, image in enumerate(IMAGES, 1):
        (packet / f"{i}.png").write_bytes(image)
    (packet / "draft.txt").write_text(
        f"Look at this:\n![Contact sheet](strider-image:{key}/1)\n"
        f"- #1 (0:01) opened\n![Frame #1 (0:01)](strider-image:{key}/2)\n"
        f"- #2 (1:12) flickered\n![Frame #2 (1:12)](strider-image:{key}/3)\nWhy?"
    )
    return packet


class ScrawlPasteTests(unittest.TestCase):
    def test_composer_sends_all_images_with_edited_transcript(self):
        with FixtureProject(ROOT / "tests/fixtures/app") as proj, TmuxNvimHarness(ROOT, proj) as h:
            key = uuid.uuid4().hex
            packet = received_recording(key)
            self.addCleanup(shutil.rmtree, packet, ignore_errors=True)
            h.ex("StriderChat")
            h.wait_until(lambda: h.current_state()["buf"] == "strider://compose")
            h.send("prefix strider-paste:" + key)
            h.wait_until(lambda: "flickered" in "\n".join(h.buffer_lines("strider://compose")))
            self.assertTrue(h.buffer_lines("strider://compose")[0].startswith("prefix Look"))
            h.send(" edited")
            h.lua("""(function() local orig=vim.fn.chansend; vim.fn.chansend=function(id,data)
                local msg=vim.json.decode(data); if msg.images then vim.g.test_packet=msg end
                return orig(id,data) end; return true end)()""")
            h.send("C-s")
            h.wait_until(lambda: h.lua_bool("vim.g.test_packet ~= nil"))
            payload = h.json_expr("g:test_packet")
            self.assertEqual(payload["type"], "prompt")
            self.assertIn("Why? edited", payload["message"])
            self.assertIn("Frame #2 (1:12) — image 3", payload["message"])
            self.assertEqual([base64.b64decode(x["data"]) for x in payload["images"]], IMAGES)
            self.assertNotIn("strider-image:", payload["message"])
            self.assertNotIn("/prompt ", payload["message"])
            h.wait_until(lambda: h.lua_bool("require('strider.state').peek_pending_request('main') == nil"))
            h.lua("(function() require('strider.state').set_pending_request('prompt', {}, 'main'); return true end)()")
            h.send("strider-paste:" + key)
            h.wait_until(lambda: "flickered" in "\n".join(h.buffer_lines("strider://compose")))
            # A missing frame leaves the entire steer in compose for correction.
            last = packet / "3.png"
            last.unlink()
            h.send("C-s")
            self.assertIn("strider-image:", "\n".join(h.buffer_lines("strider://compose")))
            self.assertEqual(h.json_expr("g:test_packet")["type"], "prompt")
            last.write_bytes(IMAGES[2])
            h.send("C-s")
            h.wait_until(lambda: h.json_expr("g:test_packet")["type"] == "steer")
            self.assertEqual(len(h.json_expr("g:test_packet")["images"]), 3)
