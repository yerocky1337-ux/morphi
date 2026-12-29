"""L13: Shared notes backend with per-note ACL, conflict-preserving merge, and revocation."""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple


def merge_note_lines(base: str, local: str, remote: str) -> Tuple[str, bool]:
    """Three-way line-level merge that preserves both sides on conflict without data loss."""
    if local == remote:
        return local, False
    if local == base:
        return remote, False
    if remote == base:
        return local, False

    base_lines = base.splitlines()
    local_lines = local.splitlines()
    remote_lines = remote.splitlines()
    max_len = max(len(base_lines), len(local_lines), len(remote_lines))
    merged: List[str] = []
    has_conflict = False

    for idx in range(max_len):
        b = base_lines[idx] if idx < len(base_lines) else None
        l = local_lines[idx] if idx < len(local_lines) else None
        r = remote_lines[idx] if idx < len(remote_lines) else None
        if l == r:
            if l is not None:
                merged.append(l)
        elif l == b:
            if r is not None:
                merged.append(r)
        elif r == b:
            if l is not None:
                merged.append(l)
        else:
            has_conflict = True
            merged.append("<<<<<<< LOCAL")
            if l is not None:
                merged.append(l)
            merged.append("=======")
            if r is not None:
                merged.append(r)
            merged.append(">>>>>>> REMOTE")
    return "\n".join(merged), has_conflict


@dataclass
class SharedNoteRecord:
    note_id: str
    title: str
    body: str
    owner_id: str
    version: int = 1
    members: Dict[str, str] = field(default_factory=dict)  # account_id -> "viewer" | "editor"
    history: Dict[int, str] = field(default_factory=dict)


class SharedNotesStore:
    def __init__(self) -> None:
        self._notes: Dict[str, SharedNoteRecord] = {}

    def create_note(self, owner_id: str, title: str, body: str) -> SharedNoteRecord:
        note = SharedNoteRecord(
            note_id=str(uuid.uuid4()),
            title=title,
            body=body,
            owner_id=owner_id,
            version=1,
            history={1: body},
        )
        self._notes[note.note_id] = note
        return note

    def share(self, note_id: str, owner_id: str, member_id: str, role: str) -> None:
        note = self._notes[note_id]
        if note.owner_id != owner_id:
            raise PermissionError("Only owner can share note")
        if role not in ("viewer", "editor"):
            raise ValueError("role must be viewer or editor")
        note.members[member_id] = role

    def revoke(self, note_id: str, owner_id: str, member_id: str) -> None:
        note = self._notes[note_id]
        if note.owner_id != owner_id:
            raise PermissionError("Only owner can revoke access")
        note.members.pop(member_id, None)

    def _role(self, note: SharedNoteRecord, account_id: str) -> Optional[str]:
        if note.owner_id == account_id:
            return "owner"
        return note.members.get(account_id)

    def read_note(self, note_id: str, account_id: str) -> SharedNoteRecord:
        note = self._notes[note_id]
        if self._role(note, account_id) is None:
            raise PermissionError("Access denied")
        return note

    def edit_note(self, note_id: str, account_id: str, base_version: int, new_body: str) -> Tuple[SharedNoteRecord, bool]:
        note = self._notes[note_id]
        if self._role(note, account_id) not in ("owner", "editor"):
            raise PermissionError("Insufficient permissions to edit note")
        base_body = note.history.get(base_version, note.body)
        if base_version == note.version:
            merged, conflict = new_body, False
        else:
            merged, conflict = merge_note_lines(base_body, note.body, new_body)
        note.body = merged
        note.version += 1
        note.history[note.version] = merged
        return note, conflict
