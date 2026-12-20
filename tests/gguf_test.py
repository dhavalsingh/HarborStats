"""Synthetic GGUF directory checks. Run with PYTHONPATH=. python3 tests/gguf_test.py."""
import io
import struct
import unittest

from gguf import directory


def text(value):
    return struct.pack("<Q", len(value)) + value


class MetadataOnly(io.BytesIO):
    def read(self, length=-1):
        for start, end in self.forbidden:
            if self.tell() < end and self.tell() + length > start:
                raise AssertionError("Read private string or tensor data")
        return super().read(length)


def fixture(code=12):
    blob = struct.pack("<4sIQQ", b"GGUF", 3, 1, 4)
    blob += text(b"general.architecture") + struct.pack("<I", 8) + text(b"demo")
    blob += text(b"demo.block_count") + struct.pack("<II", 4, 2)
    blob += text(b"tokenizer.chat_template") + struct.pack("<I", 8) + text(b"hidden")
    blob += text(b"tokenizer.ggml.tokens") + struct.pack("<IIQ", 9, 8, 1) + text(b"secret")
    blob += text(b"blk.1.attn_q.weight") + struct.pack("<IQQIQ", 2, 256, 2, code, 0)
    blob += bytes(-len(blob) % 32)
    file = MetadataOnly(blob + bytes(420))
    file.forbidden = [(blob.index(s), blob.index(s) + len(s)) for s in (b"hidden", b"secret")]
    file.forbidden.append((len(blob), len(blob) + 420))
    return file


class DirectoryTest(unittest.TestCase):
    def test_directory_only(self):
        result = directory(fixture())
        self.assertEqual(result["layers"], 2)
        self.assertIsNone(result["keyLength"])
        self.assertEqual(result["tensors"], [
            dict(name="blk.1.attn_q.weight", layer=1, quant="Q4_K", shape=[256, 2], bytes=288)])
        self.assertEqual(directory(fixture(14))["tensors"][0]["bytes"], 420)
        self.assertIsNone(directory(fixture(999))["tensors"][0]["bytes"])

    def test_partial_download(self):
        file = fixture(14)
        file.truncate(len(file.getvalue()) - 1)
        with self.assertRaises(ValueError):
            directory(file)


if __name__ == "__main__":
    unittest.main()
