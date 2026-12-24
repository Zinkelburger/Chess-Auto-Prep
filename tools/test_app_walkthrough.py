#!/usr/bin/env python3
"""Offline tests for the walkthrough's step list and profile; no app is run."""
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'scripts'))
import app_walkthrough as walkthrough  # noqa: E402


class WalkthroughTests(unittest.TestCase):
    def test_every_step_is_named_once_and_each_section_starts_on_its_own(self):
        steps = walkthrough.read_steps(walkthrough.STEPS.read_text())
        names = [step.name for step in steps]
        self.assertEqual(len(names), len(set(names)))
        sections = {step.section: step for step in reversed(steps)}
        for section, first in sections.items():
            self.assertTrue(first.do, first.name)
            if section != 'Start':
                self.assertTrue(first.do[0].startswith('mode '), first.name)

    def test_steps_read_commands_conditions_and_cleanup(self):
        [step] = walkthrough.read_steps(
            "[Study]\nstudy-list\n  when studies/A.pgn\n  # a note\n  tap text=A\n  then press Escape\n")
        self.assertEqual((step.section, step.name, step.number), ('Study', 'study-list', 1))
        self.assertEqual((step.when, step.do, step.then), ('studies/A.pgn', ['tap text=A'], ['press Escape']))

    def test_a_profile_is_emptied_and_named_folders_are_only_read(self):
        with tempfile.TemporaryDirectory() as folder:
            profile, documents = Path(folder, 'profile'), Path(folder, 'documents')
            (profile / 'Documents').mkdir(parents=True)
            (profile / 'Documents/left over.pgn').touch()
            (documents / 'games_library').mkdir(parents=True)
            (documents / 'games_library/chesscom_someone.pgn').write_text('mine')
            (documents / 'private.txt').touch()
            walkthrough.fill_profile(profile, documents, None)
            filled = profile / 'Documents'
            self.assertFalse((filled / 'left over.pgn').exists())
            self.assertFalse((filled / 'private.txt').exists())
            self.assertTrue((filled / 'repertoires/Petroff/Main.pgn').exists())
            (filled / 'games_library/chesscom_someone.pgn').write_text('changed')
            self.assertEqual((documents / 'games_library/chesscom_someone.pgn').read_text(), 'mine')
            preferences = (profile / 'data/com.example.chess_auto_prep/shared_preferences.json').read_text()
            self.assertIn('"flutter.chesscom_username": "someone"', preferences)


if __name__ == '__main__':
    unittest.main()
