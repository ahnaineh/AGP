"""Writes apps/agp/test/fixtures/tiny_width8.onnx without third-party packages.

The graph maps input_ids [batch, sequence] to last_hidden_state
[batch, sequence, 8], where hidden[t][k] = input_ids[t] * (k + 1).
It exercises native widths other than 384 and contains no model weights.
Usage: python3 -I tool/tiny_onnx.py test/fixtures/tiny_width8.onnx
"""
import struct
import sys


def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        out.append(b | (0x80 if n else 0))
        if not n:
            return bytes(out)


def field(number, wire, payload):
    key = varint(number << 3 | wire)
    if wire == 0:
        return key + varint(payload)
    if isinstance(payload, str):
        payload = payload.encode()
    return key + varint(len(payload)) + payload


def value_info(name, elem_type, dims):
    shape = b"".join(
        field(1, 2, field(2, 2, d) if isinstance(d, str) else field(1, 0, d))
        for d in dims
    )
    tensor = field(1, 0, elem_type) + field(2, 2, shape)
    return field(1, 2, name) + field(2, 2, field(1, 2, tensor))


def node(op, inputs, outputs, attributes=b""):
    return (
        b"".join(field(1, 2, i) for i in inputs)
        + b"".join(field(2, 2, o) for o in outputs)
        + field(4, 2, op)
        + attributes
    )


WIDTH = 8
FLOAT, INT64 = 1, 7
cast_to_float = field(5, 2, field(1, 2, "to") + field(3, 0, FLOAT) + field(20, 0, 2))
axes = field(1, 0, 1) + field(2, 0, INT64) + field(8, 2, "axes") + field(
    9, 2, struct.pack("<q", 2)
)
scale = field(1, 0, WIDTH) + field(2, 0, FLOAT) + field(8, 2, "scale") + field(
    9, 2, struct.pack(f"<{WIDTH}f", *range(1, WIDTH + 1))
)
graph = (
    field(1, 2, node("Cast", ["input_ids"], ["ids"], cast_to_float))
    + field(1, 2, node("Unsqueeze", ["ids", "axes"], ["column"]))
    + field(1, 2, node("Mul", ["column", "scale"], ["last_hidden_state"]))
    + field(2, 2, "tiny_width8")
    + field(5, 2, axes)
    + field(5, 2, scale)
    + field(11, 2, value_info("input_ids", INT64, ["batch", "sequence"]))
    + field(11, 2, value_info("attention_mask", INT64, ["batch", "sequence"]))
    + field(
        12, 2, value_info("last_hidden_state", FLOAT, ["batch", "sequence", WIDTH])
    )
)
model = field(1, 0, 8) + field(7, 2, graph) + field(8, 2, field(2, 0, 13))
with open(sys.argv[1], "wb") as out:
    out.write(model)
