-- Bước 1: bảng, view tồn kho, RLS. Chạy trước khi đẩy dữ liệu.

create table public.danh_muc (
  id bigint generated always as identity primary key,
  loai text not null check (loai in ('vi_tri','chung_loai','ten_sap','batch','dvt','loai_hinh',
                                     'nguoi_nhan','bo_phan','nv_xuat_kho','nguoi_cap_nhat')),
  gia_tri text not null,
  created_at timestamptz not null default now()
);
-- không phân biệt hoa/thường, giống danh mục trong Excel
create unique index danh_muc_loai_gia_tri_key on public.danh_muc (loai, lower(gia_tri));

create table public.giao_dich (
  id bigint generated always as identity primary key,
  ngay date,
  vi_tri text,
  chung_loai text,
  ten_sap text not null,
  batch text not null default '',          -- '' = không có batch, để khóa Tên SAP + Batch luôn so khớp được
  dvt text,
  loai_hinh text check (loai_hinh in ('NHẬP','XUẤT','TỒN ĐẦU')),
  nguoi_nhan text,
  bo_phan text,
  so_luong numeric,
  nv_xuat_kho text,
  nguoi_cap_nhat text,
  nguon text,
  ghi_chu text,
  -- dữ liệu gốc ghi dấu không thống nhất: chiều lấy theo loại hình, độ lớn lấy trị tuyệt đối
  sl_bien_dong numeric generated always as (
    case loai_hinh when 'XUẤT' then -abs(coalesce(so_luong,0))
                   when 'NHẬP' then abs(coalesce(so_luong,0))
                   when 'TỒN ĐẦU' then abs(coalesce(so_luong,0))
                   else 0 end) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);
create index giao_dich_khoa_idx on public.giao_dich (ten_sap, batch);
create index giao_dich_ngay_idx on public.giao_dich (ngay desc, id desc);

-- Tồn = nối Tên SAP + Batch, cộng nhập/tồn đầu, trừ xuất
create view public.ton_kho with (security_invoker = true) as
select ten_sap || '-' || batch                                   as khoa,
       ten_sap, batch,
       max(dvt)                                                  as dvt,
       max(chung_loai)                                           as chung_loai,
       string_agg(distinct nguon, ', ')                          as nguon,
       sum(case when sl_bien_dong > 0 then sl_bien_dong else 0 end)  as nhap,
       sum(case when sl_bien_dong < 0 then -sl_bien_dong else 0 end) as xuat,
       sum(sl_bien_dong)                                         as ton,
       max(ngay)                                                 as ngay_cuoi
from public.giao_dich
group by ten_sap, batch;

alter table public.danh_muc enable row level security;
alter table public.giao_dich enable row level security;

-- Sổ kho dùng chung: mọi nhân viên đã đăng nhập xem và ghi được; không cho sửa/xóa (sai thì ghi bút toán ngược)
create policy "nv xem danh muc"  on public.danh_muc  for select to authenticated using (true);
create policy "nv them danh muc" on public.danh_muc  for insert to authenticated with check (true);
create policy "nv xem giao dich" on public.giao_dich for select to authenticated using (true);
create policy "nv ghi giao dich" on public.giao_dich for insert to authenticated
  with check (created_by = (select auth.uid()));

revoke all on public.danh_muc, public.giao_dich, public.ton_kho from anon, authenticated;
grant select, insert on public.danh_muc, public.giao_dich to authenticated;
grant select on public.ton_kho to authenticated;

-- TẠM THỜI cho script đẩy dữ liệu (dùng publishable key); 02_after_import.sql xóa ngay sau khi đẩy xong
grant select, insert on public.danh_muc, public.giao_dich to anon;
create policy "tam import danh muc"  on public.danh_muc  for all to anon using (true) with check (true);
create policy "tam import giao dich" on public.giao_dich for all to anon using (true) with check (true);
