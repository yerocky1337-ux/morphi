"""Nora Eco — эко-режим с отчётом и статистикой.

«эко-режим» — отключает неиспользуемые устройства
«сколько я сэкономил» — отчёт за месяц
«эко-статус» — текущее состояние
"""

import json
import logging
from datetime import datetime, timedelta
from pathlib import Path

log = logging.getLogger(__name__)

ECO_FILE = "eco_data.json"


class EcoMode:
    def __init__(self):
        self.enabled = False
        self.daily_savings: list[dict] = []
        self._load()

    def _load(self):
        p = Path(ECO_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.enabled = data.get("enabled", False)
                self.daily_savings = data.get("savings", [])
            except Exception:
                pass

    def save(self):
        Path(ECO_FILE).write_text(json.dumps(
            {"enabled": self.enabled, "savings": self.daily_savings[-365:]},
            ensure_ascii=False, indent=2))

    def toggle(self) -> bool:
        self.enabled = not self.enabled
        log.info("Эко-режим: %s", "вкл" if self.enabled else "выкл")
        return self.enabled

    def log_saving(self, watt_hours: float, reason: str = ""):
        today = datetime.now().date().isoformat()
        for entry in self.daily_savings:
            if entry["date"] == today:
                entry["wh"] += watt_hours
                entry["reasons"].append(reason)
                self.save()
                return
        self.daily_savings.append({"date": today, "wh": watt_hours, "reasons": [reason]})
        self.save()

    def get_report(self) -> str:
        if not self.daily_savings:
            return "Данных по экономии пока нет. Включите эко-режим."

        now = datetime.now()
        month_start = (now - timedelta(days=30)).date().isoformat()
        month_data = [d for d in self.daily_savings if d["date"] >= month_start]
        total_wh = sum(d["wh"] for d in month_data)
        total_kwh = total_wh / 1000
        days_active = len(month_data)

        # Приблизительная стоимость
        rate_per_kwh = 6.0  # рублей за кВт·ч
        saved_rub = total_kwh * rate_per_kwh

        # Топ причин
        all_reasons = [r for d in month_data for r in d.get("reasons", [])]
        top_reasons = {}
        for r in all_reasons:
            top_reasons[r] = top_reasons.get(r, 0) + 1
        top3 = sorted(top_reasons.items(), key=lambda x: -x[1])[:3]

        lines = [
            "📊 Эко-отчёт за 30 дней:",
            f"  Сэкономлено: {total_kwh:.1f} кВт·ч",
            f"  Это примерно {saved_rub:.0f} ₽",
            f"  Дней с активной экономией: {days_active}",
        ]
        if top3:
            lines.append("  Топ причин:")
            for reason, count in top3:
                lines.append(f"    • {reason} ({count} раз)")

        status = "✅ Включён" if self.enabled else "⏸️ Выключен"
        lines.insert(0, f"Эко-режим: {status}")
        return "\n".join(lines)

    def get_dashboard_data(self) -> dict:
        now = datetime.now()
        month_start = (now - timedelta(days=30)).date().isoformat()
        month_data = [d for d in self.daily_savings if d["date"] >= month_start]
        total_wh = sum(d["wh"] for d in month_data)
        return {
            "enabled": self.enabled,
            "total_kwh_last_30d": round(total_wh / 1000, 1),
            "days_active": len(month_data),
            "daily": month_data[-7:],
        }
