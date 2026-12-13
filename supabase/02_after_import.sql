-- Bước 3: chạy ngay sau khi đẩy dữ liệu xong. Thu hồi quyền tạm, bật chống âm kho + tự thêm danh mục.

drop policy "tam import danh muc"  on public.danh_muc;
drop policy "tam import giao dich" on public.giao_dich;
revoke all on public.danh_muc, public.giao_dich from anon;

-- Chống âm kho: chặn mọi dòng XUẤT làm tồn (Tên SAP + Batch) xuống dưới 0.
-- Mã đã âm sẵn từ dữ liệu cũ vẫn nhập được, chỉ không xuất thêm.
create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_ton numeric;
begin
  new.ten_sap := btrim(new.ten_sap);
  new.batch := coalesce(btrim(new.batch), '');
  new.nguoi_cap_nhat := coalesce(nullif(btrim(new.nguoi_cap_nhat), ''), auth.jwt() ->> 'email');
  if new.ten_sap = '' then
    raise exception 'Thiếu Tên SAP';
  end if;
  if new.loai_hinh is null or new.so_luong is null or new.so_luong <= 0 then
    raise exception 'Cần Loại hình và Số lượng > 0';
  end if;
  if new.loai_hinh = 'XUẤT' then
    -- khóa theo mã để 2 người xuất cùng lúc không cùng vượt tồn
    perform pg_advisory_xact_lock(hashtextextended(new.ten_sap || chr(31) || new.batch, 0));
    select coalesce(sum(sl_bien_dong), 0) into v_ton
      from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch;
    if v_ton - new.so_luong < 0 then
      raise exception 'ÂM KHO: % / batch "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, v_ton, new.so_luong using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;

create trigger giao_dich_chong_am_kho before insert on public.giao_dich
  for each row execute function public.kiem_tra_am_kho();

-- Phát sinh giá trị mới trong giao dịch -> tự thêm vào danh mục
create or replace function public.them_danh_muc() returns trigger
language plpgsql set search_path = '' as $$
begin
  insert into public.danh_muc (loai, gia_tri)
  select l, v from (values ('vi_tri', new.vi_tri), ('chung_loai', new.chung_loai), ('ten_sap', new.ten_sap),
                           ('batch', nullif(new.batch, '')), ('dvt', new.dvt), ('loai_hinh', new.loai_hinh),
                           ('nguoi_nhan', new.nguoi_nhan), ('bo_phan', new.bo_phan),
                           ('nv_xuat_kho', new.nv_xuat_kho), ('nguoi_cap_nhat', new.nguoi_cap_nhat)) t(l, v)
  where nullif(btrim(v), '') is not null
  on conflict (loai, lower(gia_tri)) do nothing;
  return null;
end $$;

create trigger giao_dich_them_danh_muc after insert on public.giao_dich
  for each row execute function public.them_danh_muc();

-- hàm trigger không cần gọi trực tiếp qua API
revoke execute on function public.kiem_tra_am_kho(), public.them_danh_muc() from public, anon, authenticated;
