-- Chỉ baolt1@daidung.vn được mở khóa mã người khác đang lập phiếu (thay quyền "mọi admin" của file 17).
-- private.xem_nhat_ky() = đúng tài khoản baolt1 (theo id), dùng chung với quyền xem nhật ký.
-- Chạy được nhiều lần.
create or replace function public.tra_giu_cho(p_ten_sap text, p_batch text)
returns integer   -- số khóa đã mở
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if not coalesce(private.xem_nhat_ky(), false) then
    raise exception 'Chỉ baolt1@daidung.vn được mở khóa mã người khác đang lập phiếu.' using errcode = 'P0001'; -- 42501 thì web báo nhầm "hết phiên"
  end if;
  delete from public.giu_cho where ten_sap = private.gon(p_ten_sap) and batch = private.gon(p_batch);
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.tra_giu_cho(text, text) from public, anon;
grant execute on function public.tra_giu_cho(text, text) to authenticated;
