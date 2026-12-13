-- Siết trigger giao dịch (theo rà soát logic):
--  * chặn so_luong NaN/Infinity (NaN > mọi số nên lọt "<= 0" và làm tổng tồn của mã thành NaN vĩnh viễn)
--  * gộp khoảng trắng trong Tên SAP/Batch giống dữ liệu gốc (hop_nhat.py), tránh tách đôi 1 mã
--  * TỒN ĐẦU chỉ được nhập 1 lần cho mỗi Tên SAP + Batch (nhập lại = nhân đôi tồn)
--  * Người cập nhật lấy từ email đăng nhập, client không tự điền tên người khác được
--  * them_danh_muc gộp khoảng trắng trước khi thêm (khớp ràng buộc danh_muc_gia_tri_hop_le)
create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_ton numeric;
begin
  new.ten_sap := regexp_replace(btrim(coalesce(new.ten_sap, '')), '\s+', ' ', 'g');
  new.batch := regexp_replace(btrim(coalesce(new.batch, '')), '\s+', ' ', 'g');
  new.nguoi_cap_nhat := coalesce(auth.jwt() ->> 'email', nullif(btrim(new.nguoi_cap_nhat), ''));
  if new.ten_sap = '' then
    raise exception 'Thiếu Tên SAP';
  end if;
  if new.loai_hinh is null or new.so_luong is null or new.so_luong <= 0 or new.so_luong >= 'Infinity'::numeric then
    raise exception 'Cần Loại hình và Số lượng là số lớn hơn 0';
  end if;
  if new.loai_hinh in ('XUẤT', 'TỒN ĐẦU') then
    -- khóa theo mã: 2 người ghi cùng lúc không cùng vượt tồn / không cùng nhập tồn đầu
    perform pg_advisory_xact_lock(hashtextextended(new.ten_sap || chr(31) || new.batch, 0));
  end if;
  if new.loai_hinh = 'TỒN ĐẦU' and exists (
      select 1 from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch and loai_hinh = 'TỒN ĐẦU') then
    raise exception 'ĐÃ CÓ TỒN ĐẦU: % / batch "%" đã nhập tồn đầu, hãy dùng NHẬP', new.ten_sap, new.batch using errcode = 'P0001';
  end if;
  if new.loai_hinh = 'XUẤT' then
    select coalesce(sum(sl_bien_dong), 0) into v_ton
      from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch;
    if v_ton - new.so_luong < 0 then
      raise exception 'ÂM KHO: % / batch "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, v_ton, new.so_luong using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;

create or replace function public.them_danh_muc() returns trigger
language plpgsql set search_path = '' as $$
begin
  insert into public.danh_muc (loai, gia_tri)
  select l, g from (
    select l, regexp_replace(btrim(v), '\s+', ' ', 'g') as g
    from (values ('vi_tri', new.vi_tri), ('chung_loai', new.chung_loai), ('ten_sap', new.ten_sap),
                 ('batch', new.batch), ('dvt', new.dvt), ('loai_hinh', new.loai_hinh),
                 ('nguoi_nhan', new.nguoi_nhan), ('bo_phan', new.bo_phan),
                 ('nv_xuat_kho', new.nv_xuat_kho), ('nguoi_cap_nhat', new.nguoi_cap_nhat)) t(l, v)
  ) s
  where g <> ''
  on conflict (loai, lower(gia_tri)) do nothing;
  return null;
end $$;

revoke execute on function public.kiem_tra_am_kho(), public.them_danh_muc() from public, anon, authenticated;
