-- Người dùng có vai trò (admin / nhân viên), nhật ký mọi thao tác, admin khôi phục được.
--   nguoi_dung : hồ sơ + vai trò của từng tài khoản. Tạo tài khoản qua Edge Function tao-nguoi-dung (cần secret key).
--   nhat_ky    : trigger ghi lại mọi thêm/sửa/xóa trên giao_dich, danh_muc, nguoi_dung (ai, lúc nào, trước/sau).
--   khoi_phuc(id) : admin đảo ngược một thao tác trong nhật ký.
--     Lưu phiếu  -> hủy phiếu (không cho nếu làm âm kho / âm vị trí)
--     Hủy phiếu  -> ghi lại phiếu đúng như cũ (qua trigger chống âm như phiếu thường)
--     Thêm / sửa / xóa danh mục -> xóa lại / trả giá trị cũ / thêm lại
--   Chỉ khôi phục khi bản ghi chưa bị đổi tiếp sau đó; muốn lùi xa hơn thì khôi phục từ thao tác mới nhất trở về.
-- Tài khoản có sẵn lúc chạy file này đều thành admin.
-- Đã chạy trên Supabase. KHÔNG chạy lại: câu chặn dưới sẽ dừng ngay.

do $$ begin
  if to_regclass('public.nhat_ky') is not null then
    raise exception 'File 11 đã chạy rồi. Không cần chạy lại, database không bị thay đổi gì.';
  end if;
end $$;

create schema if not exists private;   -- schema không mở qua API: chứa hàm nội bộ
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- ---------- người dùng ----------
create table public.nguoi_dung (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null,
  ho_ten text,
  vai_tro text not null default 'nhan_vien' check (vai_tro in ('admin', 'nhan_vien')),
  tao_luc timestamptz not null default now(),
  tao_boi uuid default auth.uid()
);
insert into public.nguoi_dung (id, email, vai_tro, tao_boi) select id, email, 'admin', null from auth.users;

create function private.la_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.nguoi_dung where id = (select auth.uid()) and vai_tro = 'admin')
$$;
revoke execute on function private.la_admin() from public, anon;
grant execute on function private.la_admin() to authenticated;

alter table public.nguoi_dung enable row level security;
revoke all on public.nguoi_dung from anon, authenticated;
grant select, insert on public.nguoi_dung to authenticated;
create policy "Xem hồ sơ mình, admin xem hết" on public.nguoi_dung for select to authenticated
  using (id = (select auth.uid()) or (select private.la_admin()));
create policy "Admin tạo hồ sơ" on public.nguoi_dung for insert to authenticated
  with check ((select private.la_admin()));

-- ---------- nhật ký ----------
create table public.nhat_ky (
  id bigint generated always as identity primary key,
  luc timestamptz not null default now(),
  nguoi_id uuid,
  email text,
  bang text not null,
  hanh_dong text not null,          -- INSERT / UPDATE / DELETE
  ban_ghi_id text,
  cu jsonb,                         -- bản ghi trước khi đổi
  moi jsonb,                        -- bản ghi sau khi đổi
  khoi_phuc_luc timestamptz,
  khoi_phuc_boi text
);
create index nhat_ky_luc_idx on public.nhat_ky (luc desc, id desc);
alter table public.nhat_ky enable row level security;
revoke all on public.nhat_ky from anon, authenticated;
grant select on public.nhat_ky to authenticated;
create policy "Admin xem nhật ký" on public.nhat_ky for select to authenticated using ((select private.la_admin()));

create function private.ghi_nhat_ky() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.nhat_ky (nguoi_id, email, bang, hanh_dong, ban_ghi_id, cu, moi)
  values (auth.uid(), auth.jwt() ->> 'email', tg_table_name, tg_op,
          coalesce(to_jsonb(new) ->> 'id', to_jsonb(old) ->> 'id'),
          case when tg_op <> 'INSERT' then to_jsonb(old) end,
          case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return null;
end $$;
revoke execute on function private.ghi_nhat_ky() from public, anon, authenticated;

create trigger ghi_nhat_ky after insert or update or delete on public.giao_dich
  for each row execute function private.ghi_nhat_ky();
create trigger ghi_nhat_ky after insert or update or delete on public.danh_muc
  for each row execute function private.ghi_nhat_ky();
create trigger ghi_nhat_ky after insert or update or delete on public.nguoi_dung
  for each row execute function private.ghi_nhat_ky();

-- ---------- chống âm kho: khi khôi phục phiếu thì giữ nguyên người cập nhật gốc ----------
create or replace function public.kiem_tra_am_kho() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_ton numeric;
  v_ton_vt numeric;
begin
  new.ten_sap := regexp_replace(btrim(coalesce(new.ten_sap, '')), '\s+', ' ', 'g');
  new.batch := regexp_replace(btrim(coalesce(new.batch, '')), '\s+', ' ', 'g');
  new.vi_tri := nullif(regexp_replace(btrim(coalesce(new.vi_tri, '')), '\s+', ' ', 'g'), '');
  if coalesce(current_setting('app.khoi_phuc', true), '') <> 'on' then  -- chỉ public.khoi_phuc bật cờ này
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

-- ---------- khôi phục ----------
-- security definer vì nhân viên không có quyền xóa phiếu; tự kiểm tra admin ở dòng đầu.
create function public.khoi_phuc(p_id bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare
  k public.nhat_ky;
  g public.giao_dich;
  v_ton numeric;
  v_ton_vt numeric;
  v_kq text;
  doi_sau constant text := 'Mục này đã bị sửa hoặc xóa sau thao tác đó. Hãy khôi phục thao tác mới hơn trước.';
begin
  if not private.la_admin() then
    raise exception 'Chỉ admin mới được khôi phục.' using errcode = '42501';
  end if;
  select * into k from public.nhat_ky where id = p_id for update;
  if not found then raise exception 'Không tìm thấy thao tác #% trong nhật ký.', p_id; end if;
  if k.khoi_phuc_luc is not null then raise exception 'Thao tác này đã được khôi phục rồi.'; end if;

  if k.bang = 'giao_dich' and k.hanh_dong = 'INSERT' then
    select * into g from public.giao_dich where id = (k.moi ->> 'id')::bigint for update;
    if not found then raise exception 'Phiếu này không còn trong sổ (đã bị hủy trước đó).'; end if;
    perform pg_advisory_xact_lock(hashtextextended(g.ten_sap || chr(31) || g.batch, 0));
    if g.sl_bien_dong > 0 then  -- bỏ phiếu nhập: phần còn lại không được âm
      select coalesce(sum(sl_bien_dong), 0) - g.sl_bien_dong,
             coalesce(sum(sl_bien_dong) filter (where lower(coalesce(vi_tri, '')) = lower(coalesce(g.vi_tri, ''))), 0) - g.sl_bien_dong
        into v_ton, v_ton_vt
        from public.giao_dich where ten_sap = g.ten_sap and batch = g.batch;
      if v_ton < 0 then
        raise exception 'Không hủy được: bỏ phiếu nhập này thì % / batch "%" còn %, bị âm kho. Hãy hủy các phiếu xuất sau nó trước.',
          g.ten_sap, g.batch, v_ton;
      end if;
      if v_ton_vt < 0 then
        raise exception 'Không hủy được: bỏ phiếu nhập này thì vị trí "%" còn %, bị âm vị trí. Hãy hủy các phiếu xuất sau nó trước.',
          coalesce(g.vi_tri, 'chưa ghi vị trí'), v_ton_vt;
      end if;
    end if;
    delete from public.giao_dich where id = g.id;
    v_kq := 'Đã hủy phiếu.';

  elsif k.bang = 'giao_dich' and k.hanh_dong = 'DELETE' then
    if exists (select 1 from public.giao_dich where id = (k.cu ->> 'id')::bigint) then
      raise exception 'Phiếu này đang có trong sổ, không cần khôi phục.';
    end if;
    perform set_config('app.khoi_phuc', 'on', true);
    insert into public.giao_dich (id, ngay, vi_tri, chung_loai, ten_sap, batch, dvt, loai_hinh, nguoi_nhan, bo_phan,
                                  so_luong, nv_xuat_kho, nguoi_cap_nhat, nguon, ghi_chu, created_at, created_by)
    overriding system value
    select id, ngay, vi_tri, chung_loai, ten_sap, batch, dvt, loai_hinh, nguoi_nhan, bo_phan,
           so_luong, nv_xuat_kho, nguoi_cap_nhat, nguon, ghi_chu, created_at, created_by
      from jsonb_populate_record(null::public.giao_dich, k.cu);
    perform set_config('app.khoi_phuc', '', true);
    v_kq := 'Đã ghi lại phiếu.';

  elsif k.bang = 'danh_muc' and k.hanh_dong = 'INSERT' then
    delete from public.danh_muc where id = (k.moi ->> 'id')::bigint and gia_tri = k.moi ->> 'gia_tri';
    if not found then raise exception '%', doi_sau; end if;
    v_kq := 'Đã bỏ giá trị khỏi danh mục.';

  elsif k.bang = 'danh_muc' and k.hanh_dong = 'UPDATE' then
    update public.danh_muc set gia_tri = k.cu ->> 'gia_tri'
     where id = (k.moi ->> 'id')::bigint and gia_tri = k.moi ->> 'gia_tri';
    if not found then raise exception '%', doi_sau; end if;
    v_kq := 'Đã trả lại giá trị cũ.';

  elsif k.bang = 'danh_muc' and k.hanh_dong = 'DELETE' then
    insert into public.danh_muc (id, loai, gia_tri, created_at) overriding system value
    select id, loai, gia_tri, created_at from jsonb_populate_record(null::public.danh_muc, k.cu);
    v_kq := 'Đã thêm lại giá trị vào danh mục.';

  else
    raise exception 'Thao tác này không khôi phục được.';
  end if;

  update public.nhat_ky set khoi_phuc_luc = now(), khoi_phuc_boi = auth.jwt() ->> 'email' where id = p_id;
  return v_kq;
end $$;
revoke execute on function public.khoi_phuc(bigint) from public, anon;
grant execute on function public.khoi_phuc(bigint) to authenticated;
