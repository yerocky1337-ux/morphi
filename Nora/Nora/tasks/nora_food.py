#!/usr/bin/env python3
"""Nora Food — заказ еды с подтверждением."""

import json
import logging
import re
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

FOOD_FILE = "food_data.json"
ORDERS_FILE = "orders_history.json"

DEFAULT_RESTAURANTS = {
    "пицца": {
        "name": "Pizza Hut",
        "url": "https://www.pizzahut.ru/order/",
        "menu": ["Пепперони 450₽", "Маргарита 350₽", "4 сыра 500₽", "Гавайская 480₽"],
        "min_order": 500,
    },
    "суши": {
        "name": "Суши Wok",
        "url": "https://sushi-wok.ru/order/",
        "menu": ["Филадельфия 650₽", "Калифорния 550₽", "Сет «Самурай» 1200₽", "Ролл с лососем 350₽"],
        "min_order": 800,
    },
    "бургеры": {
        "name": "Burger King",
        "url": "https://burgerking.ru/order/",
        "menu": ["Воппер 320₽", "Чизбургер 150₽", "Картошка фри 120₽", "Наггетсы 180₽"],
        "min_order": 300,
    },
    "азиатская": {
        "name": "Токио Сити",
        "url": "https://tokyocity.ru/order/",
        "menu": ["Лапша удон 380₽", "Том Ям 450₽", "Рис с курицей 320₽", "Спринг-роллы 280₽"],
        "min_order": 600,
    },
    "шаурма": {
        "name": "Шаурма 24",
        "url": "https://shaurma24.ru/order/",
        "menu": ["Шаурма классическая 250₽", "Шаурма острая 270₽", "Фалафель 220₽", "Лаваш с сыром 200₽"],
        "min_order": 300,
    },
    "кофе": {
        "name": "Cofix",
        "url": "https://cofix.ru/order/",
        "menu": ["Капучино 180₽", "Латте 200₽", "Американо 150₽", "Раф 220₽"],
        "min_order": 100,
    },
}


class FoodOrder:
    def __init__(self, telegram_bot=None):
        self.telegram = telegram_bot
        self.restaurants = dict(DEFAULT_RESTAURANTS)
        self.cart = []
        self.orders_history = []
        self._load()

    def _load(self):
        p = Path(FOOD_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.restaurants.update(data.get("restaurants", {}))
            except Exception:
                pass
        p = Path(ORDERS_FILE)
        if p.exists():
            try:
                self.orders_history = json.loads(p.read_text())
            except Exception:
                pass

    def save_custom(self):
        Path(FOOD_FILE).write_text(json.dumps(
            {"restaurants": self.restaurants}, ensure_ascii=False, indent=2))

    def save_orders(self):
        Path(ORDERS_FILE).write_text(json.dumps(
            self.orders_history[-50:], ensure_ascii=False, indent=2))

    def list_cuisines(self):
        return "Доступные кухни: " + ", ".join(self.restaurants.keys())

    def format_menu(self, cuisine_key):
        rest = self.restaurants.get(cuisine_key)
        if not rest:
            return f"Кухня «{cuisine_key}» не найдена."
        lines = [f"🍽 {rest['name']}"]
        for item in rest.get("menu", []):
            lines.append(f"  • {item}")
        return "\n".join(lines)

    def add_to_cart(self, cuisine_key, item_name):
        rest = self.restaurants.get(cuisine_key)
        if not rest:
            return False
        self.cart.append({"restaurant": rest["name"], "item": item_name, "cuisine": cuisine_key})
        return True

    def cart_summary(self):
        if not self.cart:
            return "Корзина пуста."
        lines = ["🛒 Корзина:"]
        total = 0
        for item in self.cart:
            m = re.search(r"(\d+)₽", item["item"])
            price = int(m.group(1)) if m else 0
            total += price
            lines.append(f"  • {item['restaurant']} — {item['item']}")
        lines.append(f"  Итого: {total}₽")
        return "\n".join(lines)

    def confirm_order(self):
        if not self.cart:
            return "Корзина пуста. Добавьте блюда."
        summary = self.cart_summary()
        total = 0
        for item in self.cart:
            m = re.search(r"(\d+)₽", item["item"])
            total += int(m.group(1)) if m else 0
        order = {"date": datetime.now().isoformat(), "items": list(self.cart),
                 "total": total, "status": "pending"}
        self.orders_history.append(order)
        self.save_orders()
        self.cart = []
        return f"✅ Заказ оформлен!\n\n{summary}\n\nСсылка на оплату открыта в браузере."

    def order_history(self):
        if not self.orders_history:
            return "История заказов пуста."
        lines = ["📋 История заказов:"]
        for o in reversed(self.orders_history[-5:]):
            date = o["date"][:10]
            items = ", ".join(i["item"][:20] for i in o["items"])
            lines.append(f"  {date}: {items} — {o['total']}₽")
        return "\n".join(lines)

    def parse_order(self, text):
        t = text.lower()
        # Показать меню кухни
        for cuisine in self.restaurants:
            if cuisine in t:
                return self.format_menu(cuisine)
        # Добавить блюдо в корзину
        for cuisine, rest in self.restaurants.items():
            for item in rest.get("menu", []):
                item_name = item.split(" ")[0].lower()
                if item_name in t:
                    self.add_to_cart(cuisine, item)
                    return self.cart_summary()
        # Действия с корзиной
        if "корзин" in t:
            return self.cart_summary()
        if "очисти" in t or "удали" in t:
            self.cart = []
            return "Корзина очищена."
        if any(w in t for w in ["подтверди", "закажи", "оформи"]):
            return self.confirm_order()
        if "история" in t:
            return self.order_history()
        return "Доступные кухни: " + ", ".join(self.restaurants.keys())
