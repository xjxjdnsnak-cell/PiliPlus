"""Offline, UTF-8 JSON-lines worker for the Windows comment panel."""

import hashlib
import json
import math
import os
import re
import sys
from functools import lru_cache
from pathlib import Path

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer

ROOT = Path(__file__).resolve().parent / "model"
MENTION = re.compile(r"@[^\s:：,，。!！?？\[\]【】]+")
PREFIX = re.compile(r"^回复\s*(?=@)")
BRACKETS = re.compile(r"\[[^\]]*\]")


class Detector:
    def __init__(self):
        meta = json.loads((ROOT / "manifest.json").read_text("utf-8"))
        for name, digest in meta["files"].items():
            if hashlib.sha256((ROOT / name).read_bytes()).hexdigest() != digest:
                raise ValueError(f"Corrupt model file: {name}")
        self.mask = re.compile(meta["mention_pattern"])
        self.replacement = meta["mention_replacement"]
        self.threshold = meta["threshold"]
        pre = json.loads((ROOT / "preprocess.json").read_text("utf-8"))
        self.space = {n: " " for n in pre["space_points"]}
        emotes = json.loads((ROOT / "known_bilibili_emotes.json").read_text("utf-8"))
        self.emotes = {self.normalize(e) for e in emotes["tokens"]}
        self.tokenizer = Tokenizer.from_file(os.fspath(ROOT / "tokenizer.json"))
        self.tokenizer.enable_truncation(meta["max_length"])
        options = ort.SessionOptions()
        options.intra_op_num_threads = 2
        options.inter_op_num_threads = 1
        self.session = ort.InferenceSession(
            os.fspath(ROOT / "tb-hard-perchannel-qint8.onnx"), options,
            providers=["CPUExecutionProvider"],
        )

    def normalize(self, text):
        return " ".join(text.translate(self.space).split())

    @lru_cache(maxsize=1024)
    def hit(self, text):
        normalized = self.normalize(text)
        if not normalized:
            return None
        if MENTION.search(normalized):
            rest = MENTION.sub("", PREFIX.sub("", normalized))
            rest = BRACKETS.sub(lambda m: "" if m[0] in self.emotes else m[0], rest)
            if not any(c.isalnum() for c in rest):
                return None
        encoded = self.tokenizer.encode(self.mask.sub(self.replacement, text))
        inputs = {
            k: np.asarray([v], dtype=np.int64)
            for k, v in (("input_ids", encoded.ids), ("attention_mask", encoded.attention_mask),
                         ("token_type_ids", encoded.type_ids))
        }
        a, b = map(float, self.session.run(["logits"], inputs)[0][0])
        score = 1.0 / (1.0 + math.exp(a - b))
        return score if score >= self.threshold else None


def main():
    detector = Detector()
    for line in sys.stdin.buffer:
        texts = json.loads(line)
        hits = [detector.hit(text) for text in texts]
        print(json.dumps(hits, allow_nan=False), flush=True)


if __name__ == "__main__":
    main()
