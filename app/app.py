"""Giao diện thực nghiệm lưu trữ ADN cho TXT, PNG và PDF."""
from __future__ import annotations

import io
import json
import math
from pathlib import Path

import altair as alt
import pandas as pd
from PIL import Image, UnidentifiedImageError
import streamlit as st

from engine import (
    CORE_ROOT, MODES, MODE_COLORS, MODE_LABELS, REASON_LABELS,
    Experiment, Settings, csv_bytes,
)

ROOT = Path(__file__).resolve().parent
st.set_page_config(page_title="Phòng thử nghiệm ADN", page_icon="🧬", layout="wide")
st.html("<style>" + (ROOT / "styles.css").read_text(encoding="utf-8") + "</style>")

DEFAULTS = {
    "source": "Văn bản",
    "input_text": "DAI HOC BACH KHOA HA NOI",
    "modes": list(MODES),
    "run_kind": "Chạy thử một lượt",
    "chunk_size": 6,
    "group_size": 4,
    "copies": 3,
    "read_count": 1,
    "dropout_pct": 5.0,
    "substitution_pct": 0.1,
    "seed": 42,
    "trials": 30,
    "scenario": "Nhiễu ngẫu nhiên",
    "sample_name": "sample_medium.txt",
}
for key, value in DEFAULTS.items():
    st.session_state.setdefault(key, value)

job: Experiment | None = st.session_state.get("experiment")
busy = bool(job and not job.done)

def report_preset() -> None:
    """Tái hiện cấu hình 15% dropout của bộ benchmark chính."""
    st.session_state.update({
        "source": "Tệp mẫu",
        "sample_name": "sample_medium.txt",
        "modes": list(MODES),
        "run_kind": "Benchmark nhiều lượt",
        "chunk_size": 32,
        "group_size": 4,
        "copies": 3,
        "read_count": 1,
        "dropout_pct": 15.0,
        "substitution_pct": 0.0,
        "seed": 10300,
        "trials": 30,
        "scenario": "Nhiễu ngẫu nhiên",
    })

def scenario_changed() -> None:
    if st.session_state.scenario != "Nhiễu ngẫu nhiên":
        st.session_state.dropout_pct = 0.0
        st.session_state.substitution_pct = 0.0

def preview(data: bytes, filename: str) -> None:
    """Xem trước có giới hạn, còn bộ mã hóa nhận toàn bộ bytes nguyên gốc."""
    suffix = Path(filename).suffix.lower()
    if suffix == ".png":
        try:
            image = Image.open(io.BytesIO(data))
            st.image(image, width=300, alt=f"Nội dung ảnh {filename}")
        except (UnidentifiedImageError, OSError, ValueError):
            st.info("Ảnh chưa có bản xem trước. Hãy kiểm tra định dạng của tệp PNG.")
    elif suffix == ".pdf":
        st.caption("Tệp PDF được xử lý nguyên vẹn ở dạng bytes. Bản phục hồi có thể tải xuống để mở bằng trình đọc PDF.")
    else:
        sample = data[:4096]
        try:
            if sample.startswith((b"\xff\xfe", b"\xfe\xff")):
                text = sample.decode("utf-16")
            else:
                text = sample.decode("utf-8-sig")
            st.code(text, language=None, line_numbers=False)
        except UnicodeDecodeError:
            st.code(sample[:128].hex(" "), language=None)
            st.caption("Bản xem trước hiển thị bytes ở dạng thập lục phân.")
        if len(data) > 4096:
            st.caption("Bản xem trước hiển thị tối đa 4.096 byte đầu của tệp.")

st.title("Phòng thử nghiệm lưu trữ ADN")
st.markdown("Nhập dữ liệu, tạo nhiễu và so sánh khả năng phục hồi của các phương án dự phòng.")
st.caption("Bộ benchmark báo cáo dùng 3 tệp TXT mẫu. Mỗi lần chạy trong app xử lý một đầu vào đang chọn.")

with st.container(border=True):
    st.subheader("Dữ liệu đầu vào", anchor=False)
    st.radio("Nguồn dữ liệu", ["Văn bản", "Tải tệp", "Tệp mẫu"],
             key="source", horizontal=True, disabled=busy, label_visibility="collapsed")
    data = b""
    filename = "van_ban.txt"
    if st.session_state.source == "Văn bản":
        text = st.text_area("Nội dung văn bản", key="input_text", height=150, disabled=busy,
                            placeholder="Nhập văn bản cần lưu trữ...", label_visibility="collapsed")
        data = text.encode("utf-8")
    elif st.session_state.source == "Tải tệp":
        upload = st.file_uploader("Chọn tệp TXT, PNG hoặc PDF", type=["txt", "png", "pdf"],
                                  key="upload", disabled=busy,
                                  help="Toàn bộ tệp được đọc thành bytes trước khi mã hóa.")
        if upload is not None:
            data, filename = upload.getvalue(), upload.name
            with st.expander("Xem trước tệp", expanded=Path(filename).suffix.lower() == ".png"):
                preview(data, filename)
    else:
        names = ["sample_short.txt", "sample_medium.txt", "sample_long.txt"]
        chosen = st.selectbox("Tệp TXT mẫu", names, key="sample_name", disabled=busy)
        path = CORE_ROOT / "data/samples" / chosen
        if path.is_file():
            data, filename = path.read_bytes(), path.name
            with st.expander("Xem nội dung mẫu"):
                preview(data, filename)
        else:
            st.error(f"Chưa tìm thấy tệp mẫu {chosen} trong dna-storage/data/samples.")
    if data:
        count = math.ceil(len(data) / st.session_state.chunk_size)
        st.caption(f"{filename} — {len(data):,} byte, {count:,} khối DATA với kích thước khối đang chọn.")
    else:
        st.caption("Chọn tệp hoặc nhập văn bản để bắt đầu.")

with st.sidebar:
    st.header("Thiết lập thí nghiệm", anchor=False)
    st.radio("Cách chạy", ["Chạy thử một lượt", "Benchmark nhiều lượt"],
             key="run_kind", disabled=busy)
    st.multiselect("Phương án so sánh", MODES, key="modes",
                   format_func=lambda value: MODE_LABELS[value], disabled=busy)
    st.selectbox("Tình huống lỗi", [
        "Nhiễu ngẫu nhiên", "Không lỗi", "Mất một DATA", "Mất hai DATA cùng nhóm"
    ], key="scenario", on_change=scenario_changed, disabled=busy)

    random_noise = st.session_state.scenario == "Nhiễu ngẫu nhiên"
    st.number_input("Xác suất mất mỗi bản lưu (%)", min_value=0.0, max_value=100.0,
                    step=1.0, key="dropout_pct", disabled=busy or not random_noise,
                    help="5 tương ứng xác suất 5% trên từng bản lưu.")
    st.number_input("Xác suất thay mỗi ký hiệu (%)", min_value=0.0, max_value=100.0,
                    step=0.05, format="%.2f", key="substitution_pct", disabled=busy or not random_noise)
    st.number_input("Seed bắt đầu", min_value=0, step=1, key="seed", disabled=busy,
                    help="Các lượt benchmark dùng seed, seed + 1, seed + 2… cho mọi phương án.")
    benchmark = st.session_state.run_kind == "Benchmark nhiều lượt"
    st.number_input("Số lượt mỗi phương án", min_value=1, step=1, key="trials",
                    disabled=busy or not benchmark)
    if benchmark:
        st.caption("30 lượt trở lên giúp quan sát tỷ lệ thành công trên nhiều mẫu lỗi.")

    with st.expander("Tổ chức dữ liệu và số lượt đọc", expanded=True):
        st.number_input("Kích thước khối (byte)", min_value=1, step=1, key="chunk_size", disabled=busy)
        st.number_input("DATA tối đa trong một nhóm XOR", min_value=1, step=1,
                        key="group_size", disabled=busy,
                        help="4 tương ứng nhóm 4 DATA + 1 PARITY. Áp dụng cho XOR và Kết hợp.")
        st.number_input("Số bản lưu khi nhân bản", min_value=2, step=1, key="copies",
                        disabled=busy, help="Áp dụng cho Nhân bản và Kết hợp. Mặc định 3 bản.")
        st.number_input("Số lượt đọc mỗi bản lưu", min_value=1, step=1, key="read_count", disabled=busy)

    st.button("Dùng cấu hình báo cáo 800 byte", key="report_preset", on_click=report_preset,
              disabled=busy, width="stretch",
              help="Bốn phương án, 30 seed từ 10300, mất gói 15%, không thay ký hiệu.")
    st.caption("Thời gian đo là thời gian chạy mô phỏng trên máy hiện tại.")

run_clicked = st.button("Chạy benchmark" if benchmark else "Chạy mô phỏng", type="primary",
                        icon=":material/play_arrow:", key="run", width="stretch",
                        disabled=busy or not data or not st.session_state.modes)

scenario = st.session_state.scenario
forced = {"Mất một DATA": (("DATA", 0),),
          "Mất hai DATA cùng nhóm": (("DATA", 0), ("DATA", 1))}.get(scenario, ())
current_settings = Settings(
    modes=tuple(st.session_state.modes),
    chunk_size=int(st.session_state.chunk_size),
    group_size=int(st.session_state.group_size),
    copies=int(st.session_state.copies),
    read_count=int(st.session_state.read_count),
    dropout_rate=st.session_state.dropout_pct / 100 if random_noise else 0,
    substitution_rate=st.session_state.substitution_pct / 100 if random_noise else 0,
    seed=int(st.session_state.seed),
    trials=int(st.session_state.trials) if benchmark else 1,
    force_drop=forced,
    scenario=scenario,
)
if run_clicked:
    try:
        experiment = Experiment(data, filename, current_settings)
        st.session_state.experiment = experiment
        experiment.start()
        st.rerun()
    except ValueError as exc:
        st.error(str(exc))

def summary_frame(summary: list[dict]) -> pd.DataFrame:
    return pd.DataFrame([{
        "Phương án": row["label"],
        "Đúng / lượt": f'{row["success_count"]}/{row["trials"]}',
        "Phục hồi (%)": row["recovery_rate_pct"],
        "Gói lưu": row["n_packets"],
        "Gói mất TB": row["avg_packets_lost"],
        "Ký hiệu ADN": row["n_nucleotides"],
        "Lưu thêm (%)": row["overhead_pct"],
        "Thời gian TB (ms)": row["avg_elapsed_ms"],
    } for row in summary])

def metric_chart(summary: list[dict], field: str, axis_title: str, percent: bool = False) -> alt.Chart:
    frame = pd.DataFrame(summary)
    frame["display"] = frame[field].map(lambda value: f"{value:.1f}%" if percent else f"{value:.2f}")
    if field == "recovery_rate_pct":
        frame["display"] = [f'{row["success_count"]}/{row["trials"]}' for row in summary]
    maximum = 112 if field == "recovery_rate_pct" else max(float(frame[field].max()) * 1.22, 1)
    base = alt.Chart(frame).encode(
        y=alt.Y("label:N", sort=[row["label"] for row in summary], title=None,
                axis=alt.Axis(labelLimit=130, labelFontSize=12, ticks=False, domain=False)),
        x=alt.X(field + ":Q", title=axis_title, scale=alt.Scale(domain=[0, maximum]),
                axis=alt.Axis(tickCount=4, gridColor="#e6ebe8", labelFontSize=10, titleFontSize=11)),
        color=alt.Color("ecc_mode:N", scale=alt.Scale(domain=list(MODES),
                       range=[MODE_COLORS[mode] for mode in MODES]), legend=None),
        tooltip=[
            alt.Tooltip("label:N", title="Phương án"),
            alt.Tooltip("success_count:Q", title="Lượt đúng"),
            alt.Tooltip("trials:Q", title="Lượt đã chạy"),
            alt.Tooltip(field + ":Q", title=axis_title, format=".3f"),
        ],
    )
    bars = base.mark_bar(size=22, cornerRadiusEnd=3)
    labels = base.mark_text(align="left", dx=6, fontSize=11).encode(
        text="display:N", color=alt.value("#183228")
    )
    return (bars + labels).properties(
        height=max(150, 48 * len(summary)),
        padding={"left": 10, "right": 20, "top": 10, "bottom": 10},
    ).configure_view(stroke=None).configure(
        font="Source Sans 3", background="white"
    )

def render_downloads(experiment: Experiment, snapshot: dict) -> None:
    cols = st.columns(3)
    with cols[0]:
        st.download_button("CSV tổng hợp", csv_bytes(snapshot["summary"]),
                           file_name="benchmark_summary.csv", mime="text/csv",
                           on_click="ignore", icon=":material/download:", key="summary_csv", width="stretch")
    with cols[1]:
        st.download_button("CSV từng lượt", csv_bytes(snapshot["rows"]),
                           file_name="benchmark_results.csv", mime="text/csv",
                           on_click="ignore", icon=":material/download:", key="raw_csv", width="stretch")
    with cols[2]:
        conditions = {**experiment.conditions(), "status": snapshot["status"],
                      "completed_runs": snapshot["completed"], "expected_runs": snapshot["total"]}
        st.download_button("Cấu hình JSON", json.dumps(conditions, ensure_ascii=False, indent=2),
                           file_name="experiment_conditions.json", mime="application/json",
                           on_click="ignore", icon=":material/download:", key="conditions_json", width="stretch")

def artifacts_panel(experiment: Experiment, snapshot: dict) -> None:
    artifacts = snapshot["artifacts"]
    if not artifacts:
        st.info("Các lượt đã chạy chưa phục hồi được tệp có SHA-256 khớp.")
        return
    mode = st.selectbox("Chọn phương án có tệp phục hồi", list(artifacts),
                        format_func=lambda value: MODE_LABELS[value], key=f"artifact_mode_{id(experiment)}")
    artifact = artifacts[mode]
    st.success(f"Tệp phục hồi khớp từng byte và SHA-256 với đầu vào. Seed {artifact['seed']}.")
    if experiment.settings.trials > 1:
        st.caption("Đây là tệp phục hồi từ lượt thành công đầu tiên của phương án đang chọn.")
    st.code(artifact["sha256"], language=None)
    suffix = Path(experiment.filename).suffix.lower()
    mime = {".txt": "text/plain", ".png": "image/png", ".pdf": "application/pdf"}.get(suffix, "application/octet-stream")
    st.download_button("Tải tệp phục hồi", artifact["data"],
                       file_name=experiment.filename, mime=mime, on_click="ignore",
                       key=f"restored_{mode}_{id(experiment)}", type="primary", icon=":material/download:")
    preview(artifact["data"], experiment.filename)

job = st.session_state.get("experiment")
interval = 0.75 if job and not job.done else None

@st.fragment(run_every=interval)
def results_panel() -> None:
    experiment: Experiment | None = st.session_state.get("experiment")
    if experiment is None:
        st.subheader("So sánh kết quả", anchor=False)
        st.info("Chọn các phương án ở thanh bên rồi chạy mô phỏng. Benchmark sẽ tổng hợp nhiều seed trên cùng đầu vào.")
        return
    snapshot = experiment.snapshot()
    if interval is not None and experiment.done:
        # Chạy lại toàn trang để mở khóa cấu hình và dừng bộ làm mới định kỳ.
        st.rerun()

    st.subheader("Kết quả thực nghiệm", anchor=False)
    settings = experiment.settings
    st.caption(
        f"{experiment.filename} — {len(experiment.data):,} byte. "
        f"Mất gói {settings.dropout_rate * 100:g}%, thay ký hiệu {settings.substitution_rate * 100:g}%. "
        f"Khối {settings.chunk_size} byte, nhóm {settings.group_size}+1, "
        f"{settings.copies} bản khi nhân bản, {settings.read_count} lượt đọc mỗi bản."
    )
    if settings.force_drop:
        st.caption(f"Tình huống ép mất toàn bộ bản sao của DATA {', '.join(str(x[1]) for x in settings.force_drop)}.")
    if experiment.done and (data != experiment.data or current_settings != settings or filename != experiment.filename):
        st.info("Đầu vào hoặc cấu hình đã thay đổi. Chạy lại để tạo kết quả theo lựa chọn mới.")

    if snapshot["status"] == "running":
        st.progress(snapshot["completed"] / snapshot["total"],
                    text=f"Đang chạy {snapshot['completed']}/{snapshot['total']} lượt — {snapshot['active']}")
        if st.button("Dừng sau lượt đang chạy", key="cancel", icon=":material/stop:"):
            experiment.cancel()
            st.info("Đã nhận yêu cầu dừng. Lượt đang xử lý sẽ hoàn tất trước khi dừng.")
    elif snapshot["status"] == "cancelled":
        st.warning(f"Đã dừng ở {snapshot['completed']}/{snapshot['total']} lượt. Các tỷ lệ bên dưới tính trên số lượt đã hoàn thành.")
    elif snapshot["status"] == "error":
        st.error(snapshot["error"])
    else:
        st.success(f"Đã hoàn thành {snapshot['completed']} lượt trên {len(settings.modes)} phương án.")

    if not snapshot["rows"]:
        return
    if snapshot["status"] == "running":
        st.dataframe(summary_frame(snapshot["summary"]), hide_index=True, width="stretch")
        return

    overview, details, recovered = st.tabs(["Bảng và đồ thị", "Từng lượt chạy", "Tệp phục hồi"])
    with overview:
        st.markdown("**Phục hồi toàn tệp**")
        st.altair_chart(metric_chart(snapshot["summary"], "recovery_rate_pct", "Tỷ lệ phục hồi (%)", True),
                         width="stretch", theme=None, key=f"chart_recovery_{id(experiment)}",
                         alt="Tỷ lệ phục hồi toàn tệp của từng phương án, với nhãn số lượt đúng trên tổng lượt đã chạy.")
        columns = st.columns(2, gap="large")
        metrics = [
            ("Dung lượng dự phòng", "overhead_pct", "Dung lượng tăng (%)", True),
            ("Thời gian xử lý", "avg_elapsed_ms", "Trung bình (ms)", False),
        ]
        for column, (title, field, axis_title, percent) in zip(columns, metrics):
            with column:
                st.markdown(f"**{title}**")
                st.altair_chart(metric_chart(snapshot["summary"], field, axis_title, percent),
                                 width="stretch", theme=None, key=f"chart_{field}_{id(experiment)}", alt=title)
        st.dataframe(
            summary_frame(snapshot["summary"]), hide_index=True, width="stretch",
            column_config={
                "Phục hồi (%)": st.column_config.NumberColumn(format="%.2f"),
                "Gói mất TB": st.column_config.NumberColumn(format="%.2f"),
                "Lưu thêm (%)": st.column_config.NumberColumn(format="%.2f"),
                "Thời gian TB (ms)": st.column_config.NumberColumn(format="%.3f"),
            },
        )
        if settings.trials == 1:
            st.caption("Mỗi phương án đang có một lượt thử. Tỷ lệ 0% hoặc 100% mô tả lượt này.")
        elif snapshot["status"] == "complete":
            st.caption(f"Mỗi phương án dùng cùng dải seed từ {settings.seed} đến {settings.seed + settings.trials - 1}. Mẫu lỗi cụ thể còn phụ thuộc số gói của phương án.")
        else:
            st.caption("Bảng tổng hợp dùng các seed đã chạy xong của từng phương án. Xem số lượt thực tế và CSV từng lượt để đối chiếu kết quả.")
        render_downloads(experiment, snapshot)
        with st.expander("Ý nghĩa các chỉ tiêu"):
            st.markdown(
                "**Phục hồi toàn tệp** đếm các lượt khớp từng byte và SHA-256. "
                "**Lưu thêm** so số ký hiệu ADN trong kho với mốc bốn ký hiệu cho mỗi byte đầu vào, "
                "gồm cả đệm, PARITY và bản sao. **Thời gian** là trung bình các lượt đã chạy, "
                "bao gồm cả lượt thất bại có thể kết thúc sớm."
            )
    with details:
        frame = pd.DataFrame(snapshot["rows"])
        frame["Phương án"] = frame["ecc_mode"].map(MODE_LABELS)
        frame["Kết quả"] = frame["reason"].map(lambda code: REASON_LABELS.get(code, code))
        columns = ["Phương án", "seed", "Kết quả", "sha256_match", "n_packets",
                   "n_packets_lost", "n_substituted_bases", "n_nucleotides", "elapsed_ms"]
        display = frame[columns].rename(columns={
            "seed": "Seed", "sha256_match": "SHA-256 khớp", "n_packets": "Gói lưu",
            "n_packets_lost": "Gói mất", "n_substituted_bases": "Ký hiệu bị thay",
            "n_nucleotides": "Ký hiệu ADN", "elapsed_ms": "Thời gian (ms)",
        })
        st.dataframe(display, hide_index=True, width="stretch")
        with st.expander("Cấu hình và SHA-256 đầu vào"):
            st.json(experiment.conditions(), expanded=False)
        errors = [row for row in snapshot["rows"] if row["reason_detail"]]
        if errors:
            with st.expander("Chi tiết các lượt thất bại"):
                for row in errors[:20]:
                    st.write(f"{MODE_LABELS[row['ecc_mode']]}, seed {row['seed']} — {row['reason_detail']}")
    with recovered:
        artifacts_panel(experiment, snapshot)

results_panel()
