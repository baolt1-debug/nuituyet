-- Tab "Thêm danh mục": nhân viên đã đăng nhập được sửa (chỉ cột gia_tri) và xóa mục danh mục.
-- Danh mục chỉ là gợi ý nhập liệu: sửa/xóa không đổi các giao dịch đã ghi.
-- chạy lại nhiều lần không lỗi
drop policy if exists "nv sua danh muc" on public.danh_muc;
drop policy if exists "nv xoa danh muc" on public.danh_muc;
create policy "nv sua danh muc" on public.danh_muc for update to authenticated using (true) with check (true);
create policy "nv xoa danh muc" on public.danh_muc for delete to authenticated using (true);
grant update (gia_tri) on public.danh_muc to authenticated;
grant delete on public.danh_muc to authenticated;
