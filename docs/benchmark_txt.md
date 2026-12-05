# Phạm vi thực nghiệm trên tệp TXT

Tài liệu này mô tả bộ số liệu được bàn giao trong repo. **Toàn bộ benchmark định lượng hiện tại sử dụng ba tệp TXT mẫu tự tạo.** Mục tiêu là khảo sát cơ chế dự phòng trong các điều kiện mô phỏng đã xác định.

## Dữ liệu đầu vào

| Tệp | Kích thước | Lượt trong benchmark chính | Lượt so sánh nhóm XOR |
| --- | ---: | ---: | ---: |
| [`sample_short.txt`](../dna-storage/data/samples/sample_short.txt) | 166 byte | 120 | 0 |
| [`sample_medium.txt`](../dna-storage/data/samples/sample_medium.txt) | 800 byte | 1.920 | 450 |
| [`sample_long.txt`](../dna-storage/data/samples/sample_long.txt) | 1.955 byte | 120 | 0 |
| **Tổng** | | **2.160** | **450** |

Kích thước trên là số byte thực tế, không phải số ký tự. Kích thước và SHA-256 của từng tệp được ghi trong [điều kiện benchmark chính](../dna-storage/results/experiment_conditions.json). `.gitattributes` giữ nguyên bytes của các tệp mẫu khi clone trên Windows.

Một **lượt mô phỏng** tương ứng với một tệp, một phương án dự phòng, một cấu hình nhiễu và một seed. Thử nhiều seed tạo nhiều mẫu lỗi trên cùng tệp; số lượt chạy không phải số tệp khác nhau.

## Benchmark chính: 2.160 lượt

Cấu hình chung: khối 32 byte, nhóm XOR tối đa 4 DATA, ba bản khi nhân bản, một lượt đọc mỗi bản lưu. Mỗi điều kiện chạy cả bốn phương án `NONE`, `XOR_PARITY`, `REPLICATION_3X`, `HYBRID`, với 30 seed cho mỗi phương án.

| Kịch bản trong CSV | Tệp sử dụng | Các mức nhiễu | Số lượt |
| --- | --- | --- | ---: |
| `pure_dropout` | TXT 800 byte | Dropout 0%, 5%, 10%, 15%, 20%; substitution 0% | 600 |
| `mixed_dropout_sub_01pct` | TXT 800 byte | Cùng năm mức dropout; substitution 0,1%/ký hiệu | 600 |
| `pure_substitution` | TXT 800 byte | Substitution 0%, 0,1%, 0,5%, 1%, 2%; dropout 0% | 600 |
| `txt_size_scaling_5pct_01pct` | Cả ba TXT | Dropout 5%; substitution 0,1%/ký hiệu | 360 |
| **Tổng** | | | **2.160** |

Ba kịch bản đầu có `5 mức × 4 phương án × 30 seed = 600 lượt` mỗi kịch bản. Kịch bản kích thước có `3 tệp × 4 phương án × 30 seed = 360 lượt`.

Với cấu hình 30 lượt, seed của ba kịch bản đầu lần lượt bắt đầu tại 10000, 20000 và 30000; tăng 100 cho mỗi mức nhiễu, sau đó tăng 1 cho mỗi lượt trong mức. Kịch bản kích thước dùng seed 40000–40029 cho cả ba tệp. Danh sách seed cụ thể của từng lượt nằm trong CSV và được sinh bởi [benchmark.py](../dna-storage/benchmark.py).

- [Kết quả từng lượt: 2.160 dòng dữ liệu](../dna-storage/results/benchmark_results.csv)
- [Tổng hợp: 72 cấu hình](../dna-storage/results/benchmark_summary.csv)
- [Đồ thị dropout](../dna-storage/results/chart_dropout_recovery.png)
- [Đồ thị substitution và kích thước tệp](../dna-storage/results/chart_substitution_scaling.png)

## So sánh nhóm XOR: 450 lượt

Bộ này chỉ dùng `sample_medium.txt` 800 byte, phương án `XOR_PARITY`, khối 32 byte, một bản lưu, một lượt đọc, substitution 0%. So sánh nhóm 2+1, 4+1, 8+1 trên năm mức dropout 0%, 5%, 10%, 15%, 20%, với 30 seed cho mỗi cấu hình:

`3 cỡ nhóm × 5 mức dropout × 30 seed = 450 lượt`.

Các nhóm dùng cùng danh sách seed tại mỗi mức dropout. Bộ seed được ghi đầy đủ trong [điều kiện so sánh nhóm](../dna-storage/results/group_comparison/experiment_conditions.json). Do dùng bộ seed riêng, kết quả nhóm 4+1 ở đây có thể khác kết quả XOR trong benchmark chính.

- [Kết quả từng lượt](../dna-storage/results/group_comparison/benchmark_results.csv)
- [Tổng hợp: 15 cấu hình](../dna-storage/results/group_comparison/benchmark_summary.csv)
- [Đồ thị so sánh nhóm](../dna-storage/results/group_comparison/chart_group_comparison.png)
- [Script chạy lại](../dna-storage/benchmark_groups.py)

## Phân biệt benchmark, kiểm thử và app

- **Benchmark:** các lượt đo có điều kiện, seed, tỷ lệ phục hồi, lượng dự phòng và thời gian; bộ đã bàn giao chỉ dùng TXT.
- **Kiểm thử:** kiểm tra hành vi đúng/sai của chương trình. Bộ test có thêm bytes nhị phân và dữ liệu mang định dạng PNG/PDF để kiểm tra tính nguyên vẹn; các trường hợp này chưa tạo thành bộ benchmark cho PNG/PDF.
- **App:** mỗi phiên benchmark chạy trên một đầu vào được chọn, lặp lại theo seed và các phương án đã chọn. Nút cấu hình báo cáo dùng TXT 800 byte, dropout 15%, substitution 0%, 30 seed từ 10300. Kết quả kỳ vọng lần lượt là 0/30, 10/30, 27/30, 30/30 cho Không dự phòng, XOR, Nhân bản và Kết hợp.

## Cách hiểu kết quả

Một lượt chỉ thành công khi đầu ra khớp từng byte và SHA-256 với đầu vào. Tỷ lệ phục hồi là số lượt thành công chia cho số lượt đã hoàn thành. Dung lượng dự phòng được tính theo số nucleotide tăng thêm so với `4 × số byte đầu vào`, gồm cả phần đệm, parity và bản sao. Thời gian là thời gian thực thi Python trong môi trường đã ghi.

Kết luận được giới hạn ở các tệp và cấu hình đã thử. Phần lớn lượt sử dụng tệp 800 byte; ba tệp TXT nhỏ chưa đại diện cho tập dữ liệu lớn hoặc đa dạng. Kết quả 30/30 không phải cam kết phục hồi mọi mẫu lỗi. Các số đo hiện tại chưa cho biết chi phí tiền tệ hay thời gian của một hệ thống ADN vật lý.

## Chạy lại

Sau khi cài thư viện theo [README chính](../README.md), chạy các lệnh sau từ thư mục `dna-storage`. Kết quả mới được ghi riêng để giữ bộ số liệu đã bàn giao:

```powershell
../app/.venv/Scripts/python.exe benchmark.py --trials 30 --output results/local_run
../app/.venv/Scripts/python.exe benchmark_groups.py --trials 30 --output results/local_groups
```
