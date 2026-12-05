"""So sánh nhóm XOR 2+1, 4+1 và 8+1 trên tệp TXT 800 byte.

Chạy: python benchmark_groups.py --trials 30
Kết quả được ghi riêng vào results/group_comparison để giữ số liệu gốc.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import csv
import hashlib
import json
from pathlib import Path
import platform
import sys

from dnastore.backends import load_backends
from dnastore.orchestrator import run_simulation
from dnastore.storage_controller import StorageController

ROOT = Path(__file__).resolve().parent
GROUP_SIZES = (2, 4, 8)
DROPOUT_LEVELS = (0.0, 0.05, 0.10, 0.15, 0.20)


def run_benchmark(trials: int = 30, output_dir: Path | None = None):
    """Mỗi cấu hình chạy nhiều seed, dùng kho bộ nhớ mới cho từng lượt."""
    if isinstance(trials, bool) or not isinstance(trials, int) or trials < 30:
        raise ValueError("Cần ít nhất 30 lượt thử cho mỗi điều kiện.")
    output_dir = output_dir or ROOT / "results" / "group_comparison"
    filename = "sample_medium.txt"
    data = (ROOT / "data" / "samples" / filename).read_bytes()
    be = load_backends(use_mock=False)
    if not all(source == "real" for source in be.sources.values()):
        raise RuntimeError("Benchmark yêu cầu các module thật của dự án.")
    rows = []
    seeds_by_level = {}
    for level_index, dropout_rate in enumerate(DROPOUT_LEVELS):
        # Các cách chia dùng cùng danh sách seed tại cùng mức dropout.
        seeds = [50000 + level_index * trials + trial for trial in range(trials)]
        seeds_by_level[str(dropout_rate)] = seeds
        for group_size in GROUP_SIZES:
            config = {
                "chunk_size": 32, "group_size": group_size,
                "ecc_mode": "XOR_PARITY", "copies": 1,
                "dropout_rate": dropout_rate,
                "substitution_rate": 0.0, "read_count": 1,
            }
            for seed in seeds:
                result = run_simulation(
                    (filename, data), config, seed=seed,
                    storage=StorageController(), backends=be,
                )
                if result["reason"] not in (
                    "OK_CLEAN", "OK_RECOVERED", "FAIL_UNRECOVERABLE"
                ):
                    raise RuntimeError(f"Lỗi chạy benchmark: {result}")
                if result["success"] != result["sha256_match"]:
                    raise RuntimeError("Kết quả thành công và SHA-256 không nhất quán.")
                rows.append({
                    "scenario": "xor_group_comparison",
                    "filename": filename, "file_type": "txt",
                    "file_size_bytes": len(data), "ecc_mode": "XOR_PARITY",
                    "chunk_size": 32, "group_size": group_size,
                    "copies": 1, "read_count": 1, "seed": seed,
                    "dropout_rate": dropout_rate, "substitution_rate": 0.0,
                    "n_packets": result["n_packets"],
                    "n_packets_lost": result["n_packets_lost"],
                    "n_substituted_bases": result["n_substituted_bases"],
                    "n_nucleotides": result["n_nucleotides"],
                    "overhead_pct": round((result["n_nucleotides"] / (len(data) * 4) - 1) * 100, 2),
                    "elapsed_ms": round(result["elapsed_ms"], 3),
                    "success": result["success"],
                    "sha256_match": result["sha256_match"],
                    "reason": result["reason"],
                    "backends": json.dumps(result["backends"], sort_keys=True),
                })

    # Gom những lượt chạy có cùng mức nhiễu và kích thước nhóm.
    grouped = defaultdict(list)
    for row in rows:
        grouped[(row["group_size"], row["dropout_rate"])].append(row)
    summary = []
    for (group_size, dropout_rate), items in sorted(grouped.items()):
        success_count = sum(r["success"] and r["sha256_match"] for r in items)
        summary.append({
            "group_size": group_size, "dropout_rate_pct": dropout_rate * 100,
            "trials": len(items), "success_count": success_count,
            "recovery_rate_pct": round(success_count / len(items) * 100, 2),
            "n_packets": items[0]["n_packets"],
            "n_nucleotides": items[0]["n_nucleotides"],
            "overhead_pct": items[0]["overhead_pct"],
            "avg_elapsed_ms": round(sum(r["elapsed_ms"] for r in items) / len(items), 3),
        })
    output_dir.mkdir(parents=True, exist_ok=True)
    for filename_out, records in (("benchmark_results.csv", rows), ("benchmark_summary.csv", summary)):
        with (output_dir / filename_out).open("w", encoding="utf-8-sig", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=list(records[0]))
            writer.writeheader()
            writer.writerows(records)
    conditions = {
        "pipeline": "dnastore.orchestrator.run_simulation",
        "backends": be.sources, "python_version": sys.version,
        "platform": platform.platform(), "trials_per_level": trials,
        "total_runs": len(rows), "group_sizes": GROUP_SIZES,
        "chunk_size": 32, "ecc_mode": "XOR_PARITY", "copies": 1,
        "read_count": 1, "dropout_scope": "packet", "substitution_rate": 0.0,
        "seeds_by_dropout_rate": seeds_by_level,
        "sample_file": {"filename": filename, "size_bytes": len(data),
                        "sha256": hashlib.sha256(data).hexdigest()},
    }
    (output_dir / "experiment_conditions.json").write_text(
        json.dumps(conditions, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    return rows, summary


def plot_results(summary, output_dir: Path):
    """Vẽ biểu đồ từ bảng tổng hợp; matplotlib là thư viện tùy chọn."""
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("Thiếu matplotlib: đã lưu CSV, bỏ qua biểu đồ.")
        return
    fig, axes = plt.subplots(1, 2, figsize=(11.4, 4.3))
    colors = ("#176B87", "#DB8A1E", "#7957A6")
    for group_size, color in zip(GROUP_SIZES, colors):
        points = [r for r in summary if r["group_size"] == group_size]
        axes[0].plot([r["dropout_rate_pct"] for r in points],
                     [r["recovery_rate_pct"] for r in points],
                     marker="o", label=f"{group_size}+1", color=color, linewidth=2)
    axes[0].set(xlabel="Dropout (%)", ylabel="Khôi phục toàn tệp (%)",
                xticks=[0, 5, 10, 15, 20], ylim=(-3, 105),
                title="Khả năng khôi phục")
    axes[0].legend(title="Nhóm XOR")
    axes[0].grid(alpha=0.25)
    costs = [next(r["overhead_pct"] for r in summary if r["group_size"] == k) for k in GROUP_SIZES]
    bars = axes[1].bar([f"{k}+1" for k in GROUP_SIZES], costs, color=colors, width=0.55)
    for bar, value in zip(bars, costs):
        axes[1].text(bar.get_x()+bar.get_width()/2, value+1, f"{value:g}%", ha="center")
    axes[1].set(ylabel="Lượng lưu trữ tăng thêm (%)", ylim=(0, 62),
                title="Chi phí lưu trữ của tệp 800 byte")
    axes[1].grid(axis="y", alpha=0.25)
    trials = summary[0]["trials"]
    fig.suptitle(f"So sánh XOR 2+1, 4+1, 8+1 | {trials} seed/mức | substitution = 0%", fontsize=12)
    fig.tight_layout()
    fig.savefig(output_dir / "chart_group_comparison.png", dpi=180)
    plt.close(fig)


def main():
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, default=30)
    parser.add_argument("--output", type=Path, default=ROOT / "results" / "group_comparison")
    args = parser.parse_args()
    if args.trials < 30:
        parser.error("Cần ít nhất 30 lượt thử cho mỗi điều kiện.")
    rows, summary = run_benchmark(args.trials, args.output)
    plot_results(summary, args.output)
    print(f"Hoàn tất {len(rows)} lượt benchmark; lưu tại {args.output}")
    for row in summary:
        print(f"Nhóm {row['group_size']}+1 | mất gói {row['dropout_rate_pct']:g}% | "
              f"thành công {row['success_count']}/{row['trials']} = {row['recovery_rate_pct']}%")


if __name__ == "__main__":
    main()
