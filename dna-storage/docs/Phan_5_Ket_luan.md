# Phần 5. Kết luận, giới hạn và hướng phát triển

## 5.1. Đề tài đã mô phỏng được điều gì?

Đề tài nghiên cứu một câu hỏi của kiến trúc hệ thống lưu trữ: khi dữ liệu được ghi bằng bốn ký hiệu ADN là A, T, G, C, làm thế nào để đọc lại đúng tệp ban đầu nếu một phần thông tin bị mất hoặc bị đọc sai? Để khảo sát câu hỏi này, nhóm đã xây dựng bằng Python một mô hình có cả đường ghi và đường đọc.

Khi ghi, hệ thống chia tệp thành các khối byte, mã hóa từng khối thành chuỗi ADN và gắn số thứ tự để có thể ghép lại tệp. Tùy cấu hình, hệ thống lưu thêm bản sao hoặc gói dự phòng. Khi đọc, chương trình tạo các bản đọc có thể thiếu cả gói hoặc sai một số ký hiệu. Bộ phục hồi chỉ sử dụng các bản đọc còn lại và thông tin mô tả tệp. Sau khi các khối được ghép lại, bộ điều phối mới so từng byte và đối chiếu mã băm SHA-256 với tệp gốc để đánh giá kết quả.

Ví dụ, câu `DAI HOC BACH KHOA HA NOI` được chia thành bốn khối, mỗi khối sáu byte. Nếu mất khối thứ hai, số thứ tự cho hệ thống biết vị trí đang trống, nhưng riêng số thứ tự không cho biết sáu byte bị mất là gì. Khi ba khối kia và gói dự phòng của nhóm còn nguyên, bộ phục hồi tính lại được đoạn `C BACH` rồi đặt nó vào đúng vị trí. Nếu thiếu thêm một khối dữ liệu trong cùng nhóm, thông tin dự phòng ấy không còn đủ và hệ thống báo thất bại.

## 5.2. Giá trị và kết luận của đề tài

**Giá trị của mô hình là cho phép kiểm chứng một thiết kế lưu trữ từ đầu đến cuối.** Người học có thể chọn một tệp, chủ động gây ra một lỗi, quan sát thông tin nào còn lại và kiểm tra xem từng byte có được khôi phục đúng hay không. Ví dụ trên làm rõ ba nhiệm vụ trong kiến trúc: số thứ tự xác định khối cần tìm, CRC-32 giúp phát hiện một khối đọc sai, còn bản sao hoặc gói dự phòng cung cấp thông tin để phục hồi. Bước kiểm tra cuối cho biết toàn bộ các khối đã tạo lại đúng tệp hay chưa.

Thực nghiệm cho thấy việc đọc lại thành công phụ thuộc vào lượng và cách tổ chức dữ liệu dự phòng. Chẳng hạn, với tệp 800 byte chia thành khối 32 byte, xác suất mất mỗi gói là 15% và không có lỗi thay ký hiệu, phương án chỉ lưu 25 gói dữ liệu phục hồi đúng 0/30 lượt. Thêm bảy gói dự phòng XOR nâng kết quả lên 10/30 lượt với 32 gói lưu. Khi lưu ba bản của cả dữ liệu lẫn gói dự phòng, hệ thống đạt 30/30 lượt với 96 gói lưu. Đây là kết quả quan sát trong cùng một điều kiện thử. [Kết quả thực nghiệm của nhóm](../results/benchmark_summary.csv)

Từ đó, nhóm kết luận rằng khả năng biểu diễn tệp bằng A, T, G, C mới giải quyết bước ghi dữ liệu. Để dữ liệu còn sử dụng được sau một lần đọc có lỗi, hệ thống phải nhận diện đúng các khối, có đủ thông tin để bù phần bị mất và xác minh được tệp sau khi ghép. Mô hình cho phép đo chi phí của các quyết định ấy bằng hai đại lượng cụ thể: số gói phải lưu và số lần đọc lại đúng toàn bộ tệp.

## 5.3. Giới hạn của kết quả

**Ranh giới giữa mô phỏng và lưu trữ vật lý.** Trong chương trình, một chuỗi ADN là một dãy ký tự và kho tìm các gói theo mã tệp như `F01`. Nhóm chưa mô phỏng việc tổng hợp, bảo quản và chọn đọc các phân tử trong một mẫu ADN thật. Cách mã hóa hiện tại cũng chưa kiểm soát tỷ lệ G, C hoặc độ dài của các dãy ký hiệu giống nhau liên tiếp. Vì vậy, số gói và số ký hiệu trong báo cáo mô tả chi phí lưu trữ của mô hình. Mật độ lưu trữ vật lý, tuổi thọ dữ liệu và thời gian đọc một mẫu ADN thật nằm ngoài phạm vi các phép đo này. Truy xuất riêng từng tệp từ kho ADN vật lý đã được khảo sát trong nghiên cứu của Organick và cộng sự. [Organick và cộng sự, Nature Biotechnology, 2018](https://doi.org/10.1038/nbt.4079)

**Các giả định khi đọc.** Kênh lỗi hiện làm mất gói hoặc thay ký hiệu, chẳng hạn A bị đọc thành G. Lỗi chèn hoặc mất một ký hiệu bên trong chuỗi có thể làm lệch tất cả vị trí phía sau, trong khi cơ chế bỏ phiếu hiện so sánh các bản đọc theo cùng vị trí. Chương trình còn giả định số thứ tự gói và CRC-32 đi kèm bản đọc được giữ nguyên. Kết quả về khả năng phục hồi phụ thuộc vào các giả định này.

**Phạm vi thực nghiệm.** Bộ tệp thử gồm ba tệp TXT nhỏ. Mỗi điều kiện benchmark có 30 lượt chạy. Kết quả 30/30 cho thấy phương án đã vượt qua toàn bộ mẫu lỗi của điều kiện đó. Việc đánh giá độ tin cậy với tệp lớn hơn, nhiều tệp trong cùng kho hoặc các lỗi xuất hiện đồng thời cần thêm dữ liệu thử.

## 5.4. Hướng phát triển của hệ thống

**Mở rộng mô hình đọc để xử lý bản đọc bị lệch.** Bước tiếp theo là bổ sung lỗi chèn và xóa ký hiệu, đồng thời cho phép các gói có số bản đọc khác nhau. Bộ phục hồi cần xác định lại các vị trí tương ứng giữa những bản đọc trước khi bỏ phiếu. Hiệu quả của thay đổi này có thể đánh giá bằng tỷ lệ phục hồi đúng toàn tệp và số lượt đọc cần dùng trên cùng bộ dữ liệu TXT.

**Khảo sát truy xuất một tệp trong kho nhiều tệp.** Hiện tại, phần mềm đã biết mã tệp và lấy trực tiếp các gói thuộc mã đó. Một bài toán gần với nhu cầu sử dụng hơn là trộn bản đọc của nhiều tệp, yêu cầu đọc một tệp cụ thể, rồi đánh giá khả năng nhận diện đúng gói khi thông tin nhận dạng bị thiếu hoặc sai. Hai phép đo có ý nghĩa là số bản đọc phải xét và tỷ lệ lấy lại đúng tệp được yêu cầu.

**Xác định mức dự phòng phù hợp với nhu cầu lưu trữ.** Nhóm có thể thử tệp TXT lớn hơn, tăng số lần chạy và bổ sung tình huống nhiều bản sao cùng mất. Thay vì ấn định một cấu hình cho mọi trường hợp, hệ thống có thể so sánh các cấu hình theo một yêu cầu cụ thể, chẳng hạn tìm phương án dùng ít gói nhất mà vẫn đạt tỷ lệ phục hồi mục tiêu trên tập thử. Hướng này phát triển trực tiếp giá trị của đề tài: dùng mô phỏng để lựa chọn cách tổ chức một kho lưu trữ trước khi thử nghiệm trên phương tiện vật lý.
