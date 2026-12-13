-- Nhật ký và khôi phục: chỉ một tài khoản (baolt1@daidung.vn) được xem và khôi phục, không phải mọi admin.
-- Mục Người dùng vẫn dành cho mọi admin. Muốn đổi người xem nhật ký: sửa id trong private.xem_nhat_ky() rồi chạy lại file này.
-- Chạy lại file này không sao (chỉ có create or replace / drop if exists rồi tạo lại).

-- so theo id chứ không theo email: email đổi được, id thì không
create or replace function private.xem_nhat_ky() returns boolean
language sql stable set search_path = '' as $$
  select (select auth.uid()) = 'debfef10-d73b-4c5b-b9f6-72e6cb2452dc'::uuid  -- baolt1@daidung.vn
$$;
revoke execute on function private.xem_nhat_ky() from public, anon;
grant execute on function private.xem_nhat_ky() to authenticated;

drop policy if exists "Admin xem nhật ký" on public.nhat_ky;
drop policy if exists "Người được giao xem nhật ký" on public.nhat_ky;
create policy "Người được giao xem nhật ký" on public.nhat_ky for select to authenticated
  using ((select private.xem_nhat_ky()));

-- ---------- khôi phục ----------
-- security definer vì nhân viên không có quyền xóa phiếu; tự kiểm tra người được xem nhật ký ở dòng đầu.
create or replace function public.khoi_phuc(p_id bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare
  k public.nhat_ky;
  g public.giao_dich;
  v_ton numeric;
  v_ton_vt numeric;
  v_kq text;
  doi_sau constant text := 'Mục này đã bị sửa hoặc xóa sau thao tác đó. Hãy khôi phục thao tác mới hơn trước.';
begin
  if not private.xem_nhat_ky() then
    raise exception 'Chỉ người được giao xem nhật ký mới khôi phục được.' using errcode = '42501';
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
