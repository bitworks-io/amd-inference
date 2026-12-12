#!/usr/bin/env python3
"""Compute the Vulkan staging-buffer size of a GGUF model: the byte size of the largest tensor llama.cpp uploads to the GPU.

With the Vulkan Resizable-BAR mitigation on, llama.cpp uploads every GPU weight tensor through one host-visible staging buffer that grows to
the largest single uploaded tensor and stays allocated. The result is the value for the optional config/catalog.json model field
vulkanStagingBytes.

Placement (llama.cpp with --n-gpu-layers all): the input layer stays on the CPU, so token_embd.weight, token_types.weight and
position_embd.weight are not uploaded; every other tensor is. A model without output.weight (tied embeddings) gets a GPU output layer that
duplicates token_embd.weight, so that tensor's size is uploaded too.

Usage: python3 tools/vulkan-staging-bytes.py <path-to-gguf-or-header-prefix>
Prints one JSON object. Only the header is read, so a file cut after the tensor-info table works. Any malformed or unsupported input exits
non-zero with a message on stderr and prints no number.
"""
import json
import struct
import sys

# ggml type id -> (elements per block, bytes per block)
TYPES = {
    0: (1, 4), 1: (1, 2), 2: (32, 18), 3: (32, 20), 6: (32, 22), 7: (32, 24), 8: (32, 34), 9: (32, 36),
    10: (256, 84), 11: (256, 110), 12: (256, 144), 13: (256, 176), 14: (256, 210), 15: (256, 292),
    16: (256, 66), 17: (256, 74), 18: (256, 98), 19: (256, 50), 20: (32, 18), 21: (256, 110), 22: (256, 82),
    23: (256, 136), 24: (1, 1), 25: (1, 2), 26: (1, 4), 27: (1, 8), 28: (1, 8), 29: (256, 56), 30: (1, 2),
    34: (256, 54), 35: (256, 66), 39: (32, 17),
}
# GGUF metadata value type id -> struct format of a scalar
SCALARS = {0: "<B", 1: "<b", 2: "<H", 3: "<h", 4: "<I", 5: "<i", 6: "<f", 7: "<?", 10: "<Q", 11: "<q", 12: "<d"}
STRING, ARRAY = 8, 9
CPU_INPUT_TENSORS = ("token_embd.weight", "token_types.weight", "position_embd.weight")
MAX_ARRAY_DEPTH = 8
MAX_HEADER_BYTES = 256 * 1024 * 1024


class GgufError(Exception):
    pass


class Reader:
    def __init__(self, data):
        self.data = data
        self.pos = 0

    def take(self, count):
        end = self.pos + count
        if count < 0 or end > len(self.data):
            raise GgufError("input is truncated before the tensor table ends")
        chunk = self.data[self.pos:end]
        self.pos = end
        return chunk

    def unpack(self, fmt):
        return struct.unpack(fmt, self.take(struct.calcsize(fmt)))[0]

    def string(self):
        length = self.unpack("<Q")
        try:
            return self.take(length).decode("utf-8")
        except UnicodeDecodeError:
            raise GgufError("a string in the header is not valid UTF-8")


def skip_value(reader, value_type, depth=0):
    if value_type in SCALARS:
        reader.take(struct.calcsize(SCALARS[value_type]))
    elif value_type == STRING:
        reader.string()
    elif value_type == ARRAY:
        if depth >= MAX_ARRAY_DEPTH:
            raise GgufError("metadata arrays are nested too deeply")
        element_type = reader.unpack("<I")
        count = reader.unpack("<Q")
        if element_type in SCALARS:
            reader.take(count * struct.calcsize(SCALARS[element_type]))
        else:
            for _ in range(count):
                skip_value(reader, element_type, depth + 1)
    else:
        raise GgufError(f"unknown metadata value type {value_type}")


def tensor_bytes(name, dims, ttype):
    if ttype not in TYPES:
        raise GgufError(f"tensor {name!r} has unknown type {ttype}")
    block_elems, block_bytes = TYPES[ttype]
    if not dims or dims[0] % block_elems != 0:
        raise GgufError(f"tensor {name!r} first dimension is not a multiple of the type block size {block_elems}")
    elements = 1
    for dim in dims:
        elements *= dim
    return elements // block_elems * block_bytes


def compute(data):
    reader = Reader(data)
    if reader.take(4) != b"GGUF":
        raise GgufError("not a GGUF file (bad magic)")
    version = reader.unpack("<I")
    if version not in (2, 3):
        raise GgufError(f"unsupported GGUF version {version}")
    tensor_count = reader.unpack("<Q")
    kv_count = reader.unpack("<Q")
    if tensor_count == 0:
        raise GgufError("the file declares no tensors")
    for _ in range(kv_count):
        reader.string()
        skip_value(reader, reader.unpack("<I"))
    sizes = {}
    for _ in range(tensor_count):
        name = reader.string()
        n_dims = reader.unpack("<I")
        if n_dims > 8:
            raise GgufError(f"tensor {name!r} has an implausible dimension count {n_dims}")
        dims = [reader.unpack("<Q") for _ in range(n_dims)]
        ttype = reader.unpack("<I")
        reader.unpack("<Q")  # data offset, not needed
        sizes[name] = tensor_bytes(name, dims, ttype)
    uploaded = {name: size for name, size in sizes.items() if name not in CPU_INPUT_TENSORS}
    tied = "output.weight" not in sizes
    if tied:
        if "token_embd.weight" not in sizes:
            raise GgufError("tied embeddings expected but token_embd.weight is absent")
        uploaded["token_embd.weight"] = sizes["token_embd.weight"]
    if not uploaded:
        raise GgufError("no tensor is uploaded to the GPU")
    # Largest size wins; the lexicographically smallest name breaks a tie so the output is deterministic.
    name = min(uploaded, key=lambda n: (-uploaded[n], n))
    return {"vulkanStagingBytes": uploaded[name], "tensor": name, "tiedOutput": tied, "ggufVersion": version, "tensorCount": tensor_count}


def main(argv):
    if len(argv) != 2:
        print("usage: vulkan-staging-bytes.py <path-to-gguf-or-header-prefix>", file=sys.stderr)
        return 2
    try:
        with open(argv[1], "rb") as handle:
            data = handle.read(MAX_HEADER_BYTES)  # the header only; a full model file is never read whole
        result = compute(data)
    except (GgufError, OSError, struct.error, OverflowError, MemoryError) as error:
        print(f"vulkan-staging-bytes: {error}", file=sys.stderr)
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
