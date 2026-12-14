-- !!! ĐÃ BỊ FILE 19 THAY (chỉ baolt1 được mở khóa). ĐỪNG CHẠY LẠI: chạy lại sẽ trả quyền mở khóa cho mọi admin.
-- Admin trả các chỗ đang giữ của 1 mã (người giữ bỏ máy, hoặc giữ chỗ quá lâu chặn người khác xuất).
-- Người giữ vẫn đang soạn thì web của họ giữ lại ở lần gia hạn sau (mỗi phút) nếu còn đủ hàng.
create or replace function public.tra_giu_cho(p_ten_sap text, p_batch text)
returns integer   -- số chỗ đã trả
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if not coalesce(private.la_admin(), false) then
    raise exception 'Chỉ admin được trả chỗ người khác đang giữ.' using errcode = 'P0001'; -- 42501 thì web báo nhầm "hết phiên"
  end if;
  delete from public.giu_cho where ten_sap = private.gon(p_ten_sap) and batch = private.gon(p_batch);
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.tra_giu_cho(text, text) from public, anon;
grant execute on function public.tra_giu_cho(text, text) to authenticated;
