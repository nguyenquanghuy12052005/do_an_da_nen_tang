# Firebase cho LingoSign Android

1. Trên https://console.firebase.google.com/, đăng ký app Android với package **com.lingosign.lingosign_ai** và tải google-services.json.
2. Bật Email/Password ở Authentication → Sign-in method. Tạo Firestore Database mặc định.
3. Trong Firestore → Rules, xem lại và Publish nội dung firestore.rules. Quy tắc chỉ cho phép truy cập dữ liệu của UID đăng nhập.
4. Từ thư mục Flutter, chạy trong PowerShell:

    .\tool\sync_server\configure-firebase.ps1 -GoogleServicesJson 'C:\path\google-services.json'
    .\tool\sync_server\run-app.ps1 -Reinstall

Cấu hình sinh trong .sync-demo được Git bỏ qua. Launcher sẽ dùng Firebase thay server Python khi có cấu hình.

- Cài đặt → Đăng nhập → Tạo tài khoản. Đăng nhập lần đầu cần mạng.
- Bật đồng bộ. Tắt mạng, nhận diện chữ, làm bài luyện và xem hàng đợi. Mở lại app khi vẫn offline để kiểm tra SQLite giữ dữ liệu.
- Bật lại mạng. Chờ hàng đợi về 0, xem Firestore ở users/{uid}/syncEvents. Đăng nhập tài khoản khác để kiểm tra dữ liệu riêng. Thử tải về ở thiết bị khác với tài khoản ban đầu.
- Ảnh camera, yêu thích và ghi chú chỉ lưu trên thiết bị. Lịch sử khách không chuyển vào tài khoản mới.
# Dữ liệu đồng bộ theo từng người dùng

Trong Firestore, mở `users/{uid}/practiceSessions` để xem danh sách buổi luyện.
Mỗi tài liệu là một buổi. Trường `targets` có đủ câu hỏi theo thứ tự và
`answers` có đáp án đã ghi, kèm số câu, ký hiệu yêu cầu, ký hiệu nhận được,
kết quả, điểm tin cậy và thời điểm trả lời.

Mở `users/{uid}/recognitionHistory` để xem lịch sử nhận diện. Mỗi lần lưu
có một tài liệu. Khi xóa, tài liệu đó có thêm thời điểm `deletedAt`.
Trong app quản trị, mở Người dùng → Xem → Hoạt động, rồi chọn Bài luyện hoặc
Nhận diện. Hai danh sách hiển thị mục mới trước.

`syncEvents` là nhật ký kỹ thuật dùng để đồng bộ với thiết bị chạy bản cũ.
Giữ các sự kiện gốc để thiết bị có thể tiếp tục đọc dữ liệu theo con trỏ.
Quyền, trạng thái online, nhật ký quản trị và nội dung xuất bản đã nằm
trong các collection riêng.

Để sắp xếp lại dữ liệu đã ghi bởi APK cũ, chạy từ thư mục Flutter:

```powershell
.\tool\admin\organize-sync-data.ps1
.\tool\admin\organize-sync-data.ps1 -Apply
```

Lệnh đầu báo số tài liệu sẽ tạo hoặc cập nhật. Lệnh thứ hai chỉ ghi hai
collection đã tổ chức, giữ nhật ký gốc và giữ phiên bản dài hơn hoặc
yêu cầu xóa mới hơn khi chạy lại. Triển khai Firestore rules trước khi
phân phối APK dùng hai collection mới.
