# Quản trị trên gói Firebase Spark

Mở Cài đặt → Khu vực quản trị bằng tài khoản có role admin.
Các màn dùng Firestore SDK trực tiếp và kiểm tra quyền bằng Firestore rules.

Màn quản trị có các mục Tổng quan, Người dùng, Nội dung và Nhật ký.
Mở Nội dung để quản lý bài học, ký hiệu hoặc danh mục. Menu nguồn dữ liệu
cho biết bạn đang làm việc trên Firebase hay SQLite của thiết bị.
Để xem dữ liệu đã đồng bộ của một tài khoản, tìm email trong Người dùng,
chọn Xem rồi chọn Hoạt động. Sự kiện mới nhất theo thời điểm đồng bộ xuất hiện
trước. Bộ lọc áp dụng cho các trang đã tải và có nút Tải thêm.
Danh sách Người dùng mặc định là Tất cả và lắng nghe toàn bộ hồ sơ Firestore
cùng phân quyền, tự cập nhật khi có thay đổi. Hồ sơ đã xóa vẫn được loại khỏi danh sách.
Ngày 25/11/2026 đã nhập đủ 3 tài khoản Authentication hiện tại vào Firestore.
Tài khoản đăng ký/đăng nhập từ app tự tạo hồ sơ nếu chưa có.
Nếu tạo tài khoản mới trực tiếp trong Firebase Console và muốn hiển thị ngay
trước lần đăng nhập đầu tiên, chạy từ thư mục Flutter:

```powershell
./tool/admin/sync-auth-users.ps1
```

Script sử dụng phiên Firebase CLI có quyền quản lý dự án, chỉ lấy UID/email/tên/
trạng thái disabled, không xuất mật khẩu và giữ nguyên các hồ sơ đang có.
Nhãn Online đo app đang ở foreground và có heartbeat được Firestore xác nhận.
Mỗi thiết bị gửi heartbeat 45 giây; rời app hoặc đăng xuất gửi Offline.
Khi mất mạng hoặc app bị tắt đột ngột, trạng thái hết hạn sau 90 giây, giao diện
đánh giá lại mỗi 15 giây. Nhiều thiết bị dùng chung tài khoản sẽ Online nếu còn
ít nhất một thiết bị hoạt động. Thiết bị cần cập nhật app mới để gửi heartbeat.
Người dùng có nút Xem, Sửa hồ sơ, Phân quyền, Cấm/Bỏ cấm và Đánh dấu xóa.
Sửa hồ sơ chỉ cập nhật tên hiển thị. UID và email xuất hiện để đối chiếu.
Online/Offline cho biết trạng thái kết nối của app. Được phép truy cập,
Bị khóa và Đã cấm cho biết quyền của tài khoản.
Lọc Đang hiển thị, Đã cấm hoặc Tất cả để quản lý người dùng.
Cấm tài khoản chuyển phiên đã đăng nhập sang màn hình chặn khi nhận được
trạng thái từ Firebase. Trường hidden đã có được dùng cho lệnh cấm, nên hồ sơ
đã ẩn từ phiên bản cũ cũng thuộc phạm vi này. Bỏ cấm giữ nguyên khóa đã đặt
riêng qua Phân quyền. Firestore rules chặn đồng bộ và heartbeat của tài khoản
bị cấm. Thiết bị đang ngoại tuyến nhận trạng thái mới khi kết nối lại.

Đánh dấu xóa chặn tài khoản và bỏ hồ sơ khỏi danh sách quản trị. Để xóa vĩnh
viễn thông tin đăng nhập, chọn đúng UID trong Firebase Console →
Authentication → Users và xóa tài khoản ở đó. Nếu cần xóa cả lịch sử đồng bộ,
xóa riêng cây dữ liệu users/{uid} cùng các sự kiện con trong Firestore.
Tài khoản quản trị hiện tại và quản trị viên khác được bảo vệ khỏi cấm hoặc
đánh dấu xóa trong app.
Bài học có nút Thêm bài học, Xem, Sửa, Xóa, kèm số câu và trạng thái.

## Cập nhật

Từ thư mục Flutter chạy:

```powershell
npx --yes firebase-tools deploy --only firestore:rules --project danentang-f803c
./tool/sync_server/run-app.ps1 -Reinstall
```

Không cần triển khai Cloud Functions. Mã Functions cũ còn ở functions/ để
tham khảo, app hiện tại không gọi hàm đó.

## Dữ liệu

- Firebase quản lý bản nháp, xuất bản, ẩn, xóa ký hiệu, danh mục, bộ bài và nhật ký.
- Người dùng là hồ sơ trong collection users. Có thể thêm hồ sơ bằng UID lấy từ
  Authentication, sửa tên/email hồ sơ, xóa hồ sơ, sửa vai trò và khóa quyền học tập/
  đồng bộ. Thay đổi email hồ sơ không đổi email đăng nhập Authentication.
- Hồ sơ của tài khoản đang đăng nhập được cập nhật tự động khi mở phiên.
  Các tài khoản cũ cần mở lại app mới để tạo hồ sơ, hoặc quản trị viên thêm theo UID.
- Tài khoản Authentication tạo/xóa/đổi mật khẩu trong Firebase Console.
- Lịch sử Firebase đọc theo UID, phân trang 30 bản ghi. Có thể xem chi tiết, sửa
  mô tả summary và xóa sự kiện. Payload đồng bộ là dữ liệu gốc độc lập với summary.
  Xóa sự kiện không xóa dữ liệu đã được tải về một thiết bị khác.
- Bật Dữ liệu SQLite trên thiết bị để tạo, sửa, xuất bản, ẩn và xóa nội dung
  cục bộ. Bản cục bộ được ưu tiên so với catalog cloud đã tải trên thiết bị đó.
- Nút xem lịch sử SQLite đọc các bản ghi tài khoản hiện tại trên thiết bị,
  cho sửa ghi chú và xóa qua repository hiện có.
- SQLite của thiết bị người dùng khác chỉ có thể xem khi họ đã đồng bộ dữ liệu
  lên Firebase và quản trị viên biết UID.

## Nghiệm thu

Dùng ba vai trò để kiểm tra người học không ghi admin_*, quản lý nội dung chỉ
ghi nháp, quản trị viên CRUD được nội dung và phân quyền. Mở hai phiên chỉnh sửa
cùng mục để kiểm tra revision cũ bị từ chối. Xuất bản B,A,B, mở Học tập để kiểm tra
thứ tự. Lưu nháp lại và xác nhận người học vẫn dùng bản xuất bản cũ. Kiểm tra
xóa/ẩn và nội dung SQLite vẫn tồn tại sau refresh Firebase.

