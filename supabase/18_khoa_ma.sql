-- Khóa mã khi lập phiếu (thay cho giữ chỗ theo số lượng của file 16).
-- Ai chọn Tên SAP + Batch trong phiếu thì khóa mã đó: người khác thấy dòng bị khóa ở bảng Tồn và không lưu phiếu mã đó được
-- (cả Nhập lẫn Xuất), tới khi người khóa lưu xong, đổi mã, xóa mã, đăng xuất, hoặc khóa hết hạn (5 phút, web gia hạn mỗi phút).
-- Mỗi người khóa tối đa 1 mã (bảng giu_cho, 1 dòng / người). Admin mở khóa được bằng tra_giu_cho (file 17).
-- Khôi phục từ nhật ký và lệnh chạy thẳng trong database (không đăng nhập) không bị khóa chặn.
-- Chạy được nhiều lần.

drop function if exists public.giu_cho_xuat(text, text, text, numeric);
drop function if exists private.ton_va_giu(text, text, text, uuid);
alter table public.giu_cho drop column if exists so_luong, drop column if exists vi_tri;

-- Người khác đang khóa mã này (tên hiển thị), null = không ai
create or replace function private.nguoi_khoa(p_ten_sap text, p_batch text) returns text
language sql stable security definer set search_path = '' as $$
  select regexp_replace(coalesce(email, 'người khác'), '@nuituyet\.local$', '') from public.giu_cho
  where ten_sap = p_ten_sap and batch = p_batch and het_han > now() and nguoi_id is distinct from (select auth.uid())
  limit 1
$$;
revoke execute on function private.nguoi_khoa(text, text) from public, anon;
grant execute on function private.nguoi_khoa(text, text) to authenticated;  -- trigger chạy quyền người lưu phiếu

create or replace function private.ton_ma(p_ten_sap text, p_batch text, p_vi_tri text, out ton numeric, out ton_vt numeric)
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(sl_bien_dong), 0),
         coalesce(sum(sl_bien_dong) filter (where lower(coalesce(vi_tri, '')) = lower(coalesce(p_vi_tri, ''))), 0)
  from public.giao_dich where ten_sap = p_ten_sap and batch = p_batch
$$;
revoke execute on function private.ton_ma(text, text, text) from public, anon;
grant execute on function private.ton_ma(text, text, text) to authenticated;

-- ---------- API cho web ----------
create or replace function public.khoa_ma(p_ten_sap text, p_batch text)
returns timestamptz   -- khóa đến lúc nào
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_sap text := private.gon(p_ten_sap);
  v_batch text := private.gon(p_batch);
  v_ai text;
  v_het timestamptz := now() + interval '5 minutes';
begin
  if v_uid is null then raise exception 'Cần đăng nhập.' using errcode = 'P0001'; end if;
  if v_sap = '' then raise exception 'Thiếu Tên SAP'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_sap || chr(31) || v_batch, 0)); -- 2 người chọn cùng lúc: người sau thấy khóa của người trước
  delete from public.giu_cho where het_han <= now();
  v_ai := private.nguoi_khoa(v_sap, v_batch);
  if v_ai is not null then
    raise exception 'ĐANG KHÓA: % đang lập phiếu % / batch "%". Chờ họ lưu xong rồi chọn lại mã.', v_ai, v_sap, v_batch using errcode = 'P0001';
  end if;
  insert into public.giu_cho (nguoi_id, email, ten_sap, batch, het_han, cap_nhat)
  values (v_uid, auth.jwt() ->> 'email', v_sap, v_batch, v_het, now())
  on conflict (nguoi_id) do update set email = excluded.email, ten_sap = excluded.ten_sap, batch = excluded.batch,
    het_han = excluded.het_han, cap_nhat = now();
  return v_het;
end $$;
revoke execute on function public.khoa_ma(text, text) from public, anon;
grant execute on function public.khoa_ma(text, text) to authenticated;
-- public.bo_giu_cho() (file 16) = mở khóa của chính mình

-- ---------- trigger: mã đang bị người khác khóa thì không lưu được; lưu xong thì mở khóa của mình ----------
create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  t record;
  v_ai text;
  v_khoi_phuc boolean := coalesce(current_setting('app.khoi_phuc', true), '') = 'on';  -- chỉ public.khoi_phuc bật cờ này
begin
  new.ten_sap := private.gon(new.ten_sap);
  new.batch := private.gon(new.batch);
  new.vi_tri := nullif(private.gon(new.vi_tri), '');
  if not v_khoi_phuc then
    new.nguoi_cap_nhat := coalesce(auth.jwt() ->> 'email', nullif(btrim(new.nguoi_cap_nhat), ''));
  end if;
  if new.ten_sap = '' then
    raise exception 'Thiếu Tên SAP';
  end if;
  if new.loai_hinh is null or new.so_luong is null or new.so_luong <= 0 or new.so_luong >= 'Infinity'::numeric then
    raise exception 'Cần Loại hình và Số lượng là số lớn hơn 0';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(new.ten_sap || chr(31) || new.batch, 0));
  if not v_khoi_phuc and auth.uid() is not null then
    v_ai := private.nguoi_khoa(new.ten_sap, new.batch);
    if v_ai is not null then
      raise exception 'ĐANG KHÓA: % đang lập phiếu % / batch "%", chưa lưu được. Chờ họ lưu xong rồi thử lại.',
        v_ai, new.ten_sap, new.batch using errcode = 'P0001';
    end if;
  end if;
  if new.loai_hinh = 'TỒN ĐẦU' and exists (
      select 1 from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch and loai_hinh = 'TỒN ĐẦU') then
    raise exception 'ĐÃ CÓ TỒN ĐẦU: % / batch "%" đã nhập tồn đầu, hãy dùng NHẬP', new.ten_sap, new.batch using errcode = 'P0001';
  end if;
  if new.loai_hinh = 'XUẤT' then
    select * into t from private.ton_ma(new.ten_sap, new.batch, new.vi_tri);
    if t.ton - new.so_luong < 0 then
      raise exception 'ÂM KHO: % / batch "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, t.ton, new.so_luong using errcode = 'P0001';
    end if;
    if t.ton_vt - new.so_luong < 0 then
      raise exception 'ÂM VỊ TRÍ: % / batch "%" tại vị trí "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, coalesce(new.vi_tri, 'chưa ghi vị trí'), t.ton_vt, new.so_luong using errcode = 'P0001';
    end if;
  end if;
  if not v_khoi_phuc and auth.uid() is not null then
    perform private.xoa_giu_cho_cua_toi();  -- lưu xong thì mở khóa (lỗi sau đó thì cả giao dịch hủy)
  end if;
  return new;
end $$;
