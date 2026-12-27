#!/usr/bin/env python3
"""make_icons.py — рисует иконки приложения из кода.

Зачем рисовать иконку кодом, если есть SVG: конвертеры SVG в PNG
либо тянут за собой тяжёлые зависимости, либо — как встроенный в
macOS qlmanage — добавляют белую рамку и иконка выглядит вмятой.
Здесь нужен только zlib из стандартной библиотеки.

Рисование идёт в 3 раза крупнее итогового размера, потом усредняется:
это даёт гладкие края без библиотеки для сглаживания.

Запуск:
    python3 make_icons.py            # все размеры в static/
    python3 make_icons.py 256        # один размер
"""

from __future__ import annotations

import math
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT_DIR = HERE / "static"

# ─── Палитра (совпадает с градиентами в icon.svg) ─────────────

VIOLET = (124, 77, 255)
CYAN = (38, 198, 218)
WHITE = (255, 255, 255)
BOLT_TOP = (255, 255, 255)
BOLT_BOT = (219, 228, 255)

SS = 3  # суперсэмплинг


# ─── Примитивы в системе координат 0..512 ─────────────────────

def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * max(0.0, min(1.0, t))


def mix(c1, c2, t):
    return tuple(round(lerp(c1[i], c2[i], t)) for i in range(3))


def rounded_rect_hit(x: float, y: float, size: float, radius: float) -> bool:
    """Точка внутри квадрата со скруглёнными углами."""
    r = radius
    cx = min(max(x, r), size - r)
    cy = min(max(y, r), size - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def in_polygon(x: float, y: float, points) -> bool:
    """Точка внутри многоугольника (алгоритм «луч вправо»)."""
    inside = False
    n = len(points)
    for i in range(n):
        x1, y1 = points[i]
        x2, y2 = points[(i + 1) % n]
        if (y1 > y) != (y2 > y):
            t = (y - y1) / (y2 - y1)
            if x < x1 + t * (x2 - x1):
                inside = not inside
    return inside


def ellipse_ring_hit(x: float, y: float, cx: float, cy: float,
                     rx: float, ry: float, angle: float,
                     thickness: float) -> bool:
    """Точка на обводке эллипса, повёрнутого на угол."""
    dx, dy = x - cx, y - cy
    ca, sa = math.cos(-angle), math.sin(-angle)
    ex, ey = dx * ca - dy * sa, dx * sa + dy * ca
    # Расстояние до эллипса в приближении через обратную радиальную проекцию
    scale = math.sqrt((ex / rx) ** 2 + (ey / ry) ** 2)
    if scale == 0:
        return True
    near = (ex / (scale * rx) * rx, ey / (scale * ry) * ry)
    return math.hypot(ex - near[0], ey - near[1]) <= thickness / 2


def circle_hit(x: float, y: float, cx: float, cy: float, r: float) -> bool:
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


# Молния: та же форма, что в icon.svg
BOLT = [
    (296, 96), (164, 288), (248, 288), (216, 416),
    (348, 224), (264, 224),
]
ORBIT_CENTER = (256, 256)
ORBIT_RX, ORBIT_RY = 196, 150
ORBIT_ANGLE = math.radians(-22)
ORBIT_THICK = 10
DOT = (400, 164, 22)


# ─── Рендер ───────────────────────────────────────────────────

def render(size: int, scale: float = 1.0, rounded: bool = True) -> bytes:
    """Рисует иконку и возвращает байты PNG.

    scale < 1 уменьшает рисунок внутри холста — этого требует
    maskable-иконка, у которой важная часть должна уместиться в
    безопасную зону (круг 80% от края), иначе система обрежет
    молнию по диагонали.

    Пиксели считаем с покрытием: цвет усредняем только по тем
    подпикселям, что попали внутрь фигуры, а прозрачность ставим
    по их доле. Иначе край получается тёмным — чёрные пустые
    подпиксели подмешиваются в цвет и портят градиент.
    """
    hi = size * SS
    unit = 512.0 / hi          # один пиксель в координатах модели
    acc = [[[0.0, 0.0, 0.0, 0.0] for _ in range(size)] for _ in range(size)]
    samples = SS * SS

    for py in range(hi):
        y = (py + 0.5) * unit
        for px in range(hi):
            x = (px + 0.5) * unit
            # Всё рисунка масштабируем к центру холста.
            dx, dy = x - 256, y - 256
            ux, uy = 256 + dx * scale, 256 + dy * scale

            if rounded and not rounded_rect_hit(ux, uy, 512, 112):
                continue

            # Фон: диагональный градиент фиолетовый → бирюзовый
            t = (ux + uy) / (2 * 512)
            color = mix(VIOLET, CYAN, t)

            if in_polygon(ux, uy, BOLT):
                # Молния чуть темнее книзу, как в SVG
                color = mix(BOLT_TOP, BOLT_BOT, uy / 512)
            elif ellipse_ring_hit(ux, uy, *ORBIT_CENTER, ORBIT_RX, ORBIT_RY,
                                  ORBIT_ANGLE, ORBIT_THICK):
                color = mix(color, WHITE, 0.30)
            elif circle_hit(ux, uy, *DOT):
                color = mix(WHITE, WHITE, 0.9)

            cell = acc[py // SS][px // SS]
            cell[0] += color[0]
            cell[1] += color[1]
            cell[2] += color[2]
            cell[3] += 1

    rows = []
    for row in acc:
        line = bytearray()
        for cell in row:
            inside = cell[3]
            if not inside:
                line += b"\x00\x00\x00\x00"      # полностью прозрачный
                continue
            line += bytes((
                round(cell[0] / inside),
                round(cell[1] / inside),
                round(cell[2] / inside),
                round(inside / samples * 255),
            ))
        rows.append(bytes(line))
    return encode_png(rows, size, size)


def encode_png(rows, width: int, height: int) -> bytes:
    """Собирает PNG из готовых строк RGBA."""
    raw = b"".join(b"\x00" + row for row in rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


# ─── Запуск ───────────────────────────────────────────────────

def main(argv: list[str]) -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    if len(argv) > 1:
        sizes = [int(argv[1])]
    else:
        sizes = [192, 512]

    for size in sizes:
        normal = OUT_DIR / f"icon-{size}.png"
        normal.write_bytes(render(size))
        print(f"  {normal.name:22} {size}×{size}")

        # maskable: рисунок занимает 80% холста и залит до краёв.
        # Скругления здесь быть не должно — система сама наложит
        # свою маску, и углы ушли бы в прозрачный обрез.
        maskable = OUT_DIR / f"icon-{size}-maskable.png"
        maskable.write_bytes(render(size, scale=0.80, rounded=False))
        print(f"  {maskable.name:22} {size}×{size} (maskable)")

    print(f"\nГотово: {OUT_DIR}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
