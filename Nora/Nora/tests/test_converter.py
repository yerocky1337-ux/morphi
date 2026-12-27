"""Тесты конвертера величин и валют (включая падежи)."""

import pytest

from tasks.nora_converter import Converter


@pytest.fixture
def conv():
    return Converter()


class TestLength:
    def test_km_to_miles_padezh(self, conv):
        """«5 км в милях» — раньше падеж «милях» парсился как «м» → 5000 м."""
        r = conv.convert_length(5, "км", "милях")
        assert r is not None and abs(r - 3.10686) < 0.01

    def test_miles_forms(self, conv):
        for form in ("миля", "мили", "миль", "милях"):
            r = conv.convert_length(5, "км", form)
            assert r is not None and abs(r - 3.10686) < 0.01, form

    def test_mm_not_confused_with_m(self, conv):
        r = conv.convert_length(5, "мм", "м")
        assert abs(r - 0.005) < 1e-6

    def test_abbreviation(self, conv):
        assert abs(conv.convert_length(3, "км", "м") - 3000) < 1e-6
        assert abs(conv.convert_length(2, "фута", "метрах") - 0.6096) < 1e-4


class TestWeight:
    def test_grams_padezh(self, conv):
        r = conv.convert_weight(100, "граммов", "килограммах")
        assert r is not None and abs(r - 0.1) < 1e-6

    def test_pound_is_weight_not_currency_unit(self, conv):
        r = conv.convert_weight(5, "фунтов", "килограммах")
        assert r is not None and abs(r - 2.26796) < 0.01


class TestParse:
    def test_parse_km_to_miles(self, conv):
        r = conv.parse_and_convert("5 км в милях")
        assert "3.11" in r

    def test_parse_meters_to_cm(self, conv):
        r = conv.parse_and_convert("3 метра в сантиметры")
        assert "300" in r

    def test_parse_unknown(self, conv):
        r = conv.parse_and_convert("5 попугаев в удавах")
        assert "Не могу конвертировать" in r

    def test_parse_no_format(self, conv):
        r = conv.parse_and_convert("конвертер")
        assert "Формат" in r
