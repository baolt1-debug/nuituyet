# Kho Núi Tuyết · Xuất nhập tồn

Web ghi phiếu nhập/xuất và xem tồn kho, dữ liệu trên Supabase (project `nui-tuyet`).

## Cấu trúc

| Đường dẫn | Vai trò |
|---|---|
| `web/index.html` · `style.css` · `app.js` | Trang web. Sidebar có các chức năng Tồn kho, Nhập / Xuất, Lịch sử, Danh mục. Bấm một dòng tồn để xem thẻ kho. Tab đang mở ghi trên địa chỉ web (`#lichsu`, `#phieu`…) nên tải lại trang vẫn ở đúng chỗ. Mở `index.html` bằng trình duyệt là chạy. Tên 5 kho khai báo ở `NHOM_KHO` trong `app.js`. |
| `supabase/01…19_*.sql` | Lịch sử thay đổi database, **đã chạy hết** trên Supabase theo thứ tự. Chỉ để tham khảo, không chạy lại. File 14 xóa sạch dữ liệu kho và đổ ~1,3 triệu phiếu giả (~400MB); dữ liệu thật trước đó được chép vào schema `sao_luu`. File 16 thêm giữ chỗ (bảng `giu_cho`): phiếu xuất đang soạn giữ số lượng 5 phút để nhiều người cùng xuất một mã không lấn nhau; file 17 cho admin trả chỗ người khác giữ quá lâu; file 18 đổi thành khóa cả mã: ai chọn Tên SAP + Batch thì người khác không lập phiếu mã đó được và thấy dòng bị khóa ở bảng Tồn; file 19: chỉ baolt1@daidung.vn được mở khóa. |
| `supabase/functions/tao-nguoi-dung` | Edge Function tạo tài khoản và đặt lại mật khẩu (cần secret key nên không chạy trên trình duyệt). Chỉ admin gọi được. |
| `hop_nhat.py` | Gộp các sheet của `nui-tuyet.xlsx` thành `nui-tuyet-hop-nhat.xlsx` (DuLieu + DanhMuc). Dùng một lần lúc chuyển dữ liệu. |
| `day_len_supabase.py` | Đẩy file gộp lên Supabase. Đã chạy; tự dừng nếu bảng đã có dữ liệu. |

## Quy tắc nghiệp vụ (nằm ở database, web chỉ báo trước)

- **Tồn** = khóa *Tên SAP + Batch*; Nhập và Tồn đầu cộng, Xuất trừ. Chiều lấy theo Loại hình, số lượng lấy trị tuyệt đối.
- **Chống âm kho**: phiếu Xuất làm tồn dưới 0 bị từ chối, kể cả khi 2 người xuất cùng lúc.
- **Chống âm vị trí**: phiếu Xuất cũng không được vượt tồn tại vị trí xuất (vị trí so khớp không phân biệt hoa/thường). Xuất không ghi vị trí = lấy từ nhóm "Chưa ghi vị trí" của các phiếu cũ.
- **Tồn đầu** chỉ có trong dữ liệu cũ (phiếu chỉ còn Xuất / Nhập); database vẫn chỉ cho 1 lần mỗi mã.
- **Bảng `ton_kho`** lưu sẵn tồn theo từng Tên SAP + Batch (để tìm nhanh). Trigger trên `giao_dich` tính lại đúng mã vừa có phiếu, theo công thức trong view `ton_kho_tinh`.
- **Phiếu không sửa/xóa được**: ghi sai thì ghi phiếu ngược lại.
- **Danh mục** là gợi ý nhập liệu, không phân biệt hoa/thường; giá trị mới trong phiếu tự được thêm vào. Các ô Tên SAP, Batch, Đvt, Vị trí, Chủng loại là combobox: gõ để lọc (không cần dấu), chọn "+ Thêm …" để thêm ngay vào danh mục.
- **Người cập nhật** tự lấy tài khoản đăng nhập.
- Tài khoản tạo bằng tên đăng nhập (không cần email) được lưu trong Supabase Auth thành `<tên>@nuituyet.local`; web tự thêm/bỏ đuôi này (`thanhEmail`, `tenTk` trong app.js). Tài khoản này không nhận được email, nên quên mật khẩu thì admin bấm **Đặt lại mật khẩu** ở tab Người dùng.
- **Đặt lại mật khẩu**: baolt1@daidung.vn đặt lại được cho mọi tài khoản; admin khác chỉ cho nhân viên và chính mình (`public.duoc_dat_lai_mat_khau`, file 13). Mỗi lần đặt lại được ghi vào nhật ký (không lưu mật khẩu).
- **Vai trò**: admin / nhân viên (bảng `nguoi_dung`). Chỉ admin thấy tab Người dùng (tạo tài khoản).
- **Nhật ký** (`nhat_ky`) ghi mọi thêm/sửa/xóa phiếu, danh mục, người dùng. Chỉ baolt1@daidung.vn xem và khôi phục được (database so theo id trong `private.xem_nhat_ky()`, file 12; đổi người thì sửa id đó và hằng email trong `khoiDong` của app.js). Bấm Khôi phục để đảo ngược: lưu phiếu → hủy phiếu (không cho nếu làm âm kho), hủy phiếu → ghi lại, danh mục → trả như cũ. Phải khôi phục từ thao tác mới nhất trở về.
- Khoảng trắng thừa trong Tên SAP/Batch được gộp, để "M24X  105" và "M24X 105" là một mã.

## Quản trị (Supabase Dashboard)

- Tạo tài khoản nhân viên: Authentication → Users → Add user.
- Tắt tự đăng ký: Authentication → Sign In / Providers → tắt *Allow new users to sign up*.
- Bật chặn mật khẩu đã lộ: Authentication → Providers → Email → *Prevent use of leaked passwords*.
