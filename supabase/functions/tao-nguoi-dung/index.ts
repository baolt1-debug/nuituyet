// Tạo tài khoản / đặt lại mật khẩu. Chỉ admin gọi được (kiểm tra bằng bảng nguoi_dung).
// Cần secret key nên phải chạy ở Edge Function, không chạy trên trình duyệt.
// Web gọi: sb.functions.invoke('tao-nguoi-dung', { body: { email, mat_khau, ho_ten, vai_tro } })            -> tạo tài khoản
//          sb.functions.invoke('tao-nguoi-dung', { body: { hanh_dong: 'dat_lai_mat_khau', id, mat_khau } }) -> đặt lại mật khẩu
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const tra = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
// khóa mới (JSON theo tên, lấy 'default'); dự án chưa có khóa mới thì dùng khóa cũ
const khoa = (moi: string, cu: string) => {
  try {
    const v = JSON.parse(Deno.env.get(moi) ?? '{}').default;
    if (v) return v as string;
  } catch { /* dùng khóa cũ */ }
  return Deno.env.get(cu) ?? '';
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return tra({ loi: 'Chỉ nhận POST.' }, 405);

  const url = Deno.env.get('SUPABASE_URL')!;
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  // client mang phiên của người gọi: RLS và nhật ký ghi đúng admin đang thao tác
  const nguoiGoi = createClient(url, khoa('SUPABASE_PUBLISHABLE_KEYS', 'SUPABASE_ANON_KEY'), {
    global: { headers: { Authorization: `Bearer ${jwt}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: u, error: eU } = await nguoiGoi.auth.getUser(jwt);
  if (eU || !u?.user) return tra({ loi: 'Phiên đăng nhập đã hết hạn. Tải lại trang và đăng nhập lại.' }, 401);
  const { data: hs } = await nguoiGoi.from('nguoi_dung').select('vai_tro').eq('id', u.user.id).maybeSingle();
  if (hs?.vai_tro !== 'admin') return tra({ loi: 'Chỉ admin mới được quản lý tài khoản.' }, 403);

  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return tra({ loi: 'Dữ liệu gửi lên không hợp lệ.' }, 400); }
  const matKhau = String(b.mat_khau ?? '');
  if (matKhau.length < 8) return tra({ loi: 'Mật khẩu cần ít nhất 8 ký tự.' }, 400);
  const quanTri = createClient(url, khoa('SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  if (b.hanh_dong === 'dat_lai_mat_khau') {
    const id = String(b.id ?? '');
    // ai được đặt lại cho ai do database quyết định (public.duoc_dat_lai_mat_khau, file 13)
    const { data: duoc } = await nguoiGoi.rpc('duoc_dat_lai_mat_khau', { p_id: id });
    if (duoc !== true) return tra({ loi: 'Bạn không được đặt lại mật khẩu cho tài khoản này (admin chỉ đặt lại cho nhân viên và cho chính mình).' }, 403);
    const { data: nd } = await nguoiGoi.from('nguoi_dung').select('email,vai_tro').eq('id', id).maybeSingle();
    const { error: eDat } = await quanTri.auth.admin.updateUserById(id, { password: matKhau });
    if (eDat) return tra({ loi: 'Không đặt lại được mật khẩu: ' + eDat.message }, 400);
    // trigger nhật ký không thấy thay đổi trong auth.users nên ghi tay (không lưu mật khẩu)
    const { error: eNk } = await quanTri.from('nhat_ky').insert({ nguoi_id: u.user.id, email: u.user.email, bang: 'nguoi_dung',
      hanh_dong: 'DAT_LAI_MAT_KHAU', ban_ghi_id: id, moi: nd });
    if (eNk) console.error('Không ghi được nhật ký đặt lại mật khẩu:', eNk.message);
    return tra({ email: nd?.email });
  }

  const email = String(b.email ?? '').trim().toLowerCase();
  const hoTen = String(b.ho_ten ?? '').replace(/\s+/g, ' ').trim();
  const vaiTro = b.vai_tro === 'admin' ? 'admin' : 'nhan_vien';
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return tra({ loi: 'Tên đăng nhập hoặc email không hợp lệ.' }, 400);
  const { data: tao, error: eTao } = await quanTri.auth.admin.createUser({ email, password: matKhau, email_confirm: true });
  if (eTao || !tao?.user) {
    const trung = eTao?.code === 'email_exists' || /already/i.test(eTao?.message ?? '');
    return tra({ loi: trung ? 'Tên đăng nhập/email này đã có tài khoản.' : 'Không tạo được tài khoản: ' + (eTao?.message ?? '') }, 400);
  }
  const { error: eHs } = await nguoiGoi.from('nguoi_dung').insert({ id: tao.user.id, email, ho_ten: hoTen || null, vai_tro: vaiTro });
  if (eHs) {
    await quanTri.auth.admin.deleteUser(tao.user.id); // không để lại tài khoản thiếu hồ sơ
    return tra({ loi: 'Không lưu được hồ sơ người dùng: ' + eHs.message }, 500);
  }
  return tra({ id: tao.user.id, email, vai_tro: vaiTro });
});
