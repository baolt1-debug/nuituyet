-- Tồn theo Tên SAP + Batch + Vị trí: phiếu Xuất hiện các vị trí còn hàng để chọn.
-- Lưu ý: nhiều phiếu xuất cũ của kho Bulong không ghi vị trí -> rơi vào vi_tri = '' (số theo vị trí ở kho đó có thể lệch).
create view public.ton_vi_tri with (security_invoker = true) as
select ten_sap, batch, coalesce(vi_tri, '') as vi_tri, sum(sl_bien_dong) as ton, max(ngay) as ngay_cuoi
from public.giao_dich
group by ten_sap, batch, coalesce(vi_tri, '');
revoke all on public.ton_vi_tri from anon, authenticated;
grant select on public.ton_vi_tri to authenticated;
