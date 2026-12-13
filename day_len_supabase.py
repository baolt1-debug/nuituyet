"""Đẩy nui-tuyet-hop-nhat.xlsx (DuLieu + DanhMuc) lên Supabase. Chỉ chạy 1 lần, khi bảng còn trống,
giữa supabase/01_schema.sql và supabase/02_after_import.sql (cần quyền anon tạm thời của bước 1).
    python day_len_supabase.py
"""
import json, urllib.request, urllib.error
import openpyxl

URL = 'https://sqtelbwcxxsdhxlfldxt.supabase.co/rest/v1/'
KEY = 'sb_publishable_Jwk6tm7kPXFQTI-y2euNEg_lS-IDEOx'  # publishable key: công khai được, quyền do RLS quyết định
SRC = 'nui-tuyet-hop-nhat.xlsx'
COLS = ['ngay', 'vi_tri', 'chung_loai', 'ten_sap', 'batch', 'dvt', 'loai_hinh', 'nguoi_nhan', 'bo_phan',
        'so_luong', 'nv_xuat_kho', 'nguoi_cap_nhat', 'nguon', 'ghi_chu']  # đúng thứ tự cột sheet DuLieu
LOAI = {'Vị trí': 'vi_tri', 'Chủng loại': 'chung_loai', 'Tên SAP': 'ten_sap', 'Batch': 'batch', 'Đvt': 'dvt',
        'Loại hình nhập/xuất': 'loai_hinh', 'Người nhận bàn giao': 'nguoi_nhan', 'Bộ phận/đội': 'bo_phan',
        'NHÂN VIÊN XUẤT KHO': 'nv_xuat_kho', 'Người cập nhật': 'nguoi_cap_nhat'}


def api(method, table, body=None, query=''):
    req = urllib.request.Request(URL + table + query, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={'apikey': KEY, 'Authorization': 'Bearer ' + KEY,
                                          'Content-Type': 'application/json', 'Prefer': 'return=minimal'})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        raise SystemExit(f'{method} {table} lỗi {e.code}: {e.read().decode()}')


def txt(v):
    if v is None:
        return None
    if isinstance(v, float) and v.is_integer():
        v = int(v)  # batch/tên dạng số: 1.0 -> '1'
    return str(v)


def push(table, rows, size=1000):
    for i in range(0, len(rows), size):
        api('POST', table, rows[i:i + size])
        print(f'  {table}: {min(i + size, len(rows))}/{len(rows)}')


wb = openpyxl.load_workbook(SRC, read_only=True)
for t in ('giao_dich', 'danh_muc'):
    assert json.loads(api('GET', t, query='?select=id&limit=1')) == [], f'Bảng {t} đã có dữ liệu: dừng để tránh đẩy trùng'

gd = []
for r in wb['DuLieu'].iter_rows(min_row=2, values_only=True):
    d = dict(zip(COLS, r))
    d = {k: txt(v) for k, v in d.items()} | {'ngay': d['ngay'].date().isoformat() if d['ngay'] else None,
                                            'so_luong': d['so_luong']}
    d['batch'] = d['batch'] or ''
    gd.append(d)

ws = wb['DanhMuc']
hdr = next(ws.iter_rows(max_row=1, values_only=True))
dm, seen = [], set()
for r in ws.iter_rows(min_row=2, values_only=True):
    for h, v in zip(hdr, r):
        if h in LOAI and txt(v) and (LOAI[h], txt(v).lower()) not in seen:  # khớp unique index (loai, lower(gia_tri))
            seen.add((LOAI[h], txt(v).lower()))
            dm.append({'loai': LOAI[h], 'gia_tri': txt(v)})

push('danh_muc', dm)
push('giao_dich', gd)
print('Xong:', len(dm), 'danh mục,', len(gd), 'giao dịch')
