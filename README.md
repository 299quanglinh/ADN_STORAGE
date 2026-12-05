# ADN STORAGE — Mô phỏng tầng lưu trữ ADN cho dữ liệu dài hạn

Dự án cuối kỳ môn **Kiến trúc máy tính**, nghiên cứu mô hình bổ sung một tầng lưu trữ ADN cho dữ liệu ít truy cập nhưng cần bảo quản lâu dài. Nhóm xây dựng mô phỏng bằng Python và app Streamlit để quan sát quá trình mã hóa, gây nhiễu, phục hồi, đồng thời đo sự đánh đổi giữa **khả năng phục hồi toàn tệp, dung lượng dự phòng và thời gian chạy mô phỏng**.

Ứng dụng nhận văn bản hoặc tệp **TXT, PNG, PDF**, xử lý nguyên vẹn dưới dạng bytes và cho phép so sánh bốn phương án dự phòng trên cùng danh sách seed. Chỉ tệp phục hồi khớp từng byte và SHA-256 với đầu vào mới được tải xuống.

**Phạm vi thực nghiệm hiện tại: ba tệp TXT mẫu nhỏ.** Tất cả bảng benchmark và đồ thị đã bàn giao đều sử dụng TXT. Khả năng nhận PNG/PDF của app đã được kiểm thử kỹ thuật, chưa có số liệu benchmark cho hai định dạng này.

## 1. Bài toán và mục tiêu đề tài

Đề tài xuất phát từ nhu cầu bảo quản dữ liệu dài hạn. Trong mô hình phân tầng của đề tài, dữ liệu đang sử dụng được phục vụ bởi các tầng lưu trữ thông thường; ADN được xem xét như một tầng lưu trữ cho dữ liệu ít truy cập. Việc chuyển dữ liệu sang ADN đặt ra câu hỏi: khi một số đoạn bị mất hoặc một số ký hiệu bị đọc sai, cần bao nhiêu dữ liệu dự phòng để khôi phục chính xác tệp ban đầu?

Mô phỏng tập trung trả lời ba câu hỏi:

- Phương án nào chịu được lỗi mất gói và thay thế ký hiệu tốt hơn trong điều kiện thử nghiệm?
- Khả năng phục hồi tăng lên đi kèm bao nhiêu nucleotide lưu trữ bổ sung?
- Cỡ nhóm XOR, số bản lưu và số lượt đọc ảnh hưởng thế nào đến kết quả?

Kiến thức kiến trúc máy tính được thể hiện qua tổ chức dữ liệu thành khối, địa chỉ và metadata, phân tách bộ điều phối với kho lưu trữ, phát hiện lỗi bằng CRC-32, phục hồi bằng dữ liệu dự phòng và đánh giá các phương án theo cùng điều kiện. Python là công cụ mô phỏng các cơ chế đó.

## 2. Luồng mô phỏng

```text
Văn bản / TXT / PNG / PDF
           │
           ▼
Đọc bytes, tính SHA-256 gốc
           │
           ▼
Chia khối → đệm khối cuối → gắn CRC-32
           │
           ▼
Mã hóa mỗi cặp 2 bit thành A / T / G / C
           │
           ▼
Sinh dự phòng: NONE / XOR_PARITY / REPLICATION_3X / HYBRID
           │
           ▼
Lưu kho mô phỏng → đọc bản sao độc lập
           │
           ▼
Kênh nhiễu: mất gói + thay thế ký hiệu → tập bản đọc (reads)
           │
           ▼
Gom reads → biểu quyết → kiểm tra CRC-32 → phục hồi XOR nếu có thể
           │
           ▼
Ghép khối đúng thứ tự → bỏ đệm → bytes phục hồi
           │
           ▼
Đối chiếu từng byte và SHA-256 → kết quả, bảng, đồ thị, tệp tải xuống
```

Ví dụ, byte `0x1B` có dạng nhị phân `00 01 10 11`. Với ánh xạ `00 → A`, `01 → T`, `10 → G`, `11 → C`, byte đó được biểu diễn bằng chuỗi `ATGC`. Mỗi byte tương ứng bốn ký hiệu ADN trong mô hình.

CRC-32 được dùng để phát hiện khối sai. XOR và các bản sao cung cấp dữ liệu dự phòng để phục hồi. SHA-256 dùng để kiểm chứng toàn tệp ở bước cuối. Tầng phục hồi chỉ nhận reads sau nhiễu và metadata cần thiết; tệp gốc và SHA-256 gốc được giữ bên ngoài tầng phục hồi.

Xem thêm [tài liệu kỹ thuật lõi](dna-storage/README.md) để đọc cấu trúc dữ liệu, API và luồng xử lý chi tiết.

## 3. Bốn phương án dự phòng

| Phương án | Cách tổ chức | Khả năng và đánh đổi chính |
| --- | --- | --- |
| `NONE` | Chỉ lưu DATA | Ít dữ liệu lưu nhất; thiếu khối DATA hợp lệ sẽ không ghép được toàn tệp. |
| `XOR_PARITY` | Thêm một khối XOR cho mỗi nhóm DATA | Phục hồi được đúng một DATA bị mất hoặc không hợp lệ trong nhóm nếu parity và các DATA còn lại hợp lệ. |
| `REPLICATION_3X` | Mặc định lưu ba bản cho mỗi DATA | Dùng các bản đọc để biểu quyết, kiểm tra CRC và tìm nội dung hợp lệ; tốn thêm dung lượng. App cho phép đổi số bản lưu. |
| `HYBRID` | Kết hợp XOR và nhân bản cả DATA lẫn PARITY | Có thêm nhiều cơ hội phục hồi, đồng thời sử dụng nhiều nucleotide nhất. |

Ví dụ, với `D0 = 5`, `D1 = 9`, parity là `P = 5 XOR 9 = 12`. Nếu mất `D1`, có thể tính lại `D1 = P XOR D0 = 12 XOR 5 = 9`. Nếu mất cả `D0` lẫn `D1`, chỉ còn `P` thì không xác định được duy nhất hai giá trị ban đầu. Trong mã nguồn, phép XOR được thực hiện trên từng vị trí byte của các khối.

## 4. App mô phỏng

App có các chức năng:

- Nhập trực tiếp văn bản, dùng ba tệp TXT mẫu hoặc tải TXT, PNG, PDF từ máy.
- Chọn một, nhiều hoặc cả bốn phương án dự phòng.
- Đổi kích thước khối, số DATA mỗi nhóm XOR, số bản lưu và số lượt đọc.
- Chỉnh xác suất mất gói, xác suất thay thế ký hiệu, seed và số lượt thử.
- Chạy thử một lượt hoặc benchmark trên nhiều seed; theo dõi tiến độ và dừng sau lượt đang thực hiện.
- Chạy tình huống không lỗi, ép mất một DATA hoặc ép mất hai DATA trong cùng nhóm.
- Xem tỷ lệ phục hồi, dung lượng tăng thêm, thời gian xử lý và kết quả từng lượt.
- Tải CSV tổng hợp, CSV từng lượt, cấu hình JSON và tệp phục hồi đã được xác minh.

`seed` là số khởi tạo bộ sinh ngẫu nhiên. Cùng đầu vào, cấu hình, seed và môi trường thực thi sẽ tái lập mẫu nhiễu. Các phương án dùng cùng danh sách seed, nhưng số gói và số lần rút ngẫu nhiên khác nhau có thể tạo ra các vị trí lỗi khác nhau.

Xem [hướng dẫn chi tiết của app](app/README.md).

## 5. Cài đặt và khởi chạy

Môi trường đã kiểm tra: **Windows, Python 3.13**. Cần mạng khi cài thư viện lần đầu. App dùng các phiên bản Streamlit, pandas và Altair được ghi trong [app/requirements.txt](app/requirements.txt).

```powershell
git clone https://github.com/299quanglinh/ADN_STORAGE.git
cd ADN_STORAGE
```

**Cách nhanh trên Windows:** mở thư mục `app`, nhấp đúp **`Mo_app.cmd`**. Tệp này tạo môi trường `.venv` của app, cài các thư viện giao diện còn thiếu và mở trình duyệt tại `http://127.0.0.1:8501`. Giữ cửa sổ chạy app trong buổi demo; nhấn `Ctrl+C` để dừng.

**Chạy bằng PowerShell và cài cả thư viện benchmark**, bắt đầu tại thư mục gốc repo:

```powershell
python -m venv app/.venv
app/.venv/Scripts/python.exe -m pip install -r requirements.txt
cd app
.venv/Scripts/python.exe -m streamlit run app.py
```

Nếu cổng 8501 đang có ứng dụng khác, dùng lệnh sau từ thư mục `app`:

```powershell
.venv/Scripts/python.exe -m streamlit run app.py --server.port 8503
```

Trên Linux/macOS, từ thư mục gốc repo:

```bash
python3 -m venv app/.venv
app/.venv/bin/python -m pip install -r requirements.txt
cd app
.venv/bin/python -m streamlit run app.py
```

Giữ hai thư mục `app` và `dna-storage` cạnh nhau. Khi khởi chạy từ terminal, chuyển vào `app` để Streamlit đọc đúng cấu hình và tài nguyên giao diện.

## 6. Benchmark và kết quả minh họa

Repo có sẵn **2.160 lượt benchmark chính trên ba tệp TXT**, 72 cấu hình tổng hợp, với 30 seed cho mỗi cấu hình; ngoài ra có **450 lượt so sánh nhóm XOR 2+1, 4+1 và 8+1**, cùng dùng tệp TXT 800 byte. Điều kiện và kết quả được lưu cùng nhau để có thể đối chiếu.

| Tệp TXT mẫu | Kích thước | Lượt benchmark chính |
| --- | ---: | ---: |
| `sample_short.txt` | 166 byte | 120 |
| `sample_medium.txt` | 800 byte | 1.920 |
| `sample_long.txt` | 1.955 byte | 120 |
| **Tổng** | | **2.160** |

Một lượt là một lần mô phỏng trên một tệp, với một phương án, cấu hình và seed xác định. Nhiều seed tạo nhiều mẫu nhiễu trên cùng tệp. Vì vậy, 2.160 lượt không tương ứng với 2.160 tệp khác nhau; phần lớn lượt chạy tập trung vào tệp 800 byte. Mỗi lần bấm benchmark trong app cũng chỉ xử lý một đầu vào đang chọn.

| Kịch bản benchmark chính | Tệp sử dụng | Điều kiện nhiễu | Số lượt |
| --- | --- | --- | ---: |
| `pure_dropout` | TXT 800 byte | Dropout 0%, 5%, 10%, 15%, 20%; substitution 0% | 600 |
| `mixed_dropout_sub_01pct` | TXT 800 byte | Cùng năm mức dropout; substitution 0,1%/ký hiệu | 600 |
| `pure_substitution` | TXT 800 byte | Substitution 0%, 0,1%, 0,5%, 1%, 2%; dropout 0% | 600 |
| `txt_size_scaling_5pct_01pct` | Cả ba TXT | Dropout 5%; substitution 0,1%/ký hiệu | 360 |

Mỗi điều kiện chạy bốn phương án với 30 seed mỗi phương án. Bộ so sánh nhóm XOR dùng ba cỡ nhóm, năm mức dropout và 30 seed mỗi cấu hình, tổng cộng 450 lượt. Bộ này dùng danh sách seed riêng, được lưu trong JSON điều kiện; vì vậy kết quả nhóm 4+1 có thể khác kết quả XOR trong benchmark chính.

Ví dụ từ bộ benchmark chính: `sample_medium.txt` đúng **800 byte**, khối 32 byte, nhóm XOR tối đa 4 DATA, ba bản khi nhân bản, một lượt đọc mỗi bản lưu, dropout 15%, substitution 0%, 30 seed bắt đầu từ 10300.

| Phương án | Thành công / số lượt | Tỷ lệ phục hồi | Nucleotide tăng thêm so với mã hóa thô |
| --- | ---: | ---: | ---: |
| Không dự phòng | 0/30 | 0% | 0% |
| XOR | 10/30 | 33,33% | 28% |
| Nhân bản | 27/30 | 90% | 200% |
| Kết hợp | 30/30 | 100% | 284% |

Nút **“Dùng cấu hình báo cáo 800 byte”** trong app tái hiện cấu hình trên. Kết quả thể hiện sự đánh đổi trong bộ mẫu đã thử: bổ sung dự phòng giúp tăng khả năng phục hồi, đồng thời tăng lượng dữ liệu lưu. `30/30` là kết quả thực nghiệm trên 30 seed; kết quả này không bảo đảm thành công với mọi mẫu lỗi.

![Tỷ lệ phục hồi theo dropout của bốn phương án](dna-storage/results/chart_dropout_recovery.png)

![Ảnh hưởng của substitution và kích thước tệp](dna-storage/results/chart_substitution_scaling.png)

![So sánh các cỡ nhóm XOR 2+1, 4+1, 8+1](dna-storage/results/group_comparison/chart_group_comparison.png)

- [Kết quả từng lượt benchmark chính](dna-storage/results/benchmark_results.csv)
- [Bảng tổng hợp benchmark chính](dna-storage/results/benchmark_summary.csv)
- [Điều kiện benchmark và SHA-256 các tệp mẫu](dna-storage/results/experiment_conditions.json)
- [Kết quả so sánh cỡ nhóm XOR](dna-storage/results/group_comparison/)
- [24 ca kiểm thử tích hợp T01–T08 trên ba tệp mẫu](dna-storage/results/test_cases.csv)

Tỷ lệ phục hồi toàn tệp = số lượt khớp bytes và SHA-256 / số lượt đã thực sự hoàn thành. Dung lượng tăng thêm = `(tổng nucleotide / (4 × số byte đầu vào) − 1) × 100%`, gồm phần đệm, parity và các bản sao. Đây là lượng dữ liệu dự phòng trong mô hình, chưa phải chi phí tiền tệ.

Thời gian ghi trong CSV là thời gian xử lý bằng Python trên môi trường đã đo. App đo lại trên máy đang chạy. Các giá trị này không đại diện cho thời gian tổng hợp, bảo quản hay giải trình tự ADN ngoài phòng thí nghiệm.

## 7. Chạy kiểm thử và thực nghiệm

Sau khi cài toàn bộ thư viện theo hướng dẫn ở trên, từ thư mục gốc repo:

```powershell
# Kiểm thử lõi: 48 test
cd dna-storage
../app/.venv/Scripts/python.exe -m unittest discover -s tests -v

# Ba ca demo bằng CLI
../app/.venv/Scripts/python.exe -m dnastore.cli demo

# Chạy lại benchmark vào thư mục riêng để giữ số liệu đã bàn giao
../app/.venv/Scripts/python.exe benchmark.py --trials 30 --output results/local_run
../app/.venv/Scripts/python.exe benchmark_groups.py --trials 30 --output results/local_groups

# Kiểm thử phần kết nối app: 9 test
cd ../app
.venv/Scripts/python.exe -m unittest discover -s tests -v
```

Bộ kiểm thử app kiểm tra phục hồi TXT/PNG/PDF và bytes bất kỳ, tái lập seed, tình huống mất gói, tái hiện số liệu báo cáo, dừng benchmark và xuất CSV. Các lượt mô phỏng dùng module thật; mỗi lượt benchmark tạo kho bộ nhớ mới.

Các tệp TXT mẫu được giữ nguyên bytes qua Git bằng `.gitattributes`, tránh việc Windows tự đổi dấu xuống dòng làm sai kích thước hoặc SHA-256 đã ghi trong điều kiện thực nghiệm.

## 8. Cấu trúc repo

```text
ADN_STORAGE/
├── README.md                  # Tổng quan đề tài, app và cách chạy
├── requirements.txt           # Thư viện giao diện, benchmark và kiểm thử
├── app/
│   ├── app.py                 # Giao diện Streamlit
│   ├── engine.py              # Quản lý lượt thử, tổng hợp, xuất dữ liệu
│   ├── Mo_app.cmd             # Mở app trên Windows
│   ├── launch.py              # Khởi động hoặc mở lại app đang chạy
│   ├── styles.css
│   ├── .streamlit/config.toml
│   ├── static/                # Font cục bộ và giấy phép của font
│   └── tests/                 # Kiểm thử phần kết nối giao diện
├── dna-storage/
│   ├── dnastore/              # Bộ điều phối, kho, mã hóa, nhiễu, phục hồi
│   ├── data/samples/          # Ba tệp TXT chuẩn
│   ├── tests/                 # Kiểm thử lõi và tích hợp
│   ├── results/               # CSV, điều kiện thực nghiệm, đồ thị
│   ├── benchmark.py
│   └── benchmark_groups.py
└── reports/                   # Bản báo cáo Word mới nhất khi bàn giao
```

Lõi mô phỏng được tích hợp từ các phần việc của Thái, Trung và Linh. App trong repo này kết nối trực tiếp với lõi ở `dna-storage`, sử dụng `run_simulation()` làm điểm vào cho các lượt thực nghiệm.

## 9. Giới hạn và hướng nghiên cứu tiếp

Đây là mô hình số của kênh lưu trữ ADN. Mô hình hiện xét mất gói và thay thế ký hiệu; chưa xét chèn/xóa nucleotide (InDel), sai lệch khuếch đại PCR, ràng buộc GC/homopolymer hay lựa chọn phân tử bằng primer trong một kho ADN thực. Định danh và metadata được quản lý bằng phần mềm, chưa mô phỏng đầy đủ độ tin cậy của chính các thông tin quản lý này.

Các chi phí tổng hợp, đọc, bảo quản, vận chuyển và năng lượng của quy trình thực chưa được đo. Ba tệp TXT nhỏ hiện có chưa đủ để khái quát kết quả cho tệp lớn, dữ liệu đa dạng hoặc định dạng khác. Hướng nghiên cứu tiếp là mở rộng mô hình lỗi sát thực nghiệm hơn, dùng dữ liệu lỗi thực, đánh giá các mã dự phòng khác và xây dựng mô hình chi phí đầu cuối. Những kết quả hiện có giúp so sánh cơ chế phục hồi trong phạm vi mô phỏng đã công bố.

Xem [báo cáo Word đầy đủ](reports/Bao_cao_KTMT_ADN_ket_luan_tu_so_lieu.docx).
