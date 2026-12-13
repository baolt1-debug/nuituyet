-- Danh mục thêm tay từ tab "Thêm danh mục": không rỗng, không khoảng trắng thừa đầu/cuối
alter table public.danh_muc add constraint danh_muc_gia_tri_hop_le check (gia_tri = btrim(gia_tri) and gia_tri <> '');
