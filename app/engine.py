"""Kết nối giao diện với lõi dnastore và quản lý các lượt thực nghiệm."""
from __future__ import annotations

import csv
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import hashlib
import io
import json
from pathlib import Path
import platform
import sys
import threading
from typing import Any

CORE_ROOT = Path(__file__).resolve().parents[1] / "dna-storage"
if not (CORE_ROOT / "dnastore").is_dir():
    raise RuntimeError("Cần đặt thư mục app cạnh thư mục dna-storage chứa lõi mô phỏng.")
sys.path.insert(0, str(CORE_ROOT))

from dnastore.backends import load_backends
from dnastore.errors import ValidationError
from dnastore.models import RunConfig, SUPPORTED_ECC_MODES
from dnastore.orchestrator import run_simulation
from dnastore.storage_controller import StorageController

MODES = tuple(SUPPORTED_ECC_MODES)
MODE_LABELS = {
    "NONE": "Không dự phòng",
    "XOR_PARITY": "XOR",
    "REPLICATION_3X": "Nhân bản",
    "HYBRID": "Kết hợp",
}
MODE_COLORS = {
    "NONE": "#D62728",
    "XOR_PARITY": "#1F77B4",
    "REPLICATION_3X": "#E67E22",
    "HYBRID": "#16A085",
}
REASON_LABELS = {
    "OK_CLEAN": "Đọc đúng, không phát sinh lỗi",
    "OK_RECOVERED": "Đã phục hồi đúng sau nhiễu",
    "FAIL_UNRECOVERABLE": "Thiếu dữ liệu để phục hồi",
    "FAIL_HASH_MISMATCH": "Dữ liệu phục hồi khác tệp gốc",
    "FAIL_INVALID_INPUT": "Đầu vào hoặc cấu hình chưa hợp lệ",
    "FAIL_ENCODER_ERROR": "Gặp lỗi khi mã hóa",
    "FAIL_STORAGE_ERROR": "Gặp lỗi trong kho mô phỏng",
    "FAIL_NOISE_ERROR": "Gặp lỗi trong kênh nhiễu",
    "FAIL_INTERNAL_ERROR": "Gặp lỗi khi xử lý",
}

@dataclass(frozen=True)
class Settings:
    modes: tuple[str, ...] = MODES
    chunk_size: int = 32
    group_size: int = 4
    copies: int = 3
    read_count: int = 1
    dropout_rate: float = 0.05
    substitution_rate: float = 0.001
    seed: int = 42
    trials: int = 1
    force_drop: tuple[tuple[str, int], ...] = ()
    scenario: str = "Nhiễu ngẫu nhiên"

    def config(self, mode: str) -> dict[str, Any]:
        return {
            "ecc_mode": mode,
            "chunk_size": self.chunk_size,
            "group_size": self.group_size,
            "copies": self.copies if mode in ("REPLICATION_3X", "HYBRID") else 1,
            "read_count": self.read_count,
            "dropout_rate": self.dropout_rate,
            "substitution_rate": self.substitution_rate,
            "force_drop": [list(item) for item in self.force_drop],
        }

    def validate(self, data: bytes) -> None:
        if not data:
            raise ValueError("Hãy nhập văn bản hoặc chọn một tệp có nội dung.")
        if not self.modes:
            raise ValueError("Hãy chọn ít nhất một phương án dự phòng.")
        if len(set(self.modes)) != len(self.modes) or any(mode not in MODES for mode in self.modes):
            raise ValueError("Danh sách phương án dự phòng chưa hợp lệ.")
        for field in ("seed", "trials"):
            value = getattr(self, field)
            if isinstance(value, bool) or not isinstance(value, int):
                raise ValueError(f"{field} phải là số nguyên.")
        if self.trials < 1:
            raise ValueError("Số lượt thử phải từ 1 trở lên.")
        if isinstance(self.copies, bool) or not isinstance(self.copies, int) or self.copies < 2:
            raise ValueError("Phương án nhân bản cần ít nhất 2 bản lưu.")
        for mode in self.modes:
            try:
                RunConfig.from_dict(self.config(mode))
            except ValidationError as exc:
                raise ValueError(str(exc)) from exc
        chunks = (len(data) + self.chunk_size - 1) // self.chunk_size
        for kind, packet_id in self.force_drop:
            if kind != "DATA" or isinstance(packet_id, bool) or not isinstance(packet_id, int) or not 0 <= packet_id < chunks:
                raise ValueError("Tình huống mất gói cần thêm khối DATA. Hãy giảm kích thước khối hoặc tăng dữ liệu đầu vào.")
        if len(self.force_drop) == 2 and self.group_size < 2:
            raise ValueError("Tình huống mất hai DATA cùng nhóm cần cỡ nhóm từ 2 trở lên.")

def summarize(rows: list[dict[str, Any]], modes: tuple[str, ...]) -> list[dict[str, Any]]:
    """Mỗi phương án dùng mẫu số là số lượt đã thực sự hoàn thành."""
    summary = []
    for mode in modes:
        items = [row for row in rows if row["ecc_mode"] == mode]
        if not items:
            continue
        count = len(items)
        successes = sum(row["success"] and row["sha256_match"] for row in items)
        summary.append({
            "ecc_mode": mode,
            "label": MODE_LABELS[mode],
            "trials": count,
            "success_count": successes,
            "recovery_rate_pct": successes * 100 / count,
            "n_packets": items[0]["n_packets"],
            "n_nucleotides": items[0]["n_nucleotides"],
            "overhead_pct": items[0]["overhead_pct"],
            "avg_packets_lost": sum(row["n_packets_lost"] or 0 for row in items) / count,
            "avg_substituted_bases": sum(row["n_substituted_bases"] or 0 for row in items) / count,
            "avg_elapsed_ms": sum(row["elapsed_ms"] for row in items) / count,
        })
    return summary

def csv_bytes(rows: list[dict[str, Any]]) -> bytes:
    if not rows:
        return b""
    output = io.StringIO(newline="")
    writer = csv.DictWriter(output, fieldnames=list(rows[0]))
    writer.writeheader()
    for row in rows:
        writer.writerow({
            key: json.dumps(value, ensure_ascii=False, sort_keys=True) if isinstance(value, (dict, list, tuple)) else value
            for key, value in row.items()
        })
    return output.getvalue().encode("utf-8-sig")

class Experiment:
    """Một tác vụ độc lập. Luồng nền chỉ gọi lõi Python, giao diện đọc bản chụp."""
    def __init__(self, data: bytes, filename: str, settings: Settings):
        settings.validate(data)
        self.data = bytes(data)
        self.filename = Path(filename).name
        self.settings = settings
        self.original_sha256 = hashlib.sha256(data).hexdigest()
        self._lock = threading.Lock()
        self._cancel = threading.Event()
        self._done = threading.Event()
        self._started = False
        self._status = "ready"
        self._error = ""
        self._rows: list[dict[str, Any]] = []
        self._artifacts: dict[str, dict[str, Any]] = {}
        self._active = ""
        self._created = datetime.now(timezone.utc).isoformat()

    @property
    def done(self) -> bool:
        return self._done.is_set()

    def start(self) -> None:
        with self._lock:
            if self._started:
                return
            self._started = True
            self._status = "running"
        threading.Thread(target=self._run, daemon=True, name="dna-experiment").start()

    def cancel(self) -> None:
        self._cancel.set()

    def _run(self) -> None:
        try:
            backends = load_backends(use_mock=False)
            if set(backends.sources.values()) != {"real"}:
                raise RuntimeError("Chưa nạp đủ mô-đun thật từ dna-storage. Hãy kiểm tra lại thư mục lõi.")
            # Cùng danh sách seed cho mọi phương án. Kho mới được tạo ở từng lượt.
            for trial in range(self.settings.trials):
                seed = self.settings.seed + trial
                for mode in self.settings.modes:
                    if self._cancel.is_set():
                        return
                    with self._lock:
                        self._active = f"{MODE_LABELS[mode]} · seed {seed}"
                    result = run_simulation(
                        (self.filename, self.data), self.settings.config(mode), seed=seed,
                        storage=StorageController(), backends=backends,
                    )
                    recovered = result.pop("recovered_bytes", None)
                    verified = bool(result["success"] and result["sha256_match"])
                    recovered_hash = hashlib.sha256(recovered).hexdigest() if recovered is not None else ""
                    if verified and (recovered != self.data or recovered_hash != self.original_sha256):
                        raise RuntimeError("Kết quả trả về chưa nhất quán với phép kiểm tra toàn vẹn.")
                    row = {
                        "trial": trial + 1,
                        **result,
                        "group_size": self.settings.group_size,
                        "copies": self.settings.copies if mode in ("REPLICATION_3X", "HYBRID") else 1,
                        "read_count": self.settings.read_count,
                        "force_drop": [list(x) for x in self.settings.force_drop],
                        "overhead_pct": (result["n_nucleotides"] / (4 * len(self.data)) - 1) * 100,
                        "original_sha256": self.original_sha256,
                        "recovered_sha256": recovered_hash,
                    }
                    with self._lock:
                        self._rows.append(row)
                        if verified and mode not in self._artifacts:
                            self._artifacts[mode] = {"data": recovered, "seed": seed, "sha256": recovered_hash}
        except Exception as exc:
            with self._lock:
                self._error = str(exc)
        finally:
            with self._lock:
                self._active = ""
                incomplete = len(self._rows) < len(self.settings.modes) * self.settings.trials
                self._status = "error" if self._error else ("cancelled" if self._cancel.is_set() and incomplete else "complete")
            self._done.set()

    def snapshot(self) -> dict[str, Any]:
        with self._lock:
            rows = [dict(row) for row in self._rows]
            return {
                "status": self._status,
                "error": self._error,
                "active": self._active,
                "rows": rows,
                "summary": summarize(rows, self.settings.modes),
                "artifacts": dict(self._artifacts),
                "completed": len(rows),
                "total": len(self.settings.modes) * self.settings.trials,
            }

    def conditions(self) -> dict[str, Any]:
        return {
            "created_utc": self._created,
            "pipeline": "dnastore.orchestrator.run_simulation",
            "core_path": str(CORE_ROOT),
            "filename": self.filename,
            "file_size_bytes": len(self.data),
            "original_sha256": self.original_sha256,
            "settings": asdict(self.settings),
            "seed_rule": "seed của lượt i = seed bắt đầu + i, i bắt đầu từ 0",
            "python_version": platform.python_version(),
            "platform": platform.platform(),
            "timing": "elapsed_ms do run_simulation đo, tệp đã nạp vào RAM",
            "packet_dropout": "mỗi bản lưu được xét độc lập; force_drop theo DATA loại mọi bản sao của DATA đó",
        }
