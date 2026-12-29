import unittest

from shared_calendar import SharedCalendarStore


class SharedCalendarTests(unittest.TestCase):
    def test_invite_edit_and_immediate_revoke(self):
        store = SharedCalendarStore()
        cal = store.create_calendar("alice", "Family")
        store.invite(cal.calendar_id, "alice", "bob", "editor")
        store.invite(cal.calendar_id, "alice", "carol", "viewer")

        ev = store.add_event(cal.calendar_id, "alice", "Dinner", "2026-12-30T19:00", "2026-12-30T21:00")
        updated = store.update_event(cal.calendar_id, "bob", ev.event_id, "Family Dinner")
        self.assertEqual(updated.revision, 2)
        self.assertEqual(store.list_events(cal.calendar_id, "carol")[0].title, "Family Dinner")

        with self.assertRaises(PermissionError):
            store.add_event(cal.calendar_id, "carol", "Blocked", "2026-12-31T10:00", "2026-12-31T11:00")

        store.revoke(cal.calendar_id, "alice", "bob")
        with self.assertRaises(PermissionError):
            store.list_events(cal.calendar_id, "bob")


if __name__ == "__main__":
    unittest.main()
