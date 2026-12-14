-- Dữ liệu giả để thử tải: XÓA SẠCH dữ liệu kho + nhật ký, GIỮ tài khoản (auth.users, nguoi_dung).
-- Khoảng 6.000 mã (Tên SAP + Batch), ~1,26 triệu phiếu, database ~400MB.
-- Không bao giờ âm kho: mỗi mã có 1 vị trí, TỒN ĐẦU = 100 x số phiếu, mỗi phiếu XUẤT tối đa 100.
-- Chạy từng bước theo thứ tự. Bước 2 chạy nhiều lần, mỗi lần một khoảng mã (1-500, 501-1000, ... 5501-6000)
-- để mỗi lần chạy không quá lâu. Muốn ít/nhiều dữ liệu hơn thì dừng sớm hoặc chạy thêm khoảng.

-- ===== Bước 1: xóa dữ liệu, tắt trigger (truncate không ghi nhật ký) =====
truncate public.giao_dich, public.ton_kho, public.danh_muc, public.nhat_ky restart identity;
alter table public.giao_dich disable trigger user;

-- ===== Bước 2: sinh phiếu cho các mã từ :tu đến :den (thay 1 và 500 bên dưới) =====
insert into public.giao_dich (ngay, vi_tri, chung_loai, ten_sap, batch, dvt, loai_hinh, nguoi_nhan, bo_phan,
                              so_luong, nv_xuat_kho, nguoi_cap_nhat, nguon, ghi_chu, created_at)
select case when s = 0 then date '2023-01-02' else date '2023-01-03' + (u1 * 1440)::int end,
       vi_tri, chung_loai, ten_sap, batch, dvt,
       case when s = 0 then 'TỒN ĐẦU' when u2 < 0.4 then 'NHẬP' else 'XUẤT' end,
       case when s > 0 and u2 >= 0.4 then (array['Nguyễn Văn An','Trần Thị Bình','Lê Văn Cường','Phạm Thị Dung','Hoàng Văn Em',
         'Vũ Thị Giang','Đặng Văn Hải','Bùi Thị Hoa','Đỗ Văn Khánh','Hồ Thị Lan','Ngô Văn Minh','Dương Thị Nga',
         'Lý Văn Phúc','Mai Thị Quyên','Trịnh Văn Sơn','Tạ Thị Thu','Phan Văn Tuấn','Võ Thị Uyên','Châu Văn Vinh','Lâm Thị Yến'])[1 + (u3 * 20)::int % 20] end,
       case when s > 0 and u2 >= 0.4 then (array['Xưởng hàn','Xưởng lắp ráp','Xưởng sơn','Tổ cẩu','Tổ cắt','Bảo trì',
         'QC','Công trường 1','Công trường 2','Kỹ thuật'])[1 + (u4 * 10)::int % 10] end,
       case when s = 0 then 100 * r when u2 < 0.4 then 1 + (u3 * 499)::int else 1 + (u4 * 99)::int end,
       case when s > 0 and u2 >= 0.4 then (array['Kho Tâm','Kho Hùng','Kho Nhi','Kho Phát','Kho Lộc','Kho Thảo'])[1 + (u1 * 6)::int % 6] end,
       (array['kho1','kho2','kho3','kho4','kho5'])[1 + (u2 * 5)::int % 5] || '@nuituyet.local',
       nguon,
       case when s = 0 then 'Tồn đầu kỳ (dữ liệu giả)'
            when u4 < 0.3 then 'PO-' || (2023 + (u1 * 3)::int) || lpad((u3 * 9999)::int::text, 4, '0')
            when u4 < 0.5 then 'Phiếu ' || lpad((u3 * 99999)::int::text, 5, '0')
            when u4 < 0.6 then 'Giao gấp theo yêu cầu công trường' end,
       (case when s = 0 then date '2023-01-02' else date '2023-01-03' + (u1 * 1440)::int end) + make_interval(secs => 25200 + u3 * 36000)
from (
  select m.*, s, random() u1, random() u2, random() u3, random() u4
  from (
    select k, sap, r,
           'VT' || lpad(sap::text, 5, '0') || ' ' ||
             (array['Bulong','Đai ốc','Long đền','Que hàn','Dây hàn','Thép tấm','Thép hình','Ống thép','Bản mã','Mặt bích',
                    'Đá cắt','Đá mài','Bình khí','Dây cáp','Ma ní','Tăng đơ','Sơn chống gỉ','Găng tay','Mũi khoan','Máy hàn'])[1 + sap % 20]
             || ' ' || (array['M12','M16','M20','M24','2.6mm','3.2mm','4.0mm','10mm','20mm','PN16'])[1 + (sap / 20) % 10] as ten_sap,
           case bi when 0 then '' else 'L' || (23 + bi) || '-' || lpad((sap % 997)::text, 3, '0') end as batch,
           (array['Bulong','Vật liệu hàn','Thép','Phụ kiện','Vật tư tiêu hao','Dụng cụ','Bảo hộ','Cấu kiện'])[1 + sap % 8] as chung_loai,
           (array['Cái','Kg','Bộ','Cây','Tấm','Hộp','Cuộn','Bình','Mét','Thùng'])[1 + sap % 10] as dvt,
           (array['Bulong vlh','MMTB CCDC','Cấu kiện bãi 1','Cấu kiện bãi 2','Cấu kiện bãi 3'])[1 + sap % 5] as nguon,
           'Kệ ' || chr(65 + k % 6) || '-' || lpad((1 + (k / 6) % 20)::text, 2, '0') || '-' || (1 + (k / 120) % 5) as vi_tri
    from generate_series(1, 500) k                                     -- <== khoảng mã
    cross join lateral (select (k - 1) / 3 + 1 as sap, (k - 1) % 3 as bi, 60 + (k * 37) % 300 as r) x
  ) m
  cross join lateral generate_series(0, m.r) s
) t;

-- ===== Bước 3: danh mục, tồn kho, bật lại trigger =====
insert into public.danh_muc (loai, gia_tri)
select distinct l, v from (
  select 'vi_tri' l, vi_tri v from public.giao_dich union select 'chung_loai', chung_loai from public.giao_dich
  union select 'ten_sap', ten_sap from public.giao_dich union select 'batch', nullif(batch, '') from public.giao_dich
  union select 'dvt', dvt from public.giao_dich union select 'loai_hinh', loai_hinh from public.giao_dich
  union select 'nguoi_nhan', nguoi_nhan from public.giao_dich union select 'bo_phan', bo_phan from public.giao_dich
  union select 'nv_xuat_kho', nv_xuat_kho from public.giao_dich union select 'nguoi_cap_nhat', nguoi_cap_nhat from public.giao_dich
) t where v is not null
on conflict (loai, lower(gia_tri)) do nothing;
truncate public.nhat_ky restart identity;   -- danh_muc có trigger ghi nhật ký
insert into public.ton_kho select * from public.ton_kho_tinh;
alter table public.giao_dich enable trigger user;
analyze public.giao_dich, public.ton_kho, public.danh_muc;

-- ===== Kiểm tra =====
-- select pg_size_pretty(pg_database_size(current_database())), (select count(*) from public.giao_dich),
--        (select count(*) from public.ton_kho), (select count(*) from public.ton_kho where ton < 0) as am;
