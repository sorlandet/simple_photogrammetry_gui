import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from board import render_board


class BoardTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def card(self, stream, number, title, metadata):
        folder = self.root / stream / "issues"
        folder.mkdir(parents=True, exist_ok=True)
        file = folder / f"{number}-example.md"
        file.write_text(f"# {number} — {title}\n\n{metadata}\n", encoding="utf-8")

    def test_board_links_cards_by_stage_without_moving_them(self):
        self.card("capture", "01", "Record a turn", "**Stage:** done")
        self.card("dense", "01", "Check openings", "Stage: in-progress")
        self.card("dense", "02", "Compare poses", "Stage: ready")

        board = render_board(self.root)

        self.assertIn("Очередь (0) | Готово к работе (1) | В работе (1) | Проверка (0) | Сделано (1)", board)
        self.assertIn(
            "[dense#02 · Compare poses](dense/issues/02-example.md) | "
            "[dense#01 · Check openings](dense/issues/01-example.md)",
            board,
        )
        self.assertIn("[capture#01 · Record a turn](capture/issues/01-example.md)", board)

    def test_unfinished_dependency_marks_card_blocked_until_it_is_done(self):
        self.card("capture", "01", "Record a turn", "Stage: review")
        self.card("dense", "01", "Prepare masks", "Stage: done")
        self.card(
            "dense", "02", "Check openings",
            "Stage: in-progress\nBlocked by: 01, capture#01",
        )

        board = render_board(self.root)
        self.assertIn(
            "Заблокировано: [capture#01 · Record a turn](capture/issues/01-example.md)",
            board,
        )

        self.card("capture", "01", "Record a turn", "Stage: done")
        self.assertNotIn("Заблокировано", render_board(self.root))

    def test_check_reports_a_stale_board_without_rewriting_it(self):
        self.card("dense", "01", "Check openings", "Stage: ready")
        script = self.root / "board.py"
        shutil.copyfile(Path(__file__).with_name("board.py"), script)

        def run(*args):
            return subprocess.run([sys.executable, str(script), *args], capture_output=True)

        self.assertEqual(run().returncode, 0)
        self.assertEqual(run("--check").returncode, 0)
        saved = self.root / "board.md"
        previous = saved.read_bytes()
        self.card("dense", "01", "Check openings", "Stage: in-progress")
        self.assertEqual(run("--check").returncode, 1)
        self.assertEqual(saved.read_bytes(), previous)

    def test_missing_dependency_names_the_card_and_unresolved_reference(self):
        self.card("dense", "01", "Check openings", "Stage: ready\nBlocked by: capture#42")
        with self.assertRaisesRegex(ValueError, r"dense/issues/01-example\.md.*capture#42"):
            render_board(self.root)

    def test_board_surfaces_next_step_without_listing_rejected_ideas_as_work(self):
        self.card("dense", "01", "Check openings", "Stage: review\nNext: Compare on held-out frames.")
        self.card("dense", "02", "Abandoned method", "Stage: backlog\nStatus: wontfix")

        board = render_board(self.root)
        self.assertIn("Проверка (1)", board)
        self.assertIn("Очередь (0)", board)
        self.assertIn("](dense/issues/01-example.md) — Compare on held-out frames.", board)
        self.assertIn("## Закрыто без реализации\n\n- [dense#02", board)
