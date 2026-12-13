"""Gộp các sheet giao dịch của nui-tuyet.xlsx thành 1 bảng + sheet Danh mục.
Chạy lại bất cứ lúc nào: giá trị mới phát sinh được nối thêm vào cuối danh mục,
các mục đã có (kể cả mục người dùng tự thêm vào sheet DanhMuc) được giữ nguyên.
    python hop_nhat.py
"""
import os, re
from datetime import datetime
import openpyxl
from openpyxl.styles import Font, PatternFill
from openpyxl.worksheet.table import Table, TableStyleInfo
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.workbook.defined_name import DefinedName
from openpyxl.utils import get_column_letter as L

SRC, OUT = 'nui-tuyet.xlsx', 'nui-tuyet-hop-nhat.xlsx'
SHEETS = ['Bulong vlh', 'MMTB CCDC', 'Cấu kiện bãi 1', 'Cấu kiện bãi 2', 'Cấu kiện bãi 3']
COLS = ['Ngày', 'Vị trí', 'Chủng loại', 'Tên SAP', 'Batch', 'Đvt', 'Loại hình nhập/xuất',
        'Người nhận bàn giao', 'Bộ phận/đội', 'Số lượng', 'NHÂN VIÊN XUẤT KHO', 'Người cập nhật']
HEAD = COLS + ['Nguồn', 'Ghi chú']
# cột có danh mục -> tên vùng (Named range) dùng cho dropdown
DM = {'Vị trí': 'DM_ViTri', 'Chủng loại': 'DM_ChungLoai', 'Tên SAP': 'DM_TenSAP', 'Batch': 'DM_Batch',
      'Đvt': 'DM_Dvt', 'Loại hình nhập/xuất': 'DM_LoaiHinh', 'Người nhận bàn giao': 'DM_NguoiNhan',
      'Bộ phận/đội': 'DM_BoPhan', 'NHÂN VIÊN XUẤT KHO': 'DM_NVXuatKho', 'Người cập nhật': 'DM_NguoiCapNhat'}
DM_ROWS = 50000  # vùng danh mục đủ rộng để thêm mục mới không cần sửa công thức


def clean(v):
    if isinstance(v, str):
        v = re.sub(r'\s+', ' ', v).strip()
        return v or None
    return v


def key(v):
    # Excel so khớp danh sách không phân biệt hoa/thường; số -70.0 đọc lại thành -70 nên quy về float
    return str(float(v)) if isinstance(v, (int, float)) else str(v).casefold()


def to_date(v):
    if isinstance(v, str):
        try:
            return datetime.strptime(v.replace('.', ''), '%d/%m/%Y')  # '17/11./2026', '01/12/2026'
        except ValueError:
            return v
    return v


def to_qty(v):
    """Trả về (số lượng, ghi chú). Ghi chú khác None khi phải sửa chữ thành số."""
    if isinstance(v, str):
        try:
            return float(v.replace(',', '.')), None
        except ValueError:
            m = re.fullmatch(r'(-?\d+(?:[.,]\d+)?)-?\s*M?', v, re.I)  # '-2-' (gõ thừa '-'), '11M', '3,9M' (mét)
            if m:
                return float(m.group(1).replace(',', '.')), f'SL gốc: {v}'
    return v, None  # không nhận dạng được: giữ nguyên chữ để không mất dữ liệu


def read_rows():
    wb = openpyxl.load_workbook(SRC, data_only=True)  # lấy giá trị đã tính của các ô công thức
    rows, dropped = [], 0
    for name in SHEETS:
        ws = wb[name]
        for i, r in enumerate(ws.iter_rows(min_row=2, values_only=True), start=2):
            r = [clean(v) for v in r] + [None] * 12
            if r[3] is None:  # không có Tên SAP = dòng trống/rác
                dropped += any(v is not None for v in r)
                if isinstance(r[9], (int, float)) and r[9]:  # có số lượng mà thiếu Tên SAP: có thể là giao dịch thật bị mất
                    print(f'CẢNH BÁO: bỏ dòng {i} sheet "{name}" (có số lượng {r[9]} nhưng thiếu Tên SAP)')
                continue
            rec = r[:12]
            rec[0] = to_date(rec[0])
            raw_qty = rec[9]
            rec[9], qty_note = to_qty(raw_qty)
            if qty_note and raw_qty.upper().endswith('M'):
                rec[5] = 'MÉT'  # '11M', '3,9M': số lượng tính theo mét
            if rec[6]:
                rec[6] = rec[6].upper()
            if name == 'Cấu kiện bãi 3':
                rec[10] = None  # cột K ở sheet này là công thức ghép khóa, không phải nhân viên xuất kho
            note = ' | '.join(str(v) for v in [qty_note] + r[12:] if v is not None) or None
            rows.append(rec + [name, note])
    return rows, dropped


def old_catalog():
    """Danh mục đang có trong file kết quả lần trước (để giữ mục tự thêm tay)."""
    if not os.path.exists(OUT):
        return {}
    ws = openpyxl.load_workbook(OUT, read_only=True)['DanhMuc']
    hdr = next(ws.iter_rows(max_row=1, values_only=True))
    cat = {h: [] for h in hdr if h}
    for r in ws.iter_rows(min_row=2, values_only=True):
        for h, v in zip(hdr, r):
            if h in cat and clean(v) is not None:
                cat[h].append(clean(v))
    return cat


def build_catalog(rows):
    old = old_catalog()
    cat = {}
    for f in DM:
        i = COLS.index(f)
        seen, items = set(), []
        for v in old.get(f, []) + [r[i] for r in rows]:
            k = key(v)
            if v is not None and k not in seen:
                seen.add(k)
                items.append(v)
        cat[f] = items
    return cat


def write(rows, cat):
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = 'DuLieu'
    ws.append(HEAD)
    for r in rows:
        ws.append(r)
    n = len(rows) + 1
    for c in ws['A'][1:]:
        c.number_format = 'dd/mm/yyyy'
    for c in ws['J'][1:]:
        c.number_format = '#,##0.###'
    ws.add_table(Table(displayName='tblDuLieu', ref=f'A1:{L(len(HEAD))}{n}',
                       tableStyleInfo=TableStyleInfo(name='TableStyleMedium2', showRowStripes=True)))
    ws.freeze_panes = 'A2'
    for i, w in enumerate([12, 10, 18, 40, 8, 8, 14, 22, 22, 10, 22, 22, 16, 20], 1):
        ws.column_dimensions[L(i)].width = w

    dm = wb.create_sheet('DanhMuc')
    for j, f in enumerate(DM, 1):
        col = L(j)
        dm.cell(1, j, f)
        for i, v in enumerate(cat[f], 2):
            dm.cell(i, j, v)
        dm.add_table(Table(displayName='tbl' + DM[f][3:], ref=f'{col}1:{col}{max(len(cat[f]), 1) + 1}',
                           tableStyleInfo=TableStyleInfo(name='TableStyleLight9')))
        dm.column_dimensions[col].width = 40 if f == 'Tên SAP' else 22
        wb.defined_names[DM[f]] = DefinedName(DM[f], attr_text=f"DanhMuc!${col}$2:${col}${DM_ROWS}")
        # dropdown ở DuLieu; nhập giá trị ngoài danh mục chỉ cảnh báo (chạy lại script sẽ tự thêm vào danh mục)
        dv = DataValidation(type='list', formula1=f'={DM[f]}', allow_blank=True, errorStyle='warning',
                            errorTitle='Ngoài danh mục',
                            error=f'Giá trị chưa có trong DanhMuc cột "{f}". Thêm vào sheet DanhMuc hoặc chạy lại hop_nhat.py.')
        c = L(COLS.index(f) + 1)
        dv.add(f'{c}2:{c}{n + 10000}')
        ws.add_data_validation(dv)
    dm.freeze_panes = 'A2'

    font, bold = Font(name='Arial', size=10), Font(name='Arial', size=10, bold=True, color='FFFFFF')
    for sh in (ws, dm):
        for row in sh.iter_rows():
            for c in row:
                c.font = bold if c.row == 1 else font
    dm.cell(1, len(DM) + 2, 'Hướng dẫn').font = Font(name='Arial', bold=True)
    dm.cell(2, len(DM) + 2, 'Gõ mục mới ngay dưới cuối cột tương ứng; dropdown ở sheet DuLieu tự nhận.').font = font
    dm.cell(3, len(DM) + 2, 'Chạy lại hop_nhat.py: giá trị mới trong dữ liệu được tự nối thêm vào cuối danh mục.').font = font
    wb.save(OUT)


if __name__ == '__main__':
    rows, dropped = read_rows()
    cat = build_catalog(rows)
    # tự kiểm: mọi giá trị danh mục trong dữ liệu đều có trong DanhMuc
    for f in DM:
        keys = {key(v) for v in cat[f]}
        miss = {r[COLS.index(f)] for r in rows if r[COLS.index(f)] is not None and key(r[COLS.index(f)]) not in keys}
        assert not miss, (f, list(miss)[:5])
    write(rows, cat)
    from collections import Counter
    print('Số dòng gộp:', len(rows), dict(Counter(r[12] for r in rows)))
    print('Bỏ dòng rác (không có Tên SAP):', dropped)
    print('Ngày còn dạng chữ:', sum(isinstance(r[0], str) for r in rows),
          '| Số lượng còn dạng chữ:', [(r[12], r[3], r[9]) for r in rows if isinstance(r[9], str)])
    print('Danh mục:', {f: len(v) for f, v in cat.items()})
