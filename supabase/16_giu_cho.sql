-- !!! ĐÃ CHẠY VÀ ĐÃ BỊ FILE 18 (khóa mã) THAY THẾ. ĐỪNG CHẠY LẠI: file 18 đã xóa cột so_luong / vi_tri nên file này sẽ báo lỗi
-- "column so_luong does not exist". Chỉ giữ lại để xem lịch sử.
-- Giữ chỗ khi nhiều người cùng soạn phiếu XUẤT một mã.
-- Vấn đề: A và B cùng thấy tồn 100, A soạn xuất 80, B soạn xuất 50 -> người bấm Lưu sau mới biết bị ÂM KHO.
-- Cách làm: khi đang soạn phiếu xuất, web gọi giu_cho_xuat() để giữ số lượng đó trong 5 phút (web gia hạn mỗi phút).
--   Khả dụng = tồn - phần người KHÁC đang giữ. Giữ vượt khả dụng thì bị từ chối ngay lúc gõ, không đợi tới lúc lưu.
--   Trigger chống âm kho cũng trừ phần người khác giữ, nên phiếu không giữ chỗ (máy cũ, giữ chỗ đã hết hạn) cũng không lấn được.
--   Lưu phiếu xong thì chỗ giữ của chính người đó tự xóa. Mỗi người giữ tối đa 1 chỗ (đang soạn 1 phiếu).
-- Cùng khóa pg_advisory_xact_lock theo Tên SAP + Batch với trigger, nên giữ chỗ và lưu phiếu không chen nhau.
-- Phiếu NHẬP / TỒN ĐẦU và khôi phục từ nhật ký không bị giữ chỗ chặn (database vẫn chặn âm kho như cũ).

create table if not exists public.giu_cho (
  nguoi_id uuid primary key references auth.users (id) on delete cascade,
  email text,
  ten_sap text not null,
  batch text not null default '',
  vi_tri text,                               -- null = chưa ghi vị trí (giống giao_dich)
  so_luong numeric not null check (so_luong > 0),
  het_han timestamptz not null,
  cap_nhat timestamptz not null default now()
);
create index if not exists giu_cho_khoa_idx on public.giu_cho (ten_sap, batch);
alter table public.giu_cho enable row level security;
revoke all on public.giu_cho from anon, authenticated;
grant select on public.giu_cho to authenticated;   -- ghi chỉ qua hàm bên dưới
drop policy if exists "Xem chỗ đang giữ" on public.giu_cho;
create policy "Xem chỗ đang giữ" on public.giu_cho for select to authenticated using (het_han > now());

-- chuẩn hóa giống trigger kiem_tra_am_kho để so khớp đúng mã / vị trí
create or replace function private.gon(s text) returns text
language sql immutable set search_path = '' as $$ select regexp_replace(btrim(coalesce(s, '')), '\s+', ' ', 'g') $$;

-- Tồn và phần người khác đang giữ của 1 mã (tổng và tại 1 vị trí). Gọi sau khi đã khóa mã.
create or replace function private.ton_va_giu(p_ten_sap text, p_batch text, p_vi_tri text, p_nguoi uuid,
  out ton numeric, out ton_vt numeric, out giu numeric, out giu_vt numeric)
language sql stable security definer set search_path = '' as $$
  select (select coalesce(sum(sl_bien_dong), 0) from public.giao_dich where ten_sap = p_ten_sap and batch = p_batch),
         (select coalesce(sum(sl_bien_dong), 0) from public.giao_dich where ten_sap = p_ten_sap and batch = p_batch
            and lower(coalesce(vi_tri, '')) = lower(coalesce(p_vi_tri, ''))),
         (select coalesce(sum(so_luong), 0) from public.giu_cho where ten_sap = p_ten_sap and batch = p_batch
            and het_han > now() and nguoi_id is distinct from p_nguoi),
         (select coalesce(sum(so_luong), 0) from public.giu_cho where ten_sap = p_ten_sap and batch = p_batch
            and het_han > now() and nguoi_id is distinct from p_nguoi
            and lower(coalesce(vi_tri, '')) = lower(coalesce(p_vi_tri, '')))
$$;
revoke execute on function private.ton_va_giu(text, text, text, uuid) from public, anon;
grant execute on function private.ton_va_giu(text, text, text, uuid) to authenticated;  -- trigger chạy quyền người lưu phiếu

create or replace function private.xoa_giu_cho_cua_toi() returns void
language sql security definer set search_path = '' as $$
  delete from public.giu_cho where nguoi_id = (select auth.uid())
$$;
revoke execute on function private.xoa_giu_cho_cua_toi() from public, anon;
grant execute on function private.xoa_giu_cho_cua_toi() to authenticated;

-- ---------- API cho web ----------
create or replace function public.giu_cho_xuat(p_ten_sap text, p_batch text, p_vi_tri text, p_so_luong numeric)
returns timestamptz   -- giữ đến lúc nào
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_sap text := private.gon(p_ten_sap);
  v_batch text := private.gon(p_batch);
  v_vt text := nullif(private.gon(p_vi_tri), '');
  t record;
  v_het timestamptz := now() + interval '5 minutes';
begin
  if v_uid is null then raise exception 'Cần đăng nhập.' using errcode = '42501'; end if;
  if v_sap = '' then raise exception 'Thiếu Tên SAP'; end if;
  if p_so_luong is null or p_so_luong <= 0 or p_so_luong >= 'Infinity'::numeric then
    raise exception 'Số lượng phải lớn hơn 0';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_sap || chr(31) || v_batch, 0));
  delete from public.giu_cho where het_han <= now();
  select * into t from private.ton_va_giu(v_sap, v_batch, v_vt, v_uid);
  if t.ton - t.giu - p_so_luong < 0 then
    raise exception 'ĐANG GIỮ CHỖ: % / batch "%" còn % nhưng người khác đang giữ %, chỉ còn khả dụng %, không giữ được %',
      v_sap, v_batch, t.ton, t.giu, greatest(t.ton - t.giu, 0), p_so_luong using errcode = 'P0001';
  end if;
  if t.ton_vt - t.giu_vt - p_so_luong < 0 then
    raise exception 'ĐANG GIỮ CHỖ: vị trí "%" còn % nhưng người khác đang giữ %, chỉ còn khả dụng %, không giữ được %',
      coalesce(v_vt, 'chưa ghi vị trí'), t.ton_vt, t.giu_vt, greatest(t.ton_vt - t.giu_vt, 0), p_so_luong using errcode = 'P0001';
  end if;
  insert into public.giu_cho (nguoi_id, email, ten_sap, batch, vi_tri, so_luong, het_han, cap_nhat)
  values (v_uid, auth.jwt() ->> 'email', v_sap, v_batch, v_vt, p_so_luong, v_het, now())
  on conflict (nguoi_id) do update set email = excluded.email, ten_sap = excluded.ten_sap, batch = excluded.batch,
    vi_tri = excluded.vi_tri, so_luong = excluded.so_luong, het_han = excluded.het_han, cap_nhat = now();
  return v_het;
end $$;
revoke execute on function public.giu_cho_xuat(text, text, text, numeric) from public, anon;
grant execute on function public.giu_cho_xuat(text, text, text, numeric) to authenticated;

create or replace function public.bo_giu_cho() returns void
language sql security definer set search_path = '' as $$
  delete from public.giu_cho where nguoi_id = (select auth.uid())
$$;
revoke execute on function public.bo_giu_cho() from public, anon;
grant execute on function public.bo_giu_cho() to authenticated;

-- ---------- trigger chống âm kho: trừ phần người khác giữ, lưu xong thì trả chỗ của mình ----------
create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  t record;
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
  if new.loai_hinh in ('XUẤT', 'TỒN ĐẦU') then
    perform pg_advisory_xact_lock(hashtextextended(new.ten_sap || chr(31) || new.batch, 0));
  end if;
  if new.loai_hinh = 'TỒN ĐẦU' and exists (
      select 1 from public.giao_dich where ten_sap = new.ten_sap and batch = new.batch and loai_hinh = 'TỒN ĐẦU') then
    raise exception 'ĐÃ CÓ TỒN ĐẦU: % / batch "%" đã nhập tồn đầu, hãy dùng NHẬP', new.ten_sap, new.batch using errcode = 'P0001';
  end if;
  if new.loai_hinh = 'XUẤT' then
    select * into t from private.ton_va_giu(new.ten_sap, new.batch, new.vi_tri, auth.uid());
    if v_khoi_phuc then t.giu := 0; t.giu_vt := 0; end if;
    if t.ton - new.so_luong < 0 then
      raise exception 'ÂM KHO: % / batch "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, t.ton, new.so_luong using errcode = 'P0001';
    end if;
    if t.ton_vt - new.so_luong < 0 then
      raise exception 'ÂM VỊ TRÍ: % / batch "%" tại vị trí "%" chỉ còn %, không xuất được %',
        new.ten_sap, new.batch, coalesce(new.vi_tri, 'chưa ghi vị trí'), t.ton_vt, new.so_luong using errcode = 'P0001';
    end if;
    if t.ton - t.giu - new.so_luong < 0 then
      raise exception 'ĐANG GIỮ CHỖ: % / batch "%" còn % nhưng người khác đang giữ %, chỉ xuất được %',
        new.ten_sap, new.batch, t.ton, t.giu, greatest(t.ton - t.giu, 0) using errcode = 'P0001';
    end if;
    if t.ton_vt - t.giu_vt - new.so_luong < 0 then
      raise exception 'ĐANG GIỮ CHỖ: vị trí "%" còn % nhưng người khác đang giữ %, chỉ xuất được %',
        coalesce(new.vi_tri, 'chưa ghi vị trí'), t.ton_vt, t.giu_vt, greatest(t.ton_vt - t.giu_vt, 0) using errcode = 'P0001';
    end if;
  end if;
  if not v_khoi_phuc and auth.uid() is not null then
    perform private.xoa_giu_cho_cua_toi();  -- phiếu đã qua kiểm tra: trả chỗ đang giữ (lỗi sau đó thì cả giao dịch hủy)
  end if;
  return new;
end $$;
