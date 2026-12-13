-- Đặt lại mật khẩu (qua Edge Function tao-nguoi-dung, cần secret key).
-- Ai được đặt lại cho ai: người giữ nhật ký (private.xem_nhat_ky) -> mọi tài khoản;
-- admin khác -> nhân viên và chính mình (không đặt lại cho admin khác, để không ai đăng nhập thay người giữ nhật ký).
-- Chạy lại file này không sao.

create or replace function public.duoc_dat_lai_mat_khau(p_id uuid) returns boolean
language sql stable set search_path = '' as $$
  select (select private.xem_nhat_ky())
      or ((select private.la_admin()) and (p_id = (select auth.uid())
          or exists (select 1 from public.nguoi_dung where id = p_id and vai_tro = 'nhan_vien')))
$$;
revoke execute on function public.duoc_dat_lai_mat_khau(uuid) from public, anon;
grant execute on function public.duoc_dat_lai_mat_khau(uuid) to authenticated;

-- Edge Function ghi dòng "Đặt lại mật khẩu" vào nhật ký bằng secret key (không lưu mật khẩu)
grant insert on public.nhat_ky to service_role;
