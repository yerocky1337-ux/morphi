"""L5: Mobile companion Mini App 2.0 state for notes, reminders, and Mac-confirmed action approvals."""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from typing import Dict, List, Optional


@dataclass
class CompanionNote:
    note_id: str
    title: str
    body: str


@dataclass
class CompanionReminder:
    reminder_id: str
    title: str
    due_iso: Optional[str] = None
    done: bool = False


@dataclass
class CompanionApprovalRequest:
    request_id: str
    action: str
    target: str
    status: str = "pending"  # pending | approved | rejected


class CompanionV2State:
    def __init__(self) -> None:
        self.notes: List[CompanionNote] = []
        self.reminders: List[CompanionReminder] = []
        self.approvals: Dict[str, CompanionApprovalRequest] = {}

    def sync_snapshot(self, notes: List[Dict[str, str]], reminders: List[Dict[str, object]]) -> None:
        self.notes = [
            CompanionNote(
                note_id=str(item.get("id") or uuid.uuid4()),
                title=str(item.get("title", "")),
                body=str(item.get("body", "")),
            )
            for item in notes
        ]
        self.reminders = [
            CompanionReminder(
                reminder_id=str(item.get("id") or uuid.uuid4()),
                title=str(item.get("title", "")),
                due_iso=str(item["due_iso"]) if item.get("due_iso") else None,
                done=bool(item.get("done", False)),
            )
            for item in reminders
        ]

    def request_mac_action(self, action: str, target: str) -> CompanionApprovalRequest:
        req = CompanionApprovalRequest(
            request_id=str(uuid.uuid4()),
            action=action,
            target=target,
            status="pending",
        )
        self.approvals[req.request_id] = req
        return req

    def confirm_on_mac(self, request_id: str, approved: bool) -> CompanionApprovalRequest:
        req = self.approvals[request_id]
        req.status = "approved" if approved else "rejected"
        return req
