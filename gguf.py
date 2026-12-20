"""Read a little-endian GGUF v2/v3 directory without loading model data."""
import json
import math
import os
import re
import stat
import struct
import sys

# GGML type number -> (encoding, elements per block, bytes per block).
# Source: ggml-org/llama.cpp, gguf-py/gguf/constants.py, GGML_QUANT_SIZES.
TYPES = {
    0: ("F32", 1, 4), 1: ("F16", 1, 2), 30: ("BF16", 1, 2),
    2: ("Q4_0", 32, 18), 3: ("Q4_1", 32, 20),
    6: ("Q5_0", 32, 22), 7: ("Q5_1", 32, 24),
    8: ("Q8_0", 32, 34), 9: ("Q8_1", 32, 36),
    10: ("Q2_K", 256, 84), 11: ("Q3_K", 256, 110),
    12: ("Q4_K", 256, 144), 13: ("Q5_K", 256, 176),
    14: ("Q6_K", 256, 210), 15: ("Q8_K", 256, 292),
}
SCALARS = {0: "B", 1: "b", 2: "H", 3: "h", 4: "I", 5: "i", 6: "f",
           7: "?", 10: "Q", 11: "q", 12: "d"}


def directory(file):
    def number(fmt):
        return struct.unpack("<" + fmt, file.read(struct.calcsize("<" + fmt)))[0]

    def name(limit):
        length = number("Q")
        if not 0 < length <= limit:
            raise ValueError
        value = file.read(length)
        if len(value) != length or not re.fullmatch(rb"[A-Za-z0-9_.-]+", value):
            raise ValueError
        return value.decode("ascii")

    # Skip string payloads, including tokenizer and chat template metadata.
    def skip(kind, count):
        if count > 2_000_000:
            raise ValueError
        if kind == 8:
            for _ in range(count):
                file.seek(number("Q"), os.SEEK_CUR)
        else:
            file.seek(struct.calcsize("<" + SCALARS[kind]) * count, os.SEEK_CUR)

    if file.read(4) != b"GGUF" or number("I") not in (2, 3):
        raise ValueError
    tensors, fields = number("Q"), number("Q")
    if not 0 < tensors <= 16384 or fields > 16384:
        raise ValueError
    metadata = {}
    for _ in range(fields):
        key, kind = name(1024), number("I")
        if kind == 9:
            skip(number("I"), number("Q"))
        elif kind == 8 and key == "general.architecture":
            metadata[key] = name(64)
        elif kind in (0, 2, 4, 10):
            metadata[key] = number(SCALARS[kind])
        else:
            skip(kind, 1)

    architecture = metadata["general.architecture"]
    def field(key):
        return metadata.get(architecture + "." + key)

    layers = field("block_count")
    if not layers or layers > 4096:
        raise ValueError
    rows = []
    end = 0
    for _ in range(tensors):
        label, rank = name(128), number("I")
        if rank not in range(1, 5):
            raise ValueError
        shape = [number("Q") for _ in range(rank)]
        if not all(0 < n <= 2**32 for n in shape):
            raise ValueError
        code, offset = number("I"), number("Q")
        encoding, block, size = TYPES.get(code, (f"Type {code}", 1, None))
        if shape[0] % block:
            raise ValueError
        length = math.prod(shape) // block * size if size else None
        end = max(end, offset + (length or 1))
        match = re.match(r"blk\.([0-9]+)\.", label)
        layer = int(match[1]) if match else None
        if layer is not None and layer >= layers:
            raise ValueError
        rows.append(dict(name=label, shape=shape, quant=encoding, bytes=length, layer=layer))

    alignment = metadata.get("general.alignment", 32)
    if not alignment or alignment & (alignment - 1):
        raise ValueError
    start = (file.tell() + alignment - 1) // alignment * alignment
    if start + end > file.seek(0, os.SEEK_END):
        raise ValueError
    return dict(architecture=architecture, layers=layers, kvHeads=field("attention.head_count_kv"),
                keyLength=field("attention.key_length"), valueLength=field("attention.value_length"),
                context=field("context_length"), tensors=rows)


if __name__ == "__main__":
    try:
        path = os.path.expanduser(sys.argv[1])
        if not path.lower().endswith(".gguf") or not stat.S_ISREG(os.stat(path).st_mode):
            raise ValueError
        with open(path, "rb", buffering=0) as source:
            print(json.dumps(directory(source), separators=(",", ":")))
    except (OSError, ValueError, OverflowError, KeyError, IndexError, struct.error):
        sys.exit("GGUF metadata unavailable")
