import unittest

from shared_notes import SharedNotesStore


class SharedNotesTests(unittest.TestCase):
    def test_concurrent_edits_merge_without_data_loss(self):
        store = SharedNotesStore()
        note = store.create_note("alice", "Trip", "line1\nline2\nline3")
        store.share(note.note_id, "alice", "bob", "editor")

        # Non-overlapping concurrent edits.
        store.edit_note(note.note_id, "alice", base_version=1, new_body="line1-alice\nline2\nline3")
        merged, conflict = store.edit_note(note.note_id, "bob", base_version=1, new_body="line1\nline2\nline3-bob")
        self.assertFalse(conflict)
        self.assertIn("line1-alice", merged.body)
        self.assertIn("line3-bob", merged.body)

        # Overlapping edit preserves both sides with conflict markers.
        v = merged.version
        store.edit_note(note.note_id, "alice", base_version=v, new_body="A\nline2\nline3-bob")
        conflicted, has_conflict = store.edit_note(note.note_id, "bob", base_version=v, new_body="B\nline2\nline3-bob")
        self.assertTrue(has_conflict)
        self.assertIn("<<<<<<< LOCAL", conflicted.body)
        self.assertIn("A", conflicted.body)
        self.assertIn("B", conflicted.body)

        store.revoke(note.note_id, "alice", "bob")
        with self.assertRaises(PermissionError):
            store.read_note(note.note_id, "bob")


if __name__ == "__main__":
    unittest.main()
