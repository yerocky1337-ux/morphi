import unittest

from companion_v2 import CompanionV2State


class CompanionV2Tests(unittest.TestCase):
    def test_notes_reminders_and_mac_confirmation(self):
        state = CompanionV2State()
        state.sync_snapshot(
            notes=[{"id": "n1", "title": "Ideas", "body": "Ship Nora"}],
            reminders=[{"id": "r1", "title": "Call mom", "due_iso": "2026-12-30T18:00", "done": False}],
        )
        self.assertEqual(len(state.notes), 1)
        self.assertEqual(len(state.reminders), 1)

        req = state.request_mac_action("run_scenario", "Evening")
        self.assertEqual(req.status, "pending")
        confirmed = state.confirm_on_mac(req.request_id, approved=True)
        self.assertEqual(confirmed.status, "approved")


if __name__ == "__main__":
    unittest.main()
