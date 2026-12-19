#!/usr/bin/env python3
"""Normaliza timestamps LRC incrustados: [00:61.97] -> [01:01.97].

Algunos archivos de Spotify/SpotiFLAC traen la letra sincronizada con los
segundos sin acarrear a minutos: el campo de segundos crece 60, 61, ...,
120, ... Los reproductores estrictos (AIMP, radios de coche) colocan esas
lineas mal porque leen mm:ss y descartan o truncan el exceso.

Solo se reescriben las marcas con segundos >= 60; el resto de la letra queda
byte a byte igual. El tamano de la etiqueta no cambia: si la letra encoge se
rellena con saltos de linea al final, asi que el archivo conserva su inodo
(los enlaces duros se corrigen una sola vez y no se rompen).

Uso:
    fix-lrc-timestamps.py RUTA...              # simula, no escribe
    fix-lrc-timestamps.py RUTA... --apply      # escribe
    fix-lrc-timestamps.py RUTA... --apply --log cambios.json

Soporta: m4a/mp4 (atomo (c)lyr), mp3 (marco USLT, UTF-16 o UTF-8) y .lrc.
FLAC/OGG no se tocan (se avisa). Solo biblioteca estandar.
"""

from __future__ import annotations

import json
import re
import struct
import sys
from pathlib import Path

STAMP = re.compile(r"\[(\d{1,3}):(\d{1,3})(?:([.:])(\d{1,3}))?\]")
AUDIO = {".m4a", ".mp4", ".mp3"}
OTHER = {".flac", ".ogg", ".opus"}


def normalize(text: str):
    """Devuelve (texto_nuevo, [cambios]) conservando la longitud en caracteres."""
    changes = []

    def repl(m):
        mm, ss, sep, frac = m.group(1), m.group(2), m.group(3), m.group(4)
        if int(ss) < 60:
            return m.group(0)  # marca valida: intacta
        width = len(frac) if frac else 0
        frac_ms = int(frac.ljust(3, "0")) if frac else 0
        total = (int(mm) * 60 + int(ss)) * 1000 + frac_ms
        new_m, rem = divmod(total, 60000)
        new_s = rem // 1000
        new_frac = (rem % 1000) // (10 ** (3 - width)) if width else 0
        if new_m > 99:
            return m.group(0)
        out = f"[{new_m:0{len(mm)}d}:{new_s:02d}"
        if width:
            out += f"{sep}{new_frac:0{width}d}"
        out += "]"
        changes.append((m.group(0), out))
        return out

    return STAMP.sub(repl, text), changes


# ------------------------------------------------------------------ m4a/mp4
def m4a_span(data: bytes):
    """(inicio, fin) del texto dentro del atomo (c)lyr, o None."""
    i = data.find(b"\xa9lyr")
    while i != -1:
        if i >= 4:
            size = struct.unpack(">I", data[i - 4 : i])[0]
            d = i + 4
            if 8 <= size <= len(data) - (i - 4) and data[d + 4 : d + 8] == b"data":
                dsize = struct.unpack(">I", data[d : d + 4])[0]
                start = d + 16  # 8 cabecera + 4 version/flags + 4 locale
                return start, start + dsize - 16
        i = data.find(b"\xa9lyr", i + 1)
    return None


# ---------------------------------------------------------------------- mp3
def id3_uslt(data: bytes):
    """(inicio, fin, encoding) del texto del primer USLT, o None."""
    if data[:3] != b"ID3":
        return None
    size = (data[6] << 21) | (data[7] << 14) | (data[8] << 7) | data[9]
    pos, end = 10, 10 + size
    while pos + 10 <= end:
        fid = data[pos : pos + 4]
        if not fid.strip(b"\x00"):
            break
        fsz = int.from_bytes(data[pos + 4 : pos + 8], "big")
        if fid == b"USLT" and fsz > 4:
            frame = data[pos + 10 : pos + 10 + fsz]
            enc = frame[0]
            p = 4  # encoding + idioma
            if enc in (1, 2):
                while p + 1 < len(frame) and frame[p : p + 2] != b"\x00\x00":
                    p += 2
                p += 2
            else:
                while p < len(frame) and frame[p] != 0:
                    p += 1
                p += 1
            if p < len(frame):
                return pos + 10 + p, pos + 10 + fsz, enc
        pos += 10 + fsz
    return None


def decode_field(raw: bytes, enc: int | None):
    """(texto, codec, bom) para poder reescribir con la misma codificacion."""
    if enc is None:  # m4a y .lrc: UTF-8
        return raw.decode("utf-8", "surrogateescape"), "utf-8-surrogate", b""
    if enc == 0:
        return raw.decode("latin-1"), "latin-1", b""
    if enc == 3:
        return raw.decode("utf-8", "surrogateescape"), "utf-8-surrogate", b""
    if raw[:2] == b"\xff\xfe":
        body, bom, codec = raw[2:], raw[:2], "utf-16-le"
    elif raw[:2] == b"\xfe\xff":
        body, bom, codec = raw[2:], raw[:2], "utf-16-be"
    else:
        bom, body = b"", raw
        codec = "utf-16-le" if enc == 1 else "utf-16-be"
    return body.decode(codec, "surrogatepass"), codec, bom


def encode_field(text: str, codec: str, bom: bytes, pad_bytes: int) -> bytes:
    if codec == "utf-8-surrogate":
        codec = "utf-8"
        unit = 1
    elif codec in ("utf-16-le", "utf-16-be"):
        unit = 2
    else:
        unit = 1
    pad = "\n" * (pad_bytes // unit) if pad_bytes else ""
    return bom + (text + pad).encode(codec, "surrogateescape" if unit == 1 else "surrogatepass")


# ---------------------------------------------------------------------- main
def process(p: Path, apply: bool, log: list):
    data = p.read_bytes()
    enc = None
    if p.suffix.lower() in {".m4a", ".mp4"}:
        span = m4a_span(data)
    elif p.suffix.lower() == ".mp3":
        hit = id3_uslt(data)
        span = (hit[0], hit[1]) if hit else None
        enc = hit[2] if hit else None
    else:  # .lrc
        span = (0, len(data))
    if not span:
        return 0

    raw = data[span[0] : span[1]]
    text, codec, bom = decode_field(raw, enc)
    if "[" not in text:
        return 0
    new, changes = normalize(text)
    if not changes:
        return 0

    plain = encode_field(new, codec, bom, 0)
    pad = len(raw) - len(plain)
    if pad < 0:
        print(f"SALTADO (creceria { -pad } bytes)  {p}")
        return None
    new_raw = encode_field(new, codec, bom, pad)
    if len(new_raw) != len(raw):
        print(f"SALTADO (relleno imposible)  {p}")
        return None

    if apply:
        with p.open("r+b") as fh:
            fh.seek(span[0])
            fh.write(new_raw)

    log.append({"file": str(p), "cambios": len(changes), "muestra": changes[:8]})
    print(f"{'OK ' if apply else 'DRY'}  {len(changes):3d} marcas  {p.name}")
    return len(changes)


def main(argv):
    apply = "--apply" in argv
    logpath = None
    skip = set()
    if "--log" in argv:
        logpath = Path(argv[argv.index("--log") + 1])
        skip = {"--log", str(logpath)}
    roots = [Path(a) for a in argv[1:] if not a.startswith("--") and a not in skip]

    targets, others = [], []
    for r in roots:
        found = [p for p in r.rglob("*")] if r.is_dir() else ([r] if r.exists() else [])
        for p in found:
            ext = p.suffix.lower()
            if ext in AUDIO or ext == ".lrc":
                targets.append(p)
            elif ext in OTHER:
                others.append(p)

    log, total = [], 0
    for p in targets:
        n = process(p, apply, log)
        if n:
            total += n
    if others:
        print(f"\nAviso: {len(others)} archivos FLAC/OGG sin tocar (no soportados).")
    print(
        f"\n{'APLICADO' if apply else 'SIMULACION'}: {total} marcas en {len(log)} "
        f"archivos de {len(targets)} revisados"
    )
    if logpath and log:
        logpath.parent.mkdir(parents=True, exist_ok=True)
        logpath.write_text(json.dumps(log, ensure_ascii=False, indent=1), encoding="utf-8")
        print("registro:", logpath)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
