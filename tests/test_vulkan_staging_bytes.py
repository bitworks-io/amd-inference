import json
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "tools" / "vulkan-staging-bytes.py"
CATALOG_PATH = ROOT / "config" / "catalog.json"

F32, F16, Q6_K, Q4_K = 0, 1, 14, 12
EXPECTED = {
    "qwen3.5-9b-q4-k-m": 834355200,
    "qwen3.5-4b-iq4-xs": 521472000,
    "qwen3.5-2b-q6-k": 417177600,
}


def gstr(text):
    raw = text.encode("utf-8")
    return struct.pack("<Q", len(raw)) + raw


def kv_string(key, value):
    return gstr(key) + struct.pack("<I", 8) + gstr(value)


def kv_u32(key, value):
    return gstr(key) + struct.pack("<I", 4) + struct.pack("<I", value)


def kv_string_array(key, values):
    body = struct.pack("<IQ", 8, len(values)) + b"".join(gstr(v) for v in values)
    return gstr(key) + struct.pack("<I", 9) + body


def kv_nested_array(key):
    inner = struct.pack("<IQ", 4, 2) + struct.pack("<II", 1, 2)
    body = struct.pack("<IQ", 9, 2) + inner + inner
    return gstr(key) + struct.pack("<I", 9) + body


def tensor_info(name, dims, ttype, offset=0):
    return gstr(name) + struct.pack("<I", len(dims)) + b"".join(struct.pack("<Q", d) for d in dims) + struct.pack("<IQ", ttype, offset)


def gguf(tensors, kvs=(), version=3, magic=b"GGUF", declared_count=None):
    count = len(tensors) if declared_count is None else declared_count
    head = magic + struct.pack("<IQQ", version, count, len(kvs))
    return head + b"".join(kvs) + b"".join(tensor_info(*t) for t in tensors)


class ToolCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_tool(self, data, name="m.gguf"):
        path = Path(self.tmp.name) / name
        path.write_bytes(data)
        return subprocess.run([sys.executable, "-I", str(TOOL), str(path)], capture_output=True, text=True)

    def ok(self, data):
        result = self.run_tool(data)
        self.assertEqual(0, result.returncode, result.stderr)
        return json.loads(result.stdout)

    def refused(self, data):
        result = self.run_tool(data)
        self.assertNotEqual(0, result.returncode)
        self.assertEqual("", result.stdout)
        self.assertNotEqual("", result.stderr.strip())


class ComputeTests(ToolCase):
    def test_untied_output_weight_is_the_largest_uploaded(self):
        out = self.ok(gguf([
            ("token_embd.weight", [256, 100], Q4_K),
            ("blk.0.attn_q.weight", [256, 10], Q4_K),
            ("output.weight", [512, 1000], Q6_K),
        ]))
        self.assertEqual(512 // 256 * 210 * 1000, out["vulkanStagingBytes"])
        self.assertEqual("output.weight", out["tensor"])
        self.assertFalse(out["tiedOutput"])
        self.assertEqual(3, out["ggufVersion"])
        self.assertEqual(3, out["tensorCount"])

    def test_tied_embeddings_count_the_duplicated_token_embd(self):
        out = self.ok(gguf([
            ("token_embd.weight", [512, 1000], Q6_K),
            ("blk.0.ffn_down.weight", [256, 10], Q4_K),
        ]))
        self.assertEqual(512 // 256 * 210 * 1000, out["vulkanStagingBytes"])
        self.assertEqual("token_embd.weight", out["tensor"])
        self.assertTrue(out["tiedOutput"])

    def test_token_embd_larger_than_output_stays_on_the_cpu(self):
        out = self.ok(gguf([
            ("token_embd.weight", [256, 100000], F16),
            ("output.weight", [256, 1000], F16),
            ("blk.0.attn_q.weight", [256, 10], F16),
        ]))
        self.assertEqual(256 * 1000 * 2, out["vulkanStagingBytes"])
        self.assertEqual("output.weight", out["tensor"])
        self.assertFalse(out["tiedOutput"])

    def test_other_input_layer_tensors_stay_on_the_cpu(self):
        out = self.ok(gguf([
            ("token_embd.weight", [256, 10], F32),
            ("token_types.weight", [256, 100000], F32),
            ("position_embd.weight", [256, 100000], F32),
            ("output.weight", [256, 50], F32),
        ]))
        self.assertEqual(256 * 50 * 4, out["vulkanStagingBytes"])

    def test_kv_with_string_array_nested_array_and_alignment(self):
        kvs = [
            kv_string("general.architecture", "qwen35"),
            kv_u32("general.alignment", 64),
            kv_string_array("tokenizer.ggml.tokens", ["a", "bb", "é"]),
            kv_nested_array("x.nested"),
        ]
        out = self.ok(gguf([("output.weight", [32, 4], 8)], kvs=kvs))
        self.assertEqual(32 // 32 * 34 * 4, out["vulkanStagingBytes"])

    def test_version_2_is_accepted(self):
        out = self.ok(gguf([("output.weight", [32, 4], 8)], version=2))
        self.assertEqual(2, out["ggufVersion"])

    def test_header_prefix_only_input_is_enough(self):
        data = gguf([("output.weight", [256, 8], Q4_K)]) + b"\x00" * 7
        self.assertEqual(256 // 256 * 144 * 8, self.ok(data)["vulkanStagingBytes"])


class FailClosedTests(ToolCase):
    def test_bad_magic(self):
        self.refused(gguf([("output.weight", [32, 4], 8)], magic=b"GGUX"))

    def test_unsupported_version(self):
        self.refused(gguf([("output.weight", [32, 4], 8)], version=1))
        self.refused(gguf([("output.weight", [32, 4], 8)], version=4))

    def test_truncated_before_the_tensor_table_ends(self):
        data = gguf([("a.weight", [32, 4], 8), ("output.weight", [32, 4], 8)])
        self.refused(data[:-5])
        self.refused(data[:10])
        self.refused(b"")

    def test_tensor_count_larger_than_present(self):
        self.refused(gguf([("output.weight", [32, 4], 8)], declared_count=2))

    def test_unknown_tensor_type(self):
        self.refused(gguf([("output.weight", [32, 4], 999)]))

    def test_non_divisible_dims(self):
        self.refused(gguf([("output.weight", [100, 4], Q4_K)]))

    def test_zero_tensors(self):
        self.refused(gguf([]))

    def test_no_uploaded_tensor(self):
        self.refused(gguf([("position_embd.weight", [32, 4], 8)]))

    def test_missing_argument_and_missing_file(self):
        result = subprocess.run([sys.executable, "-I", str(TOOL)], capture_output=True, text=True)
        self.assertNotEqual(0, result.returncode)
        self.assertEqual("", result.stdout)
        result = subprocess.run([sys.executable, "-I", str(TOOL), str(Path(self.tmp.name) / "absent.gguf")], capture_output=True, text=True)
        self.assertNotEqual(0, result.returncode)
        self.assertEqual("", result.stdout)


class CatalogFieldTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.models = json.loads(CATALOG_PATH.read_bytes())["models"]

    def test_every_vulkan_staging_bytes_is_a_positive_int_within_the_file_size(self):
        for model in self.models:
            if "vulkanStagingBytes" not in model:
                continue
            value = model["vulkanStagingBytes"]
            self.assertIs(int, type(value), model["id"])
            self.assertGreater(value, 0, model["id"])
            self.assertLessEqual(value, model["sizeBytes"], model["id"])

    def test_the_three_measured_models_carry_exactly_the_derived_values(self):
        by_id = {m["id"]: m for m in self.models}
        for model_id, expected in EXPECTED.items():
            self.assertEqual(expected, by_id[model_id].get("vulkanStagingBytes"), model_id)

    def test_no_other_model_carries_the_field(self):
        extra = sorted(m["id"] for m in self.models if "vulkanStagingBytes" in m and m["id"] not in EXPECTED)
        self.assertEqual([], extra)


if __name__ == "__main__":
    unittest.main()
