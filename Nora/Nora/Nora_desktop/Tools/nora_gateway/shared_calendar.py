"""L12: Shared calendar backend with owner invites, viewer/editor roles, and immediate revocation."""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from typing import Dict, List, Optional


@dataclass
class SharedCalendarEvent:
    event_id: str
    title: str
    start_iso: str
    end_iso: str
    updated_by: str
    revision: int = 1


@dataclass
class SharedCalendarRecord:
    calendar_id: str
    title: str
    owner_id: str
    members: Dict[str, str] = field(default_factory=dict)  # account_id -> "viewer" | "editor"
    events: Dict[str, SharedCalendarEvent] = field(default_factory=dict)


class SharedCalendarStore:
    def __init__(self) -> None:
        self._calendars: Dict[str, SharedCalendarRecord] = {}

    def create_calendar(self, owner_id: str, title: str) -> SharedCalendarRecord:
        cal = SharedCalendarRecord(calendar_id=str(uuid.uuid4()), title=title, owner_id=owner_id)
        self._calendars[cal.calendar_id] = cal
        return cal

    def invite(self, calendar_id: str, owner_id: str, member_id: str, role: str) -> None:
        cal = self._calendars[calendar_id]
        if cal.owner_id != owner_id:
            raise PermissionError("Only owner can invite members")
        if role not in ("viewer", "editor"):
            raise ValueError("role must be viewer or editor")
        cal.members[member_id] = role

    def revoke(self, calendar_id: str, owner_id: str, member_id: str) -> None:
        cal = self._calendars[calendar_id]
        if cal.owner_id != owner_id:
            raise PermissionError("Only owner can revoke access")
        cal.members.pop(member_id, None)

    def _role(self, cal: SharedCalendarRecord, account_id: str) -> Optional[str]:
        if cal.owner_id == account_id:
            return "owner"
        return cal.members.get(account_id)

    def add_event(self, calendar_id: str, account_id: str, title: str, start_iso: str, end_iso: str) -> SharedCalendarEvent:
        cal = self._calendars[calendar_id]
        if self._role(cal, account_id) not in ("owner", "editor"):
            raise PermissionError("Insufficient permissions to add event")
        ev = SharedCalendarEvent(
            event_id=str(uuid.uuid4()),
            title=title,
            start_iso=start_iso,
            end_iso=end_iso,
            updated_by=account_id,
        )
        cal.events[ev.event_id] = ev
        return ev

    def update_event(self, calendar_id: str, account_id: str, event_id: str, title: str) -> SharedCalendarEvent:
        cal = self._calendars[calendar_id]
        if self._role(cal, account_id) not in ("owner", "editor"):
            raise PermissionError("Insufficient permissions to edit event")
        ev = cal.events[event_id]
        ev.title = title
        ev.updated_by = account_id
        ev.revision += 1
        return ev

    def list_events(self, calendar_id: str, account_id: str) -> List[SharedCalendarEvent]:
        cal = self._calendars[calendar_id]
        if self._role(cal, account_id) is None:
            raise PermissionError("Access denied")
        return list(cal.events.values())
