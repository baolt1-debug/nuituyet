-- Thêm cột tim vào view ton_kho: Tên SAP + Batch + Đvt + Chủng loại + Kho + Vị trí còn tồn,
-- viết thường, bỏ dấu (kể cả chữ tách dấu NFD và đ → d), để web tìm không dấu trên mọi cột.
-- Web bỏ dấu câu tìm giống hệt (boDau trong app.js) rồi lọc tim ilike.
-- Đã chạy trên Supabase. KHÔNG chạy lại: file 10 đã đổi tên view này thành ton_kho_tinh, câu chặn dưới sẽ dừng ngay.
do $$ begin
  if (select relkind from pg_class where oid = 'public.ton_kho'::regclass) = 'r' then
    raise exception 'File 09 đã chạy rồi và đã được thay bằng file 10. Không cần chạy lại, database không bị thay đổi gì.';
  end if;
end $$;
create or replace view public.ton_kho with (security_invoker = true) as
select (g.ten_sap || '-' || g.batch) as khoa, g.ten_sap, g.batch, max(g.dvt) as dvt, max(g.chung_loai) as chung_loai,
  string_agg(distinct g.nguon, ', ') as nguon,
  sum(case when g.sl_bien_dong > 0 then g.sl_bien_dong else 0 end) as nhap,
  sum(case when g.sl_bien_dong < 0 then -g.sl_bien_dong else 0 end) as xuat,
  sum(g.sl_bien_dong) as ton, max(g.ngay) as ngay_cuoi,
  (select string_agg(v.vi_tri, ', ' order by v.ton desc, v.vi_tri) from public.ton_vi_tri v
    where v.ten_sap = g.ten_sap and v.batch = g.batch and v.ton > 0 and v.vi_tri <> '') as vi_tri,
  translate(regexp_replace(normalize(lower(concat_ws(' ', g.ten_sap, g.batch, max(g.dvt), max(g.chung_loai), string_agg(distinct g.nguon, ', '),
    (select string_agg(v.vi_tri, ' ') from public.ton_vi_tri v
      where v.ten_sap = g.ten_sap and v.batch = g.batch and v.ton > 0 and v.vi_tri <> ''))), NFD), '[̀-ͯ]', '', 'g'), 'đ', 'd') as tim
from public.giao_dich g group by g.ten_sap, g.batch;
