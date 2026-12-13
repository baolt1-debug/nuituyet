-- Chặn xuất vượt tồn theo từng vị trí (ngoài chặn theo Tên SAP + Batch).
--  * Vị trí so khớp không phân biệt hoa/thường ("B3-b5" = "B3-B5"), gộp khoảng trắng.
--  * Xuất không ghi vị trí = lấy từ nhóm "Chưa ghi vị trí" (phiếu cũ không ghi vị trí), cũng không được âm.
create or replace view public.ton_vi_tri with (security_invoker = true) as
select ten_sap, batch,
       mode() within group (order by coalesce(vi_tri, '')) as vi_tri,   -- cách viết hay dùng nhất
       sum(sl_bien_dong) as ton, max(ngay) as ngay_cuoi
from public.giao_dich
group by ten_sap, batch, lower(coalesce(vi_tri, ''));

create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_ton numeric;
  v_ton_vt numeric;
begin
  new.ten_sap := regexp_replace(btrim(coalesce(new.ten_sap, '')), '\s+', ' ', 'g');
  new.batch := regexp_replace(btrim(coalesce(new.batch, '')), '\s+', ' ', 'g');
  new.vi_tri := nullif(regexp_replace(btrim(coalesce(new.vi_tri, '')), '\s+', ' ', 'g'), '');
  new.nguoi_cap_nhat := coalesce(auth.jwt() ->> 'email', nullif(btrim(new.nguoi_cap_nhat), ''));
  if new.ten_sap = '' then
    raise exception 'Thiếu Tên SAP';
  end if;
  if new.loai_hinh is null or new.so_luong is null or new.so_luong <= 0 or new.so_luong >= 'Infinity'::numeric then
    raise exception 'Cần Loại hình và Số lượng là số lớn hơn 0';
  end if;
  if new.loai_hinh in ('XUẤT', 'TỒN ĐẦU') then
    perform pg_advisory_xact_lock(hashtextextended(new.ten_sap || chr(31) || new.batch, 0));
  end if;
  if new.loai_hinh = 'TỒN ĐẦU' and exists (
      select 1 from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch and loai_hinh = 'TỒN ĐẦU') then
    raise exception 'ĐÃ CÓ TỒN ĐẦU: % / batch "%" đã nhập tồn đầu, hãy dùng NHẬP', new.ten_sap, new.batch using errcode = 'P0001';
  end if;
  if new.loai_hinh = 'XUẤT' then
    select coalesce(sum(sl_bien_dong), 0),
           coalesce(sum(sl_bien_dong) filter (where lower(coalesce(vi_tri, '')) = lower(coalesce(new.vi_tri, ''))), 0)
      into v_ton, v_ton_vt
      from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch;
    if v_ton - new.so_luong < 0 then
      raise exception 'ÂM KHO: % / batch "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, v_ton, new.so_luong using errcode = 'P0001';
    end if;
    if v_ton_vt - new.so_luong < 0 then
      raise exception 'ÂM VỊ TRÍ: % / batch "%" tại vị trí "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, coalesce(new.vi_tri, 'chưa ghi vị trí'), v_ton_vt, new.so_luong using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;

revoke execute on function public.kiem_tra_am_kho() from public, anon, authenticated;
