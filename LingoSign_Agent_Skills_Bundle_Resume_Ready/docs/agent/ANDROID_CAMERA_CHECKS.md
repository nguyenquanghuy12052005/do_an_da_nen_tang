# Android device checks

## Bản 1.0.1 · Nhận diện và quyền truy cập

- Kiểm tra phiên bản ở cuối Cài đặt. Tắt tự lưu, xác nhận một chữ đúng,
  sửa một chữ AI đoán sai rồi lưu. Kiểm tra chữ đã sửa và ghi chú dự đoán
  ban đầu trong Lịch sử trên cùng thiết bị.
- Ghép ít nhất hai chữ, thêm khoảng trắng, xóa ký tự cuối và bấm Đọc.
  Thử khi bật chế độ máy bay với giọng tiếng Việt đã tải. Sau đó kiểm tra
  thông báo trên thiết bị chưa cài giọng ngoại tuyến.
- Trên dự án thử có rules mới, dùng một máy làm admin và một máy làm người học.
  Cấm tài khoản thử khi máy học đang mở ứng dụng. Kiểm tra màn hình khóa
  và quyền đồng bộ. Bỏ cấm rồi kiểm tra quyền truy cập. Lặp lại khi máy học
  ngoại tuyến và xác nhận trạng thái thay đổi sau khi kết nối lại.
- Để đo nhận diện, chọn trước một nhóm chữ có mẫu đã xác minh. Lặp cùng
  số lượt cho từng chữ, người thử và điều kiện sáng. Ghi phiên bản, thiết
  bị, chữ mục tiêu, dự đoán cuối hoặc chưa rõ, và thời gian từ khi tay vào
  khung đến khi app báo kết quả. Dùng các lượt thử để tính tỷ lệ đúng,
  tỷ lệ chưa rõ và độ trễ trung vị. Lưu riêng các lượt phải sửa thủ công.

## TASK-006 · Camera lifecycle

Status: **NOT_RUN**. Widget tests verify UI state and lifecycle orchestration with a fake gateway, not the native camera plugin.

Use a physical Android device with API 24+ and the debug app installed. Record device model, Android version, APK/build command, test date, and pass/fail evidence in `TEST_EVIDENCE.md`.

1. Launch the app as guest. Confirm the camera is off and no permission prompt appears before tapping **Bắt đầu camera**.
2. Tap **Bắt đầu camera** and deny the permission. Confirm a clear error and retry button; no crash or preview.
3. Grant camera permission in Android Settings, return, and retry. Confirm a live front camera preview (or fallback if no front camera), with expected rotation and mirroring.
4. Tap **Dừng camera**. Confirm preview disappears and Android's camera privacy indicator turns off.
5. Start again; switch apps, lock/unlock, and return. Confirm camera closes in background and preview reopens without a second concurrent session.
6. Repeat start/stop and background/resume several times. Check camera release, memory, and exceptions in `adb logcat`.
7. Confirm no microphone permission prompt appears and no camera or audio data is saved/uploaded.

Mark TASK-006 done after these checks pass on a physical device.
