# Phòng thử nghiệm lưu trữ ADN

App Streamlit dùng trực tiếp lõi trong thư mục `../dna-storage/dnastore`.
Đặt hai thư mục `app` và `dna-storage` cạnh nhau khi bàn giao.

**Phạm vi benchmark đã bàn giao: ba tệp TXT mẫu.** App có thể nhận TXT, PNG và PDF, nhưng các bảng và đồ thị của đề tài hiện chỉ dùng TXT. Kiểm thử phục hồi tệp nhị phân không được tính thành benchmark định lượng. Xem phạm vi và cách đếm lượt trong [README chính](../README.md).

## Mở app

Trên Windows, nhấp đúp `Mo_app.cmd`. App dùng môi trường riêng `.venv`.
Lần mở đầu trên máy mới cần Python và mạng để cài các gói trong `requirements.txt`.
Giữ cửa sổ chạy app trong buổi demo. Đóng cửa sổ đó hoặc nhấn Ctrl+C để dừng máy chủ.
Nếu app đã chạy, nhấp đúp sẽ mở lại trang trên trình duyệt.
Sau khi chỉnh mã nguồn, dừng máy chủ và mở lại app để nạp phiên bản mới.

Chạy từ terminal tại thư mục `app` bằng lệnh sau.

```powershell
.venv\Scripts\python.exe -m streamlit run app.py
```

## Sử dụng

1. Nhập văn bản hoặc tải TXT, PNG, PDF. Văn bản nhập trực tiếp dùng UTF-8.
2. Chọn một hoặc nhiều phương án. Mặc định chọn cả bốn.
3. Đặt kích thước khối, cỡ nhóm XOR, số bản lưu, số lượt đọc, xác suất lỗi và seed.
4. Chạy một lượt để kiểm tra tình huống cụ thể, hoặc benchmark nhiều seed để quan sát tỷ lệ phục hồi.
5. Xuất CSV tổng hợp, CSV từng lượt và cấu hình JSON. Tệp phục hồi được tải ở tab riêng sau khi khớp bytes và SHA-256.

Nút cấu hình báo cáo chọn tệp 800 byte, khối 32 byte, nhóm 4+1, ba bản khi nhân bản, một lượt đọc,
mất gói 15%, thay ký hiệu 0%, 30 seed từ 10300. Số lượt thành công kỳ vọng của bộ mẫu là
0/30, 10/30, 27/30, 30/30 theo thứ tự Không dự phòng, XOR, Nhân bản và Kết hợp.
Thời gian chạy được đo trên máy đang mở app.

Mỗi lần chạy benchmark trong app dùng một đầu vào đang chọn. Ví dụ, chọn `sample_medium.txt` và 30 lượt nghĩa là chạy cùng tệp đó với 30 seed cho mỗi phương án. App không tự chạy lần lượt cả ba tệp mẫu trong một phiên benchmark.

## Cách tính và phạm vi

- Mỗi lượt dùng kho bộ nhớ mới và các mô-đun thật qua `run_simulation`.
- Cùng danh sách seed cho các phương án. Số gói khác nhau có thể tạo mẫu lỗi khác nhau.
- Phục hồi thành công cần khớp từng byte và SHA-256. Một lượt chỉ cho kết quả của tình huống đó.
- Dung lượng tăng được tính từ tổng ký hiệu ADN so với `4 × số byte đầu vào`, gồm PARITY, bản sao và đệm.
- Thời gian trung bình gồm cả lượt thất bại. Tệp được nạp vào RAM trước khi đo.
- Khi dừng benchmark, bảng dùng mẫu số là số lượt thực sự đã hoàn thành của từng phương án.
- Ở benchmark, tệp tải xuống là tệp từ lượt thành công đầu tiên của phương án được chọn, có ghi seed.
- Tình huống ép mất DATA loại mọi bản sao của DATA đó. Mất ngẫu nhiên xét độc lập từng bản lưu.

## Kiểm thử

```powershell
.venv\Scripts\python.exe -m unittest discover -s tests -v
```

`engine.py` xử lý phiên thực nghiệm, `app.py` dựng giao diện, `styles.css` chứa định dạng.
CSV được tạo cho tải xuống trong app. Bộ benchmark gốc nằm trong `../dna-storage/results`.
