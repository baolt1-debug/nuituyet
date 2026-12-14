-- Trang Lịch sử sắp "ngay desc nulls last, id desc"; index cũ (ngay desc, id desc) mặc định nulls first nên không dùng được
-- -> với 1,3 triệu phiếu phải sắp lại toàn bảng (~12 s, quá giới hạn 8 s của tài khoản web). Index mới khớp đúng thứ tự.
create index if not exists giao_dich_ngay_ls_idx on public.giao_dich (ngay desc nulls last, id desc);
drop index if exists public.giao_dich_ngay_idx;
