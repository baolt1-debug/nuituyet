// Kho Núi Tuyết — xuất nhập tồn. Dữ liệu ở Supabase; quyền và chống âm kho do database quyết định (RLS + trigger),
// phần kiểm tra ở đây chỉ để báo trước cho người dùng.
const sb = supabase.createClient('https://sqtelbwcxxsdhxlfldxt.supabase.co', 'sb_publishable_Jwk6tm7kPXFQTI-y2euNEg_lS-IDEOx');

// ma = giá trị cột nguon trong database (giữ nguyên tên sheet gốc); ten = tên hiện trên sidebar
const NHOM_KHO = [
  { nhom: 'Kho vật tư', kho: [{ ma: 'Bulong vlh', ten: 'Bulong – vật liệu hàn' }, { ma: 'MMTB CCDC', ten: 'MMTB – CCDC' }] },
  { nhom: 'Bãi cấu kiện', kho: [{ ma: 'Cấu kiện bãi 1', ten: 'Bãi 1' }, { ma: 'Cấu kiện bãi 2', ten: 'Bãi 2' }, { ma: 'Cấu kiện bãi 3', ten: 'Bãi 3' }] },
];
const DS_KHO = NHOM_KHO.flatMap(n => n.kho);
const KHO = DS_KHO.map(k => k.ma);
const tenKho = ma => ma ? DS_KHO.find(k => k.ma === ma)?.ten ?? ma : 'Tất cả kho';
const tenCacKho = s => (s || '').split(', ').filter(Boolean).map(tenKho).join(', '); // nguon của view = "A, B"
const LOAI_DM = { ten_sap: 'Tên SAP', batch: 'Batch', vi_tri: 'Vị trí', chung_loai: 'Chủng loại', dvt: 'Đvt',
  nguoi_nhan: 'Người nhận bàn giao', bo_phan: 'Bộ phận/đội', nv_xuat_kho: 'Nhân viên xuất kho', nguoi_cap_nhat: 'Người cập nhật' };
const TRANG = 100;   // dòng mỗi trang ở bảng tồn / lịch sử
const LO = 1000;     // PostgREST trả tối đa 1000 dòng mỗi lần gọi

// ---------- tiện ích ----------
const $ = id => document.getElementById(id);
const esc = v => v == null ? '' : String(v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const so = v => v == null || v === '' ? '' : Number(v).toLocaleString('vi-VN', { maximumFractionDigits: 3 });
const soDau = v => (v > 0 ? '+' : v < 0 ? '−' : '') + so(Math.abs(v));
const ngay = v => v ? v.split('-').reverse().join('/') : '';
const homNay = () => new Date().toLocaleDateString('sv-SE'); // yyyy-mm-dd theo giờ máy
const like = s => '%' + s.trim().replace(/[%_\\]/g, m => '\\' + m) + '%';
const gon = s => (s ?? '').replace(/\s+/g, ' ').trim();       // giống btrim + gộp khoảng trắng phía server
const lamTron = x => Math.round(x * 1e6) / 1e6 || 0;          // tránh 0.1 + 0.2 = 0.30000000000000004 và "-0"
const TAG = { 'NHẬP': 'nhap', 'XUẤT': 'xuat', 'TỒN ĐẦU': 'dau' };
const tag = lh => lh ? `<span class="tag ${TAG[lh] || ''}">${esc(lh)}</span>` : '';
const bao = (el, text, ok) => { el.className = 'bao ' + (ok ? 'ok' : 'loi'); el.textContent = text; };
const tatBao = el => { el.className = 'bao'; el.textContent = ''; };
const dongTrong = (n, text) => `<tr><td colspan="${n}" class="trong">${text}</td></tr>`;
const dangTai = (body, b) => $(body).closest('.bang').setAttribute('aria-busy', b); // làm mờ kết quả cũ trong lúc tải
// Supabase Auth bắt buộc email: tài khoản chỉ có tên đăng nhập được lưu thành "<tên>@nuituyet.local", web chỉ hiện "<tên>"
const MIEN_TK = '@nuituyet.local';
const thanhEmail = s => (s = s.trim().toLowerCase()).includes('@') ? s : s + MIEN_TK;
const tenTk = e => e?.endsWith(MIEN_TK) ? e.slice(0, -MIEN_TK.length) : e;

// Gọi Supabase: luôn trả { data, count, error }, kể cả khi mất mạng; lỗi kỹ thuật được đổi sang câu nhân viên kho hiểu
const LOI_MANG = 'Không kết nối được máy chủ. Kiểm tra mạng rồi thử lại.';
async function goi(q) {
  let kq;
  try { kq = await q; } catch { return { data: null, count: null, error: { message: LOI_MANG } }; }
  const e = kq.error;
  if (e) {
    if (/Failed to fetch|NetworkError|Load failed/i.test(e.message)) e.message = LOI_MANG;
    else if (['42501', 'PGRST301', 'PGRST303'].includes(e.code) || /JWT/i.test(e.message))
      e.message = 'Phiên đăng nhập đã hết hạn. Tải lại trang và đăng nhập lại.';
  }
  return kq;
}
// Tải hết mọi dòng của một truy vấn, từng lô 1000. taoQ(from, to) phải có order theo cột duy nhất để các lô không trùng/sót.
async function taiHet(taoQ) {
  const rows = [];
  for (let from = 0; ; from += LO) {
    const { data, error } = await goi(taoQ(from, from + LO - 1));
    if (error) return { data: null, error };
    rows.push(...data);
    if (data.length < LO) return { data: rows, error: null };
  }
}
// Chỉ nhận kết quả của lần gọi mới nhất (người dùng gõ/bấm nhanh thì kết quả cũ về sau sẽ bị bỏ)
function moiNhat() { let n = 0; return () => { const id = ++n; return () => id === n; }; }

// ---------- đăng nhập ----------
async function khoiDong() {
  const { data: { session }, error } = await sb.auth.getSession();
  if (error) bao($('baoDangNhap'), LOI_MANG);
  $('dangNhap').hidden = !!session;
  $('app').hidden = !session;
  if (!session) return $('email').focus();
  $('email-dn').textContent = tenTk(session.user.email);
  DS_KHO.forEach(k => $('f_nguon').add(new Option(k.ten, k.ma)));
  $('f_ngay').value = homNay();
  taiTon(0);
  taiGoiY();
  // chỉ ẩn nút; database mới là nơi chặn: Người dùng theo vai trò admin, Nhật ký theo id trong private.xem_nhat_ky()
  const { data: hs } = await goi(sb.from('nguoi_dung').select('vai_tro').eq('id', session.user.id).maybeSingle());
  laAdmin = hs?.vai_tro === 'admin';
  $('tab-nguoidung').hidden = !laAdmin;
  toiId = session.user.id;
  xemNk = session.user.email === 'baolt1@daidung.vn';
  $('tab-nhatky').hidden = !xemNk;
  if (xemNk) napNguoiLoc();
  const t = location.hash.slice(1); // F5 thì ở lại đúng trang đang mở (tab ghi trên địa chỉ web: #lichsu…)
  if (t !== 'ton' && TABS[t] && !$('tab-' + t).hidden) moTab(t);
}
$('hienMk').onclick = () => {
  const hien = $('matKhau').type === 'password';
  $('matKhau').type = hien ? 'text' : 'password';
  $('hienMk').setAttribute('aria-pressed', hien);
};
$('dangNhap').onsubmit = async e => {
  e.preventDefault();
  const nut = e.submitter; nut.disabled = true;
  const { error } = await goi(sb.auth.signInWithPassword({ email: thanhEmail($('email').value), password: $('matKhau').value }));
  nut.disabled = false;
  if (error) return bao($('baoDangNhap'), error.code === 'invalid_credentials' ? 'Sai tên đăng nhập hoặc mật khẩu.' : error.message);
  location.reload();
};
$('dangXuat').onclick = async () => {
  await boGiuCho();
  const { error } = await goi(sb.auth.signOut());
  if (error) await sb.auth.signOut({ scope: 'local' }); // mất mạng vẫn phải xóa phiên trên máy (máy kho dùng chung)
  location.reload();
};
// phiên hết hạn / đăng xuất ở tab khác: quay về màn hình đăng nhập thay vì hiện bảng rỗng
sb.auth.onAuthStateChange(ev => { if (ev === 'SIGNED_OUT' && !$('app').hidden) location.reload(); });

// ---------- tab (chức năng trên sidebar) ----------
const TABS = { ton: 'Tồn kho', phieu: 'Nhập / Xuất', lichsu: 'Lịch sử', danhmuc: 'Danh mục', nguoidung: 'Người dùng', nhatky: 'Nhật ký', luong: 'Luồng công việc', huongdan: 'Hướng dẫn' };
let tabMo = 'ton';
Object.keys(TABS).forEach(t => $('tab-' + t).onclick = () => { moTab(t); dongMenu(); });
function moTab(t) {
  tabMo = t;
  history.replaceState(null, '', '#' + t);
  Object.keys(TABS).forEach(x => {
    $('tab-' + x).setAttribute('aria-selected', x === t);
    $('trang-' + x).hidden = x !== t;
  });
  capNhatTieuDe();
  if (t === 'lichsu') taiLs(0);
  if (t === 'danhmuc') taiDm();
  if (t === 'nguoidung') taiNd();
  if (t === 'nhatky') taiNk(0);
  if (t === 'luong' && !$('soDo').src) $('soDo').src = 'luong-cong-viec.html'; // ~1MB, chỉ tải khi mở
  if (t === 'phieu') $('f_ten_sap').focus();
}
// mục lục hướng dẫn: cuộn tới mục, không đổi #tab trên địa chỉ web
$('trang-huongdan').onclick = e => {
  const a = e.target.closest('a[href^="#hd-"]'); if (!a) return;
  e.preventDefault(); document.querySelector(a.hash).scrollIntoView();
};
function capNhatTieuDe() {
  $('tieuDe').textContent = TABS[tabMo];
}

// ---------- menu trên điện thoại ----------
// thu gọn sidebar trên máy tính; nhớ lựa chọn trên máy này
function datGon(gon) {
  $('app').classList.toggle('gon', gon);
  const nhan = gon ? 'Mở rộng menu' : 'Thu gọn menu';
  $('thuGon').setAttribute('aria-expanded', !gon); $('thuGon').setAttribute('aria-label', nhan); $('thuGon').title = nhan;
  localStorage.setItem('sbGon', gon ? '1' : '');
}
datGon(localStorage.getItem('sbGon') === '1');
$('thuGon').onclick = () => datGon(!$('app').classList.contains('gon'));
function dongMenu() { $('app').classList.remove('mo-menu'); $('manChe').hidden = true; $('nutMenu').setAttribute('aria-expanded', 'false'); }
$('nutMenu').onclick = () => { $('app').classList.add('mo-menu'); $('manChe').hidden = false; $('nutMenu').setAttribute('aria-expanded', 'true'); };
$('manChe').onclick = dongMenu;
document.addEventListener('keydown', e => { if (e.key === 'Escape') dongMenu(); });

// ---------- co dãn cột mọi bảng: kéo vạch ở mép phải tiêu đề cột ----------
document.querySelectorAll('.bang table').forEach(bang => bang.querySelectorAll('thead th').forEach(th => {
  const keo = document.createElement('span');
  keo.className = 'keo-cot'; keo.setAttribute('aria-hidden', 'true'); keo.title = 'Kéo để co dãn cột';
  th.append(keo);
  keo.addEventListener('pointerdown', e => {
    e.preventDefault();
    if (!bang.classList.contains('co-dan')) { // lần đầu: chốt độ rộng đang thấy rồi mới chuyển sang độ rộng cố định
      const rong = [...bang.querySelectorAll('thead th')].map(x => Math.ceil(x.getBoundingClientRect().width) + 1); // +1: offsetWidth làm tròn xuống làm chữ vừa khít bị cắt
      bang.querySelectorAll('thead th').forEach((x, i) => x.style.width = rong[i] + 'px');
      bang.style.width = rong.reduce((a, b) => a + b, 0) + 'px';
      bang.classList.add('co-dan');
    }
    const x0 = e.clientX, w0 = th.offsetWidth, t0 = bang.offsetWidth;
    const di = ev => { const w = Math.max(40, w0 + ev.clientX - x0); th.style.width = w + 'px'; bang.style.width = t0 + w - w0 + 'px'; };
    const tha = () => { document.removeEventListener('pointermove', di); document.removeEventListener('pointerup', tha); document.body.classList.remove('dang-keo'); };
    document.addEventListener('pointermove', di); document.addEventListener('pointerup', tha);
    document.body.classList.add('dang-keo');
  });
}));

// ---------- tồn kho ----------
let tonTrang = 0;
const tonMoi = moiNhat();
async function taiTon(p) {
  tonTrang = Math.max(0, p);
  const conMoi = tonMoi();
  let q = sb.from('ton_kho').select('ten_sap,batch,dvt,chung_loai,nguon,vi_tri,nhap,xuat,ton,ngay_cuoi', { count: 'exact' }).order('ten_sap').order('batch')
    .range(tonTrang * TRANG, tonTrang * TRANG + TRANG - 1);
  const tim = boDau(gon($('tonQ').value));
  if (tim) { // cột tim của view = mọi cột đã bỏ dấu; giá trị đặt trong "..." nên phải thoát \ và "
    const v = '"' + like(tim).replace(/[\\"]/g, m => '\\' + m) + '"';
    const kho = DS_KHO.filter(k => boDau(k.ten).includes(tim)).map(k => `nguon.ilike."${like(k.ma)}"`); // tìm theo tên kho hiển thị
    q = q.or([`tim.ilike.${v}`, ...kho].join(','));
  }
  $('tonDem').textContent = 'Đang tải…'; dangTai('tonBody', true);
  const { data, count, error } = await goi(q);
  if (!conMoi()) return;
  dangTai('tonBody', false);
  if (error) { $('tonDem').textContent = ''; $('tonBody').innerHTML = dongTrong(10, 'Lỗi tải tồn kho: ' + esc(error.message)); return; }
  $('tonBody').innerHTML = data.map(r => `<tr class="mo-the" tabindex="0" data-sap="${esc(r.ten_sap)}" data-batch="${esc(r.batch)}">
    <td class="ten">${esc(r.ten_sap)}</td><td>${esc(r.batch)}</td><td>${esc(r.dvt)}</td><td>${esc(r.chung_loai)}</td><td>${esc(tenCacKho(r.nguon))}</td>
    <td>${esc(r.vi_tri)}</td>
    <td class="so">${so(r.nhap)}</td><td class="so">${so(r.xuat)}</td><td class="so ton ${r.ton < 0 ? 'am' : ''}">${so(r.ton)}</td>
    <td>${ngay(r.ngay_cuoi)}</td></tr>`).join('') || dongTrong(10, 'Không có mã nào khớp bộ lọc.');
  const soTrang = Math.max(1, Math.ceil(count / TRANG));
  $('tonDem').textContent = `${count.toLocaleString('vi-VN')} mã · trang ${tonTrang + 1}/${soTrang}`;
  $('tonTruoc').disabled = tonTrang === 0;
  $('tonSau').disabled = tonTrang + 1 >= soTrang;
}
$('locTon').onsubmit = e => { e.preventDefault(); taiTon(0); };
let hoanTim; // gõ tới đâu tìm tới đó, chờ ngưng gõ 150 ms cho đỡ gọi server
$('tonQ').addEventListener('input', () => { clearTimeout(hoanTim); hoanTim = setTimeout(() => taiTon(0), 150); });$('tonTruoc').onclick = () => taiTon(tonTrang - 1);
$('tonSau').onclick = () => taiTon(tonTrang + 1);
const moTheTuDong = tr => tr && moThe(tr.dataset.sap, tr.dataset.batch);
$('tonBody').onclick = e => moTheTuDong(e.target.closest('tr[data-sap]'));
$('tonBody').onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); moTheTuDong(e.target.closest('tr[data-sap]')); } };

// ---------- thẻ kho 1 mã (modal) ----------
const theMoi = moiNhat();
async function moThe(sap, batch) {
  const conMoi = theMoi();
  $('theTieuDe').textContent = sap;
  $('thePhu').textContent = batch ? 'Batch ' + batch : 'Không có batch';
  $('theTong').innerHTML = '<div>Đang tải…</div>';
  $('theBody').innerHTML = '';
  $('theKho').showModal();
  const { data, error } = await taiHet((a, b) => sb.from('giao_dich').select('*').eq('ten_sap', sap).eq('batch', batch)
    .order('ngay', { ascending: true, nullsFirst: true }).order('id').range(a, b));
  if (!conMoi()) return;
  if (error) { $('theTong').innerHTML = `<div class="am">Lỗi: ${esc(error.message)}</div>`; return; }
  let ton = 0, nhap = 0, xuat = 0;
  $('theBody').innerHTML = data.map(r => {
    const sl = Number(r.sl_bien_dong);
    ton = lamTron(ton + sl);
    if (sl > 0) nhap = lamTron(nhap + sl); else xuat = lamTron(xuat - sl);
    const laXuat = sl < 0 || r.loai_hinh === 'XUẤT';
    return `<tr><td>${ngay(r.ngay)}</td>
      <td class="so duong">${laXuat ? '' : so(sl)}</td><td class="so am">${laXuat ? so(-sl) : ''}</td>
      <td class="so ton ${ton < 0 ? 'am' : ''}">${so(ton)}</td><td>${esc(r.dvt)}</td><td>${esc(r.vi_tri)}</td>
      <td>${esc(r.nguoi_nhan)}</td><td>${esc(r.bo_phan)}</td><td>${esc(r.nv_xuat_kho)}</td>
      <td>${esc(tenTk(r.nguoi_cap_nhat))}</td><td>${esc(r.ghi_chu)}</td></tr>`;
  }).join('') || dongTrong(11, 'Mã này chưa có giao dịch.');
  $('theTong').innerHTML = `<div>Giao dịch<b>${data.length.toLocaleString('vi-VN')}</b></div>
    <div>Tổng nhập<b>${so(nhap)}</b></div><div>Tổng xuất<b>${so(xuat)}</b></div>
    <div>Tồn<b class="${ton < 0 ? 'am' : ''}">${so(ton)}</b></div>`;
  $('theBang').scrollTop = $('theBang').scrollHeight; // giao dịch mới nhất ở cuối
}
$('theDong').onclick = () => $('theKho').close();
$('theKho').onclick = e => { // bấm vào nền mờ bên ngoài khung để đóng
  const r = $('theKho').getBoundingClientRect();
  if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) $('theKho').close();
};

// ---------- lịch sử ----------
let lsTrang = 0;
const lsMoi = moiNhat();
async function taiLs(p) {
  lsTrang = Math.max(0, p);
  const conMoi = lsMoi();
  // estimated: dưới 1.000 dòng đếm chính xác, trên thì lấy ước lượng của Postgres (đếm chính xác 1,3 triệu phiếu mất vài giây)
  let q = sb.from('giao_dich').select('*', { count: 'estimated' }).order('ngay', { ascending: false, nullsFirst: false })
    .order('id', { ascending: false }).range(lsTrang * TRANG, lsTrang * TRANG + TRANG - 1);
  if ($('lsQ').value.trim()) q = q.ilike('ten_sap', like($('lsQ').value));
  if ($('lsLoai').value) q = q.eq('loai_hinh', $('lsLoai').value);
  if ($('lsTu').value) q = q.gte('ngay', $('lsTu').value);
  if ($('lsDen').value) q = q.lte('ngay', $('lsDen').value);
  $('lsDem').textContent = 'Đang tải…'; dangTai('lsBody', true);
  const { data, count, error } = await goi(q);
  if (!conMoi()) return;
  dangTai('lsBody', false);
  if (error) { $('lsDem').textContent = ''; $('lsBody').innerHTML = dongTrong(13, 'Lỗi tải lịch sử: ' + esc(error.message)); return; }
  $('lsBody').innerHTML = data.map(r => `<tr><td>${ngay(r.ngay)}</td><td>${tag(r.loai_hinh)}</td><td class="ten">${esc(r.ten_sap)}</td>
    <td>${esc(r.batch)}</td><td class="so ${r.sl_bien_dong < 0 ? 'am' : 'duong'}">${soDau(Number(r.sl_bien_dong))}</td><td>${esc(r.dvt)}</td>
    <td>${esc(tenCacKho(r.nguon))}</td><td>${esc(r.vi_tri)}</td><td>${esc(r.nguoi_nhan)}</td><td>${esc(r.bo_phan)}</td><td>${esc(r.nv_xuat_kho)}</td>
    <td>${esc(tenTk(r.nguoi_cap_nhat))}</td><td>${esc(r.ghi_chu)}</td></tr>`).join('') || dongTrong(13, 'Không có giao dịch nào khớp bộ lọc.');
  const soTrang = Math.max(lsTrang + 1, Math.ceil(count / TRANG));
  $('lsDem').textContent = `${count > 1000 ? 'khoảng ' : ''}${count.toLocaleString('vi-VN')} giao dịch · trang ${lsTrang + 1}/${soTrang}`;
  $('lsTruoc').disabled = lsTrang === 0;
  $('lsSau').disabled = data.length < TRANG; // số đếm có thể là ước lượng, nên dựa vào trang hiện tại có đầy hay không
}
$('locLs').onsubmit = e => { e.preventDefault(); taiLs(0); };
$('lsTruoc').onclick = () => taiLs(lsTrang - 1);
$('lsSau').onclick = () => taiLs(lsTrang + 1);

// ---------- danh mục cho các ô chọn của phiếu ----------
const GOI_Y = ['ten_sap', 'batch', 'dvt', 'vi_tri', 'chung_loai']; // ô phiếu chọn từ danh mục (có "+ Thêm")
const DM = Object.fromEntries(GOI_Y.map(l => [l, []]));           // loai -> [gia_tri], tải 1 lần, cập nhật tại chỗ
const coTrongDm = (loai, v) => DM[loai].some(x => x.toLowerCase() === v.toLowerCase());
async function taiGoiY() {
  const { data, error } = await taiHet((a, b) => sb.from('danh_muc').select('id,loai,gia_tri').in('loai', GOI_Y).order('id').range(a, b));
  if (error) return bao($('baoPhieu'), 'Không tải được danh mục: ' + error.message);
  GOI_Y.forEach(l => DM[l] = []);
  data.forEach(r => DM[r.loai].push(r.gia_tri));
  GOI_Y.forEach(kiemMoi);
}
function themGoiY(loai, v) { // giá trị vừa thêm/lưu: đưa vào danh mục tại chỗ, không tải lại cả danh mục
  if (v && DM[loai] && !coTrongDm(loai, v)) DM[loai].unshift(v);
}

// Ô chọn kiểu combobox: gõ để lọc (không cần dấu), ↑ ↓ Enter Esc; chưa có thì dòng "+ Thêm" ghi luôn vào danh mục.
// uuTien(): [{ v, nhan }] hiện trước (vd batch / vị trí còn tồn của mã đang chọn).
const boDau = s => s.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/đ/gi, 'd').toLowerCase();
const TOI_DA = 60; // số dòng hiện tối đa trong danh sách
function taoCombo(loai, uuTien = () => []) {
  const o = $('f_' + loai), ds = document.createElement('ul');
  ds.className = 'combo-ds'; ds.id = 'ds_' + loai; ds.setAttribute('role', 'listbox'); ds.hidden = true;
  o.after(ds);
  o.closest('label').classList.add('combo');
  Object.entries({ role: 'combobox', 'aria-autocomplete': 'list', 'aria-expanded': 'false', 'aria-controls': ds.id, autocomplete: 'off' })
    .forEach(([k, v]) => o.setAttribute(k, v));
  let muc = [], chon = -1;

  function ve() {
    const v = gon(o.value), k = boDau(v);
    const da = new Set(), tatCa = [];
    for (const x of [...uuTien(), ...DM[loai].map(g => ({ v: g }))]) {
      const kk = x.v.toLowerCase();
      if (!x.v || da.has(kk)) continue;
      da.add(kk); tatCa.push(x);
    }
    // ô trống: hiện cả danh mục (mục còn tồn lên đầu); riêng Tên SAP 8.000+ mục thì chờ gõ
    muc = k ? tatCa.filter(x => boDau(x.v).includes(k)).slice(0, TOI_DA) : (tatCa.length <= 500 ? tatCa : uuTien());
    if (v && !coTrongDm(loai, v) && !muc.some(x => x.v.toLowerCase() === v.toLowerCase())) muc.push({ v, them: true });
    chon = Math.min(chon, muc.length - 1);
    ds.innerHTML = muc.map((x, i) => `<li role="option" id="${ds.id}_${i}" data-i="${i}" aria-selected="${i === chon}"
      class="${x.them ? 'them' : ''}">${x.them ? `+ Thêm "${esc(x.v)}"` : esc(x.v)}${x.nhan ? `<small>${esc(x.nhan)}</small>` : ''}</li>`).join('');
    ds.hidden = !muc.length;
    o.setAttribute('aria-expanded', !ds.hidden);
    o.setAttribute('aria-activedescendant', chon >= 0 ? `${ds.id}_${chon}` : '');
    ds.querySelector('[aria-selected=true]')?.scrollIntoView({ block: 'nearest' });
  }
  function dong() { ds.hidden = true; chon = -1; o.setAttribute('aria-expanded', 'false'); o.removeAttribute('aria-activedescendant'); }
  async function chonMuc(i) {
    const m = muc[i]; if (!m) return;
    if (m.them) {
      const { error } = await goi(sb.from('danh_muc').insert({ loai, gia_tri: m.v }));
      if (error && error.code !== '23505') return bao($('baoPhieu'), 'Không thêm được vào danh mục: ' + error.message);
      themGoiY(loai, m.v);
      bao($('baoPhieu'), `Đã thêm "${m.v}" vào danh mục ${LOAI_DM[loai]}.`, true);
    }
    o.value = m.v;
    dong();
    o.dispatchEvent(new Event('change', { bubbles: true })); // để capNhatTon / xemTruoc / kiemMoi chạy như khi gõ tay
  }

  o.addEventListener('focus', ve);
  o.addEventListener('input', () => { chon = -1; ve(); });
  o.addEventListener('blur', dong);
  ds.addEventListener('mousedown', e => e.preventDefault()); // giữ focus ở ô khi bấm vào danh sách
  ds.addEventListener('click', e => { const li = e.target.closest('li'); if (li) chonMuc(+li.dataset.i); });
  o.addEventListener('keydown', e => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (ds.hidden) { ve(); return; }
      chon = (chon + (e.key === 'ArrowDown' ? 1 : -1) + muc.length) % muc.length;
      ve();
    } else if (e.key === 'Enter' && !ds.hidden) {
      e.preventDefault(); // đang mở danh sách thì Enter là chọn, không lưu phiếu
      if (chon >= 0) chonMuc(chon); else dong();
    } else if (e.key === 'Escape' && !ds.hidden) { e.stopPropagation(); dong(); }
  });
}

// ---------- phiếu nhập/xuất ----------
let tonHienTai = null;    // tồn của Tên SAP + Batch đang chọn (null = chưa biết)
let batchCuaMa = [];      // [{ batch, ton }] các batch của Tên SAP đang chọn
let sapTruoc = null;      // để biết khi nào đổi sang mặt hàng khác
const phieuMoi = moiNhat();
const loaiHinh = () => document.querySelector('input[name=loai_hinh]:checked').value;

async function capNhatTon() {
  const sap = gon($('f_ten_sap').value), batch = gon($('f_batch').value);
  const conMoi = phieuMoi();
  tonHienTai = null; viTri = []; giuKhac = [];
  $('tonMa').textContent = sap ? sap + (batch ? ' · Batch ' + batch : ' · không batch') : 'Chưa chọn mã';
  if (!sap) { $('tonHienTai').textContent = '—'; return xemTruoc(); }
  $('tonHienTai').textContent = '…';
  const [ton, vt, giu] = await Promise.all([
    goi(sb.from('ton_kho').select('batch,ton,dvt,chung_loai,nguon').eq('ten_sap', sap)),
    goi(sb.from('ton_vi_tri').select('vi_tri,ton').eq('ten_sap', sap).eq('batch', batch).order('ton', { ascending: false })),
    goi(sb.from('giu_cho').select('nguoi_id,email,vi_tri,so_luong').eq('ten_sap', sap).eq('batch', batch)),
  ]);
  if (!conMoi()) return;
  const error = ton.error || vt.error || giu.error;
  if (error) { $('tonHienTai').textContent = '—'; xemTruoc(); return bao($('baoPhieu'), 'Không tải được tồn: ' + error.message); }
  viTri = vt.data.map(r => ({ ...r, ton: Number(r.ton) }));
  giuKhac = giu.data.filter(r => r.nguoi_id !== toiId);
  batchCuaMa = ton.data; // ô Batch gợi ý các batch của mã này trước, kèm tồn
  const dong = ton.data.find(r => r.batch === batch) || ton.data[0];
  const dungBatch = dong?.batch === batch;
  tonHienTai = dungBatch ? Number(dong.ton) : 0;
  if (sap !== sapTruoc) { // đổi mặt hàng: lấy Đvt / Chủng loại / Kho của mã mới, không giữ của mặt hàng trước
    $('f_vi_tri').value = '';
    $('f_dvt').value = dong?.dvt || '';
    $('f_chung_loai').value = dong?.chung_loai || '';
    const kho = KHO.find(k => (dong?.nguon || '').includes(k)); if (kho) $('f_nguon').value = kho;
    sapTruoc = sap;
  }
  $('tonHienTai').textContent = so(tonHienTai);
  $('tonHienTai').className = 'lon' + (tonHienTai < 0 ? ' am' : '');
  if (!dungBatch) $('tonMa').textContent += ' (mã mới)';
  tuDienViTri();
  xemTruoc();
  kiemTatCaMoi(); // Đvt / Chủng loại / Vị trí có thể vừa được điền tự động
}

// Vị trí còn tồn của mã đang chọn (chỉ hiện khi Xuất). Chỉ báo, không chặn: chống âm kho tính theo Tên SAP + Batch.
let viTri = [];   // [{ vi_tri, ton }] ; vi_tri '' = phiếu cũ không ghi vị trí
const conHang = () => viTri.filter(r => r.ton > 0);
function tuDienViTri() { // chỉ 1 vị trí còn hàng và ô Vị trí đang trống: điền luôn
  const co = conHang().filter(r => r.vi_tri);
  if (loaiHinh() === 'XUẤT' && !gon($('f_vi_tri').value) && co.length === 1) $('f_vi_tri').value = co[0].vi_tri;
}
// Vẽ danh sách vị trí; trả về câu cảnh báo nếu phiếu xuất vượt tồn tại vị trí đã chọn (database cũng chặn: ÂM VỊ TRÍ)
function veViTri(xuat, sl) {
  $('viTriTon').hidden = !xuat || tonHienTai == null;
  if ($('viTriTon').hidden) return null;
  const nhap = gon($('f_vi_tri').value), chon = nhap.toLowerCase();
  const co = conHang();
  // số trên nút = khả dụng (tồn trừ phần người khác đang giữ tại vị trí đó)
  $('dsViTri').innerHTML = co.map(r => `<button type="button" data-vt="${esc(r.vi_tri)}" aria-pressed="${r.vi_tri.toLowerCase() === chon}">
      <span class="${r.vi_tri ? '' : 'khong-ro'}">${esc(r.vi_tri || 'Chưa ghi vị trí')}</span><b>${so(lamTron(r.ton - giuTai(r.vi_tri)))}</b></button>`).join('')
    || '<span class="mo">Không vị trí nào còn hàng.</span>';
  // ô Vị trí trống = xuất từ nhóm "Chưa ghi vị trí"
  const tonThat = viTri.find(x => x.vi_tri.toLowerCase() === chon)?.ton ?? 0;
  const giuVT = giuTai(nhap), tonVT = lamTron(tonThat - giuVT);
  let vuot = null;
  if (sl > 0 && sl > tonVT) {
    vuot = sl <= tonThat ? `Người khác đang giữ ${so(giuVT)} tại ${nhap || 'nhóm Chưa ghi vị trí'}; chỉ còn khả dụng ${so(Math.max(tonVT, 0))}.`
      : !nhap ? (co.length ? 'Chưa chọn vị trí xuất. Chọn một vị trí còn hàng ở danh sách.' : 'Không vị trí nào còn hàng để xuất.')
      : tonThat > 0 ? `Âm vị trí: ${nhap} chỉ còn ${so(tonThat)}, không xuất được ${so(sl)}.`
      : `Vị trí ${nhap} không còn hàng của mã này.`;
  }
  $('viTriGhiChu').textContent = viTri.some(r => !r.vi_tri && r.ton !== 0)
    ? 'Có phiếu cũ không ghi vị trí; phần đó nằm ở nhóm "Chưa ghi vị trí".' : '';
  return vuot;
}
$('dsViTri').onclick = e => {
  const b = e.target.closest('button[data-vt]'); if (!b) return;
  $('f_vi_tri').value = b.dataset.vt;
  xemTruoc();
  kiemMoi('vi_tri');
};

// Đánh dấu "Mới" khi giá trị chưa có trong danh mục (không bấm "+ Thêm" thì trigger them_danh_muc vẫn thêm khi lưu phiếu)
function kiemMoi(loai) {
  const v = gon($('f_' + loai).value);
  $('moi_' + loai).hidden = !v || !DM[loai].length || coTrongDm(loai, v); // danh mục chưa tải xong thì chưa kết luận
}
const kiemTatCaMoi = () => GOI_Y.forEach(kiemMoi);
GOI_Y.forEach(l => $('f_' + l).addEventListener('change', () => kiemMoi(l)));
$('f_vi_tri').addEventListener('change', xemTruoc);

const theoTon = (ds, cot) => () => ds().filter(r => r[cot] && r.ton > 0).map(r => ({ v: r[cot], nhan: 'Tồn ' + so(r.ton) }));
taoCombo('ten_sap');
taoCombo('batch', theoTon(() => batchCuaMa, 'batch'));
taoCombo('dvt');
taoCombo('vi_tri', theoTon(() => viTri, 'vi_tri'));
taoCombo('chung_loai');
function xemTruoc() { // báo trước trên giao diện; chặn thật nằm ở trigger database
  const lh = loaiHinh(), sl = Math.abs(Number($('f_so_luong').value) || 0), xuat = lh === 'XUẤT';
  const bienDong = xuat ? -sl : sl;
  $('nhanNv').textContent = xuat ? 'Nhân viên xuất kho' : 'Nhân viên nhập kho';
  const sau = tonHienTai == null ? null : lamTron(tonHienTai + bienDong);
  const vuot = xuat && sl > 0 && sau != null && sau < 0;
  const giu = xuat ? giuTai(null) : 0, khaDung = lamTron(tonHienTai - giu);
  const vuotGiu = !vuot && xuat && sl > 0 && tonHienTai != null && sl > khaDung;
  $('nhanBienDong').textContent = xuat ? 'Xuất' : 'Nhập';
  $('tonBienDong').textContent = sl ? soDau(bienDong) : '—';
  $('tonBienDong').className = sl ? (xuat ? 'am' : 'duong') : '';
  $('tonSauPhieu').textContent = sl && sau != null ? so(sau) : '—';
  $('tonSauPhieu').className = vuot ? 'am' : '';
  $('nhanGiu').hidden = $('tonGiu').hidden = !giu;
  $('tonGiu').textContent = soDau(-giu);
  const vuotViTri = veViTri(xuat, sl);
  const sai = vuot || vuotGiu || vuotViTri;
  // giữ chỗ khi phiếu xuất hợp lệ; còn đang tải tồn thì để nguyên chỗ đang giữ
  const sap = gon($('f_ten_sap').value);
  if (tonHienTai != null || !sap)
    dongBoGiu(xuat && sl > 0 && sap && !sai ? JSON.stringify([sap, gon($('f_batch').value), gon($('f_vi_tri').value), sl]) : '');
  $('canhBao').textContent = vuot ? 'Âm kho: số xuất lớn hơn tồn hiện tại, không lưu được.'
    : vuotGiu ? `Người khác đang giữ ${so(giu)}; chỉ còn khả dụng ${so(Math.max(khaDung, 0))}, không lưu được.`
    : vuotViTri || loiGiu;
  $('soTon').classList.toggle('vuot', !!(sai || loiGiu));
  $('luu').disabled = !!(sai || loiGiu) || tonHienTai == null;
  const ds = xuat ? giuKhac.map(r => `${tenTk(r.email) || 'Không rõ'} ${so(r.so_luong)}${r.vi_tri ? ' (' + r.vi_tri + ')' : ''}`) : [];
  $('ttGiu').textContent = [
    giuCho && khoaMuon && giuCho.khoa === khoaMuon ? `Đã giữ chỗ ${so(sl)} đến ${giuCho.het.toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })}.` : '',
    ds.length ? 'Người khác đang giữ: ' + ds.join(', ') + '.' : '',
  ].filter(Boolean).join(' ');
  $('traGiu').hidden = !laAdmin || !ds.length;
}

// ---------- giữ chỗ: phiếu XUẤT đang soạn giữ số lượng 5 phút (gia hạn mỗi phút) để người khác không xuất chồng ----------
// Database quyết định (giu_cho_xuat + trigger chống âm kho); ở đây chỉ gửi yêu cầu và hiện kết quả.
let giuKhac = [];   // chỗ người khác đang giữ của mã đang chọn [{ email, vi_tri, so_luong }]
let giuCho = null;  // chỗ mình đang giữ { khoa, het }
let khoaMuon = '';  // chỗ cần giữ theo phiếu đang soạn: JSON [sap, batch, vi_tri, sl]; '' = không cần
let loiGiu = '';    // câu máy chủ từ chối giữ chỗ
let henGiu = null, hangGiu = Promise.resolve(); // gõ xong 0,5 giây mới gửi; các lần gửi chạy lần lượt
const giuTai = vt => giuKhac.filter(r => vt == null || (r.vi_tri || '').toLowerCase() === vt.toLowerCase())
  .reduce((s, r) => s + Number(r.so_luong), 0); // vt null = mọi vị trí
function dongBoGiu(khoa) {
  if (khoa === khoaMuon) return;
  khoaMuon = khoa; loiGiu = '';
  clearTimeout(henGiu);
  henGiu = setTimeout(guiGiu, 500);
}
function guiGiu() {
  clearTimeout(henGiu); henGiu = null;
  const khoa = khoaMuon;
  return hangGiu = hangGiu.then(async () => {
    if (khoa !== khoaMuon) return; // đã đổi tiếp; lần gửi sau lo
    if (!khoa) { if (giuCho) { giuCho = null; await goi(sb.rpc('bo_giu_cho')); } return; }
    const [p_ten_sap, p_batch, p_vi_tri, p_so_luong] = JSON.parse(khoa);
    const { data, error } = await goi(sb.rpc('giu_cho_xuat', { p_ten_sap, p_batch, p_vi_tri, p_so_luong }));
    if (!error) giuCho = { khoa, het: new Date(data) }; // lỗi thì máy chủ vẫn giữ chỗ cũ (nếu có)
    if (khoa !== khoaMuon) return;
    loiGiu = error ? error.message : '';
    if (error) capNhatTon(); else xemTruoc(); // bị từ chối: tải lại tồn + chỗ người khác giữ để hiện rõ ai giữ
  });
}
async function boGiuCho() { // khi đăng xuất (đóng trang thì chỗ tự hết hạn sau 5 phút)
  clearTimeout(henGiu); henGiu = null; khoaMuon = '';
  await hangGiu;
  if (giuCho) { giuCho = null; await goi(sb.rpc('bo_giu_cho')); }
}
$('traGiu').onclick = async () => { // admin trả chỗ người khác giữ quá lâu (database kiểm tra quyền admin)
  if (!confirm('Trả hết các chỗ người khác đang giữ của mã này? Ai vẫn đang soạn phiếu sẽ tự giữ lại nếu còn đủ hàng.')) return;
  const { data, error } = await goi(sb.rpc('tra_giu_cho', { p_ten_sap: gon($('f_ten_sap').value), p_batch: gon($('f_batch').value) }));
  if (error) return bao($('baoPhieu'), error.message);
  bao($('baoPhieu'), `Đã trả ${data} chỗ đang giữ.`, true);
  capNhatTon();
};
let lanThaoTac = Date.now(); // phiếu bỏ đó 30 phút thì thôi gia hạn: chỗ giữ tự hết sau 5 phút, gõ lại thì giữ lại
['input', 'click'].forEach(ev => $('phieu').addEventListener(ev, () => { lanThaoTac = Date.now(); }));
setInterval(async () => { // gia hạn chỗ đang giữ và xem lại chỗ người khác giữ; tab bị ẩn thì thôi
  if (document.hidden || $('app').hidden || Date.now() - lanThaoTac > 30 * 60000) return;
  if (khoaMuon && !henGiu) guiGiu();
  const sap = gon($('f_ten_sap').value), batch = gon($('f_batch').value);
  if (tabMo !== 'phieu' || !sap || tonHienTai == null) return;
  const { data, error } = await goi(sb.from('giu_cho').select('nguoi_id,email,vi_tri,so_luong').eq('ten_sap', sap).eq('batch', batch));
  if (error || sap !== gon($('f_ten_sap').value) || batch !== gon($('f_batch').value)) return;
  giuKhac = data.filter(r => r.nguoi_id !== toiId);
  xemTruoc();
}, 60000);
['f_ten_sap', 'f_batch'].forEach(id => $(id).addEventListener('change', capNhatTon));
['f_so_luong', 'f_vi_tri'].forEach(id => $(id).addEventListener('input', xemTruoc));
document.querySelectorAll('input[name=loai_hinh]').forEach(r => r.addEventListener('change', () => { tuDienViTri(); xemTruoc(); }));

$('phieu').onsubmit = async e => {
  e.preventDefault();
  tatBao($('baoPhieu'));
  const v = id => gon($('f_' + id).value) || null;
  const dong = {
    ngay: $('f_ngay').value, loai_hinh: loaiHinh(), ten_sap: v('ten_sap'), batch: v('batch') || '',
    so_luong: Number($('f_so_luong').value), dvt: v('dvt'), nguon: $('f_nguon').value, vi_tri: v('vi_tri'),
    chung_loai: v('chung_loai'), nguoi_nhan: v('nguoi_nhan'), bo_phan: v('bo_phan'), nv_xuat_kho: v('nv_xuat_kho'), ghi_chu: v('ghi_chu'),
  };
  if (!(dong.so_luong > 0)) return bao($('baoPhieu'), 'Số lượng phải lớn hơn 0.');
  const moi = GOI_Y.filter(l => !$('moi_' + l).hidden && dong[l]).map(l => `${LOAI_DM[l]} "${dong[l]}"`);
  $('luu').disabled = true;
  if (henGiu) guiGiu(); // số vừa gõ chưa kịp giữ chỗ: giữ ngay rồi mới lưu
  await hangGiu;
  if (loiGiu) return xemTruoc();
  const { error } = await goi(sb.from('giao_dich').insert(dong));
  if (error) { bao($('baoPhieu'), error.message); $('luu').disabled = false; return capNhatTon(); }
  clearTimeout(henGiu); henGiu = null; giuCho = null; khoaMuon = ''; // lưu xong database đã trả chỗ đang giữ
  bao($('baoPhieu'), `Đã lưu phiếu ${dong.loai_hinh.toLowerCase()} ${so(dong.so_luong)} ${dong.dvt || ''} · ${dong.ten_sap}${dong.batch ? ' · ' + dong.batch : ''}.`
    + (moi.length ? ` Đã thêm vào danh mục: ${moi.join(', ')}.` : ''), true);
  GOI_Y.forEach(l => themGoiY(l, dong[l]));
  $('f_so_luong').value = ''; $('f_ghi_chu').value = '';
  await capNhatTon();
  taiTon(tonTrang);
  $('f_so_luong').focus();
};

// ---------- danh mục ----------
let loaiDm = 'ten_sap';
const dmMoi = moiNhat();
$('loaiDm').innerHTML = Object.entries(LOAI_DM).map(([k, t]) =>
  `<button type="button" data-loai="${k}" aria-pressed="${k === loaiDm}">${t}<b id="dmSo_${k}"></b></button>`).join('');
$('tenLoaiDm').textContent = LOAI_DM[loaiDm];
$('loaiDm').onclick = e => {
  const b = e.target.closest('button[data-loai]'); if (!b) return;
  loaiDm = b.dataset.loai;
  $('loaiDm').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b));
  $('tenLoaiDm').textContent = LOAI_DM[loaiDm];
  tatBao($('baoDm'));
  taiDm();
};
async function demDm() { // số mục từng loại, hiện trên nút
  await Promise.all(Object.keys(LOAI_DM).map(async k => {
    const { count, error } = await goi(sb.from('danh_muc').select('id', { count: 'exact', head: true }).eq('loai', k));
    $('dmSo_' + k).textContent = error || count == null ? '' : count.toLocaleString('vi-VN');
  }));
}
async function taiDm() {
  demDm();
  const conMoi = dmMoi();
  const tim = $('dmQ').value.trim();
  $('dmDem').textContent = 'Đang tải…'; dangTai('dmBody', true);
  // order theo id (duy nhất) để các lô không trùng/sót; id lớn = thêm sau, hiện trước
  const { data, error } = await taiHet((a, b) => {
    let q = sb.from('danh_muc').select('id,gia_tri,created_at').eq('loai', loaiDm).order('id', { ascending: false }).range(a, b);
    return tim ? q.ilike('gia_tri', like(tim)) : q;
  });
  if (!conMoi()) return;
  dangTai('dmBody', false);
  if (error) { $('dmDem').textContent = ''; $('dmBody').innerHTML = dongTrong(3, 'Lỗi tải danh mục: ' + esc(error.message)); return; }
  $('dmBody').innerHTML = data.map(r => `<tr data-id="${r.id}" data-v="${esc(r.gia_tri)}"><td class="ten">${esc(tenTk(r.gia_tri))}</td>
    <td>${new Date(r.created_at).toLocaleDateString('vi-VN')}</td>
    <td class="thao-tac"><button class="nut nho" data-act="sua" aria-label="Sửa ${esc(r.gia_tri)}">Sửa</button><button
      class="nut nho" data-act="xoa" aria-label="Xóa ${esc(r.gia_tri)}">Xóa</button></td></tr>`).join('')
    || dongTrong(3, tim ? 'Không có mục nào khớp.' : 'Danh mục này còn trống. Thêm mục đầu tiên ở ô phía trên.');
  $('dmDem').textContent = `${data.length.toLocaleString('vi-VN')} mục`;
}
let dmHen;
$('dmQ').oninput = () => { clearTimeout(dmHen); dmHen = setTimeout(taiDm, 300); };
const loiTrung = (error, v) => error?.code === '23505' ? `"${v}" đã có trong danh mục.` : 'Lỗi: ' + error.message;
$('themDm').onsubmit = async e => {
  e.preventDefault();
  const gia_tri = gon($('dmGiaTri').value);
  if (!gia_tri) return bao($('baoDm'), 'Nhập giá trị cần thêm.');
  $('dmThem').disabled = true;
  const { error } = await goi(sb.from('danh_muc').insert({ loai: loaiDm, gia_tri }));
  $('dmThem').disabled = false;
  if (error) return bao($('baoDm'), loiTrung(error, gia_tri));
  bao($('baoDm'), `Đã thêm "${gia_tri}" vào ${LOAI_DM[loaiDm]}.`, true);
  $('dmGiaTri').value = '';
  themGoiY(loaiDm, gia_tri);
  taiDm();
};
$('dmBody').onclick = async e => {
  const nut = e.target.closest('button[data-act]'); if (!nut) return;
  const tr = nut.closest('tr'), id = tr.dataset.id, cu = tr.dataset.v;
  if (nut.dataset.act === 'sua') {
    const moi = gon(prompt('Sửa giá trị danh mục:', cu));
    if (!moi || moi === cu) return;
    const { data, error } = await goi(sb.from('danh_muc').update({ gia_tri: moi }).eq('id', id).select('id'));
    if (error) return bao($('baoDm'), loiTrung(error, moi));
    // 0 dòng = người khác vừa xóa mục này
    bao($('baoDm'), data.length ? `Đã sửa "${cu}" thành "${moi}".` : `"${cu}" không còn trong danh mục.`, data.length > 0);
  } else {
    if (!confirm(`Xóa "${cu}" khỏi danh mục ${LOAI_DM[loaiDm]}?`)) return;
    const { data, error } = await goi(sb.from('danh_muc').delete().eq('id', id).select('id'));
    if (error) return bao($('baoDm'), 'Lỗi: ' + error.message);
    bao($('baoDm'), data.length ? `Đã xóa "${cu}".` : `"${cu}" đã bị xóa trước đó.`, true);
  }
  taiDm();
  if (GOI_Y.includes(loaiDm)) taiGoiY(); // sửa/xóa: tải lại gợi ý cho đúng
};

// ---------- người dùng (chỉ admin) ----------
const VAI_TRO = { admin: 'Admin', nhan_vien: 'Nhân viên' };
let toiId = null, xemNk = false, laAdmin = false; // id tài khoản đang đăng nhập; có phải người giữ nhật ký không
// chỉ để ẩn nút; database quyết định thật (public.duoc_dat_lai_mat_khau)
const duocDatLai = r => xemNk || r.vai_tro === 'nhan_vien' || r.id === toiId;
async function taiNd() {
  const { data, error } = await goi(sb.from('nguoi_dung').select('id,email,ho_ten,vai_tro,tao_luc').order('tao_luc', { ascending: false }));
  if (error) { $('ndDem').textContent = ''; $('ndBody').innerHTML = dongTrong(5, 'Lỗi tải người dùng: ' + esc(error.message)); return; }
  $('ndBody').innerHTML = data.map(r => `<tr><td>${esc(tenTk(r.email))}</td><td>${esc(r.ho_ten)}</td><td>${esc(VAI_TRO[r.vai_tro] || r.vai_tro)}</td>
    <td>${new Date(r.tao_luc).toLocaleDateString('vi-VN')}</td>
    <td class="thao-tac">${duocDatLai(r) ? `<button class="nut nho" data-id="${r.id}" data-email="${esc(r.email)}">Đặt lại mật khẩu</button>` : ''}</td></tr>`)
    .join('') || dongTrong(5, 'Chưa có người dùng.');
  $('ndDem').textContent = `${data.length.toLocaleString('vi-VN')} người dùng`;
}
async function napNguoiLoc() { // danh sách người cho bộ lọc nhật ký
  const { data } = await goi(sb.from('nguoi_dung').select('email').order('email'));
  $('nkNguoi').innerHTML = '<option value="">Tất cả</option>' + (data || []).map(r => `<option value="${esc(r.email)}">${esc(tenTk(r.email))}</option>`).join('');
}
async function loiHam(error) { // lỗi từ Edge Function: lấy câu "loi" nó trả về
  let loi = /fetch|network/i.test(error.message) ? LOI_MANG : error.message;
  try { loi = (await error.context.json()).loi || loi; } catch { /* không có thân JSON: giữ thông báo gốc */ }
  return loi;
}
$('ndBody').onclick = async e => {
  const nut = e.target.closest('button[data-id]'); if (!nut) return;
  const ten = tenTk(nut.dataset.email);
  const mk = prompt(`Mật khẩu mới cho ${ten} (ít nhất 8 ký tự):`);
  if (mk == null) return;
  if (mk.length < 8) return bao($('baoNd'), 'Mật khẩu cần ít nhất 8 ký tự. Bấm Đặt lại mật khẩu để nhập lại.');
  nut.disabled = true;
  const { error } = await sb.functions.invoke('tao-nguoi-dung', { body: { hanh_dong: 'dat_lai_mat_khau', id: nut.dataset.id, mat_khau: mk } });
  nut.disabled = false;
  if (error) return bao($('baoNd'), await loiHam(error));
  bao($('baoNd'), `Đã đặt lại mật khẩu cho ${ten}. Gửi mật khẩu mới cho người dùng.`, true);
};
$('taoNd').onsubmit = async e => {
  e.preventDefault();
  const ten = $('ndEmail').value.trim().toLowerCase();
  if (!ten.includes('@') && !/^[a-z0-9._-]{3,30}$/.test(ten))
    return bao($('baoNd'), 'Tên đăng nhập dài 3–30 ký tự, chỉ gồm chữ không dấu, số, dấu chấm, gạch dưới, gạch ngang (vd: kho1, nguyen.van.a).');
  const body = { email: thanhEmail(ten), mat_khau: $('ndMatKhau').value, ho_ten: gon($('ndHoTen').value), vai_tro: $('ndVaiTro').value };
  $('ndTao').disabled = true;
  const { data, error } = await sb.functions.invoke('tao-nguoi-dung', { body });
  $('ndTao').disabled = false;
  if (error) return bao($('baoNd'), await loiHam(error));
  bao($('baoNd'), `Đã tạo tài khoản ${tenTk(data.email)}. Gửi tên đăng nhập và mật khẩu này cho người dùng để đăng nhập.`, true);
  $('taoNd').reset();
  taiNd();
  napNguoiLoc();
};

// ---------- nhật ký thao tác (chỉ admin) ----------
const TEN_TT = {
  'giao_dich:INSERT': 'Lưu phiếu', 'giao_dich:DELETE': 'Hủy phiếu', 'giao_dich:UPDATE': 'Sửa phiếu',
  'danh_muc:INSERT': 'Thêm danh mục', 'danh_muc:UPDATE': 'Sửa danh mục', 'danh_muc:DELETE': 'Xóa danh mục',
  'nguoi_dung:INSERT': 'Tạo người dùng', 'nguoi_dung:UPDATE': 'Sửa người dùng', 'nguoi_dung:DELETE': 'Xóa người dùng',
  'nguoi_dung:DAT_LAI_MAT_KHAU': 'Đặt lại mật khẩu',
};
// thao tác khôi phục được -> câu giải thích khi hỏi xác nhận (khớp với public.khoi_phuc trong database)
const KHOI_PHUC = {
  'giao_dich:INSERT': 'hủy phiếu này (bỏ khỏi sổ, tồn tính lại)', 'giao_dich:DELETE': 'ghi lại phiếu này đúng như cũ',
  'danh_muc:INSERT': 'bỏ giá trị này khỏi danh mục', 'danh_muc:UPDATE': 'trả lại giá trị cũ', 'danh_muc:DELETE': 'thêm lại giá trị này vào danh mục',
};
function noiDungNk(r) {
  const d = r.moi || r.cu || {};
  if (r.bang === 'giao_dich') return [`${d.loai_hinh} ${so(d.so_luong)} ${d.dvt || ''}`.trim(), d.ten_sap + (d.batch ? ' / ' + d.batch : ''),
    d.vi_tri, d.nguon && tenKho(d.nguon)].filter(Boolean).join(' · ');
  if (r.bang === 'danh_muc') return `${LOAI_DM[d.loai] || (d.loai === 'loai_hinh' ? 'Loại hình' : d.loai)}: `
    + (r.hanh_dong === 'UPDATE' ? `"${r.cu.gia_tri}" → "${r.moi.gia_tri}"` : `"${d.gia_tri}"`);
  if (r.bang === 'nguoi_dung') return `${tenTk(d.email)} (${VAI_TRO[d.vai_tro] || d.vai_tro})`;
  return '';
}
let nkTrang = 0, nkDong = new Map();
const nkMoi = moiNhat();
const dauNgay = v => new Date(v + 'T00:00').toISOString(); // 0 giờ theo giờ máy (cột luc lưu giờ UTC)
async function taiNk(p) {
  nkTrang = Math.max(0, p);
  const conMoi = nkMoi();
  let q = sb.from('nhat_ky').select('*', { count: 'exact' }).order('luc', { ascending: false }).order('id', { ascending: false })
    .range(nkTrang * TRANG, nkTrang * TRANG + TRANG - 1);
  if ($('nkNguoi').value) q = q.eq('email', $('nkNguoi').value);
  if ($('nkLoai').value) q = q.eq('bang', $('nkLoai').value);
  if ($('nkTu').value) q = q.gte('luc', dauNgay($('nkTu').value));
  if ($('nkDen').value) { const d = new Date($('nkDen').value + 'T00:00'); d.setDate(d.getDate() + 1); q = q.lt('luc', d.toISOString()); }
  $('nkDem').textContent = 'Đang tải…'; dangTai('nkBody', true);
  const { data, count, error } = await goi(q);
  if (!conMoi()) return;
  dangTai('nkBody', false);
  if (error) { $('nkDem').textContent = ''; $('nkBody').innerHTML = dongTrong(5, 'Lỗi tải nhật ký: ' + esc(error.message)); return; }
  nkDong = new Map(data.map(r => [r.id, r]));
  $('nkBody').innerHTML = data.map(r => {
    const k = r.bang + ':' + r.hanh_dong;
    const kp = r.khoi_phuc_luc
      ? `<span class="mo">Đã khôi phục ${new Date(r.khoi_phuc_luc).toLocaleString('vi-VN')}${r.khoi_phuc_boi ? '<br>' + esc(tenTk(r.khoi_phuc_boi)) : ''}</span>`
      : KHOI_PHUC[k] ? `<button class="nut nho" data-id="${r.id}">Khôi phục</button>` : '';
    return `<tr><td>${new Date(r.luc).toLocaleString('vi-VN')}</td><td>${esc(tenTk(r.email) || 'Hệ thống')}</td><td>${esc(TEN_TT[k] || k)}</td>
      <td class="ten">${esc(noiDungNk(r))}</td><td class="thao-tac">${kp}</td></tr>`;
  }).join('') || dongTrong(5, 'Chưa có thao tác nào khớp bộ lọc.');
  const soTrang = Math.max(1, Math.ceil(count / TRANG));
  $('nkDem').textContent = `${count.toLocaleString('vi-VN')} thao tác · trang ${nkTrang + 1}/${soTrang}`;
  $('nkTruoc').disabled = nkTrang === 0;
  $('nkSau').disabled = nkTrang + 1 >= soTrang;
}
$('locNk').onsubmit = e => { e.preventDefault(); taiNk(0); };
['nkNguoi', 'nkLoai', 'nkTu', 'nkDen'].forEach(id => $(id).addEventListener('change', () => taiNk(0)));
$('nkTruoc').onclick = () => taiNk(nkTrang - 1);
$('nkSau').onclick = () => taiNk(nkTrang + 1);
$('nkBody').onclick = async e => {
  const nut = e.target.closest('button[data-id]'); if (!nut) return;
  const r = nkDong.get(Number(nut.dataset.id)); if (!r) return;
  if (!confirm(`Khôi phục: ${KHOI_PHUC[r.bang + ':' + r.hanh_dong]}?\n\n${noiDungNk(r)}`)) return;
  nut.disabled = true;
  const { data, error } = await goi(sb.rpc('khoi_phuc', { p_id: r.id }));
  if (error) {
    nut.disabled = false;
    return bao($('baoNk'), error.code === '23505' ? 'Không khôi phục được: giá trị này đã có lại trong danh mục.' : error.message);
  }
  bao($('baoNk'), data, true);
  taiNk(nkTrang);
  if (r.bang === 'giao_dich') taiTon(tonTrang); else taiGoiY();
};

khoiDong();
