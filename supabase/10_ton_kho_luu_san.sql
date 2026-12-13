-- Tồn kho lưu sẵn thành bảng để tìm kiếm nhanh.
-- Trước: ton_kho là view, mỗi lần tìm phải gộp 35.000 phiếu + bỏ dấu lại từ đầu (~0,4 s, PostgREST chạy 2 lần vì đếm).
-- Sau:  ton_kho là bảng (1 dòng / Tên SAP + Batch), trigger trên giao_dich tính lại đúng mã vừa đổi.
--       Logic tính giữ nguyên trong view ton_kho_tinh (bản 09), web không phải sửa.
-- Đã chạy trên Supabase. KHÔNG chạy lại: câu chặn dưới sẽ dừng ngay nếu ton_kho đã là bảng.

do $$ begin
  if (select relkind from pg_class where oid = 'public.ton_kho'::regclass) = 'r' then
    raise exception 'File 10 đã chạy rồi (ton_kho đã là bảng). Không cần chạy lại, database không bị thay đổi gì.';
  end if;
end $$;

alter view public.ton_kho rename to ton_kho_tinh;
revoke all on public.ton_kho_tinh from anon, authenticated;

create table public.ton_kho as select * from public.ton_kho_tinh;
alter table public.ton_kho add primary key (ten_sap, batch);
alter table public.ton_kho enable row level security;
revoke all on public.ton_kho from anon, authenticated;
grant select on public.ton_kho to authenticated;
create policy "Nhân viên xem tồn kho" on public.ton_kho for select to authenticated using (true);

-- security definer: nhân viên không có quyền ghi bảng ton_kho, chỉ trigger này ghi.
-- Hàm trả về trigger nên không gọi được qua API.
create or replace function public.lam_moi_ton_kho() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op in ('UPDATE', 'DELETE') then
    delete from public.ton_kho where ten_sap = old.ten_sap and batch = old.batch;
    insert into public.ton_kho select * from public.ton_kho_tinh where ten_sap = old.ten_sap and batch = old.batch;
  end if;
  if tg_op in ('INSERT', 'UPDATE') then
    delete from public.ton_kho where ten_sap = new.ten_sap and batch = new.batch;
    insert into public.ton_kho select * from public.ton_kho_tinh where ten_sap = new.ten_sap and batch = new.batch;
  end if;
  return null;
end $$;
revoke execute on function public.lam_moi_ton_kho() from public, anon, authenticated;

create trigger lam_moi_ton_kho after insert or update or delete on public.giao_dich
  for each row execute function public.lam_moi_ton_kho();
