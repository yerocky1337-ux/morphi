#!/usr/bin/env python3
"""Compare 8-bit, non-interlaced PNG screenshots in their encoded color space."""
import argparse
import struct
import sys
import zlib
from pathlib import Path


def decode(path):
    raw = Path(path).read_bytes()
    if not raw.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("invalid PNG signature")
    pos = 8
    compressed = bytearray()
    header = None
    palette = transparency = b""
    while True:
        size, tag = struct.unpack_from(">I4s", raw, pos)
        end = pos + 8 + size
        crc, = struct.unpack_from(">I", raw, end)
        if zlib.crc32(raw[pos + 4:end]) != crc:
            raise ValueError("bad PNG CRC")
        chunk = raw[pos + 8:end]
        pos = end + 4
        if tag == b"IHDR":
            if header or pos != 33:
                raise ValueError("invalid IHDR")
            header = struct.unpack(">IIBBBBB", chunk)
        elif tag == b"PLTE":
            palette = chunk
        elif tag == b"tRNS":
            transparency = chunk
        elif tag == b"IDAT":
            compressed.extend(chunk)
        elif tag == b"IEND":
            break
        elif tag == b"acTL" or tag[:1].isupper():
            raise ValueError("unsupported PNG chunk")
    if not header:
        raise ValueError("missing IHDR")
    width, height, depth, kind, compression, filtering, interlace = header
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(kind)
    if (depth != 8 or compression or filtering or interlace or not channels
            or not width or not height or width * height > 40_000_000):
        raise ValueError("unsupported PNG format or dimensions")
    stride = width * channels
    expected = (stride + 1) * height
    decoder = zlib.decompressobj()
    data = decoder.decompress(compressed, expected + 1)
    if len(data) != expected or not decoder.eof or decoder.unused_data:
        raise ValueError("invalid PNG data length")
    if transparency and kind != 3:
        if kind not in (0, 2) or len(transparency) != 2 * channels:
            raise ValueError("invalid transparency")
        transparency = bytes(struct.unpack(">" + "H" * channels, transparency))
    pixels = bytearray()
    previous = bytearray(stride)
    for start in range(0, expected, stride + 1):
        mode = data[start]
        row = bytearray(data[start + 1:start + 1 + stride])
        if mode > 4:
            raise ValueError("invalid PNG filter")
        if mode:
            for i, value in enumerate(row):
                left = row[i - channels] if i >= channels else 0
                above = previous[i]
                if mode == 1:
                    predict = left
                elif mode == 2:
                    predict = above
                elif mode == 3:
                    predict = (left + above) // 2
                else:
                    corner = previous[i - channels] if i >= channels else 0
                    p = left + above - corner
                    a, b, c = abs(p - left), abs(p - above), abs(p - corner)
                    predict = left if a <= b and a <= c else above if b <= c else corner
                row[i] = (value + predict) & 255
        previous = row
        if kind == 6:
            pixels.extend(row)
            continue
        for i in range(0, stride, channels):
            sample = row[i:i + channels]
            if kind == 3:
                index = sample[0]
                rgb = palette[index * 3:index * 3 + 3]
                if len(rgb) != 3:
                    raise ValueError("missing palette entry")
                alpha = transparency[index] if index < len(transparency) else 255
            else:
                rgb = sample if kind == 2 else sample[:1] * 3
                alpha = sample[1] if kind == 4 else 0 if sample == transparency else 255
            pixels.extend(rgb)
            pixels.append(alpha)
    return (width, height), pixels


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline")
    parser.add_argument("actual")
    parser.add_argument("--tolerance", type=int, default=0, help="allowed absolute channel delta (0..255)")
    parser.add_argument("--max-diff-ratio", type=float, default=0, help="allowed fraction of differing pixels")
    args = parser.parse_args()
    if not 0 <= args.tolerance <= 255 or not 0 <= args.max_diff_ratio <= 1:
        raise ValueError("invalid tolerance or ratio")
    size, left = decode(args.baseline)
    other, right = decode(args.actual)
    if size != other:
        raise ValueError(f"size mismatch {size} vs {other}")
    changed = peak = 0
    total = len(left) // 4
    if left != right:
        for i in range(0, len(left), 4):
            if left[i:i+4] != right[i:i+4]:
                delta = max(abs(left[j] - right[j]) for j in range(i, i + 4))
                changed += delta > args.tolerance
                peak = max(peak, delta)
    print(f"{size[0]}x{size[1]} diff={changed}/{total} ({changed/total:.4%}) max_delta={peak}")
    return int(changed / total > args.max_diff_ratio)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, struct.error, zlib.error) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
