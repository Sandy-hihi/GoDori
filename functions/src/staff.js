'use strict';
// 247차: 직원 개인 아이디 — 직원 명단 하나로 업무 분배(누가 했는지)와 재고 앱 로그인을 같이 씀
//
//   공개 명단  stores/{매장}/settings/staff = { members: [{ key, name, id|null, active }], names: [쓰는 직원 이름], updatedAt }
//              names는 예전 앱(매장용 패드 업무 완료)이 읽는 칸 — 쓰는 직원(active) 이름만
//              ★서버만 씀(firestore.rules에서 앱 쓰기를 막음) — 비밀번호 해시와 어긋나지 않게
//   비밀번호  stores/{매장}/private/account.staffAccounts = { [아이디]: { key, name, hash, active } } — 서버만 읽고 씀
//
//   POST /api/staff/save  (관리자 웹·재고 앱 사장님만 — 매장용 패드(방 0)는 안 됨)
//     { action: 'add',    name, id?, password? }   직원 추가 (아이디는 나중에 줘도 됨)
//     { action: 'rename', key, name }
//     { action: 'active', key, active }             그만둔 직원 = false → 로그인 막힘, 지난 기록 이름은 그대로
//     { action: 'shifts', key, shifts: [타임 ID...] } 311차: 직원의 근무 타임(업무 분배 taskShifts 문서 ID) 정하기 — 재고 앱 [내 업무]가 읽음
//     { action: 'login',  key, id, password }       아이디 만들기·바꾸기·비밀번호 초기화
//     { action: 'remove', key }                     명단에서 빼기 (아이디도 같이 없어짐)
//     { action: 'sync' }                            예전 이름 명단을 그대로 옮기기만 (앱이 key를 받으려고)
//     → { ok, members }
//   예전 명단(names만 있던 237차 알바 이름)은 처음 저장할 때 그대로 members로 옮김

const crypto = require('crypto');

const STAFF_ID_RE = /^[a-z0-9_]{3,20}$/;
const RESERVED_STAFF_IDS = ['master', 'partner', 'admin', 'owner', 'staff', 'manager'];
const MAX_STAFF = 40;
const MAX_SHIFTS_PER_STAFF = 20; // 311차: 업무 분배 타임은 매장당 20개까지
const SHIFT_ID_RE = /^[A-Za-z0-9_-]{1,40}$/; // Firestore 자동 ID 모양

const cleanName = (v) => (typeof v === 'string' ? v.trim().replace(/\s+/g, ' ').slice(0, 20) : '');
const newKey = () => crypto.randomBytes(6).toString('hex');

// 311차: 직원의 근무 타임 ID 목록 — 모양이 틀린 건 버리고 중복은 한 번만
function cleanShifts(v) {
  const out = [];
  for (const s of Array.isArray(v) ? v : []) {
    if (typeof s === 'string' && SHIFT_ID_RE.test(s) && !out.includes(s)) out.push(s);
    if (out.length >= MAX_SHIFTS_PER_STAFF) break;
  }
  return out;
}
// 요청으로 받은 목록 검사 — 저장된 걸 읽을 땐 cleanShifts, 새로 받을 땐 틀린 게 있으면 거절
function checkShifts(raw, httpError) {
  if (!Array.isArray(raw)) throw httpError(400, 'BAD_SHIFTS', '근무 타임 목록이 올바르지 않아요.');
  if (raw.length > MAX_SHIFTS_PER_STAFF) throw httpError(400, 'BAD_SHIFTS', `근무 타임은 ${MAX_SHIFTS_PER_STAFF}개까지예요.`);
  if (raw.some((s) => typeof s !== 'string' || !SHIFT_ID_RE.test(s))) throw httpError(400, 'BAD_SHIFTS', '근무 타임 목록이 올바르지 않아요.');
  return cleanShifts(raw);
}

// 저장된 명단 → [{ key, name, id, active }]
function membersOf(doc) {
  const d = doc || {};
  if (Array.isArray(d.members)) {
    return d.members
      .filter((m) => m && typeof m.key === 'string' && cleanName(m.name))
      .map((m) => ({
        key: m.key,
        name: cleanName(m.name),
        id: typeof m.id === 'string' && STAFF_ID_RE.test(m.id) ? m.id : null,
        active: m.active !== false,
        shifts: cleanShifts(m.shifts),
      }));
  }
  const names = Array.isArray(d.names) ? d.names : [];
  const seen = new Set();
  const out = [];
  for (const n of names) {
    const name = cleanName(n);
    if (!name || seen.has(name)) continue;
    seen.add(name);
    out.push({ key: newKey(), name, id: null, active: true, shifts: [] });
  }
  return out;
}

function checkStaffId(raw, httpError) {
  const id = typeof raw === 'string' ? raw.trim().toLowerCase() : '';
  if (!STAFF_ID_RE.test(id)) {
    throw httpError(400, 'BAD_STAFF_ID', '아이디는 영어 소문자·숫자·_ 로 3~20자예요. (예: minsu)');
  }
  if (RESERVED_STAFF_IDS.includes(id)) throw httpError(400, 'BAD_STAFF_ID', `'${id}'는 쓸 수 없는 아이디예요.`);
  return id;
}

function checkStaffPassword(raw, httpError) {
  const v = String(raw == null ? '' : raw).trim();
  if (v.length < 4 || v.length > 50) throw httpError(400, 'INVALID_PASSWORD', '비밀번호는 4~50자로 정해 주세요.');
  return v;
}

// 관리자 웹(admin-web.*)·재고 앱 사장님(stock-owner.*)만 — 매장용 패드는 PIN을 아는 직원도 쓰니까 막음
function canManageStaff(user) {
  const uid = String((user && user.uid) || '');
  return user && user.admin === true && (uid.startsWith('admin-web.') || uid.startsWith('stock-owner.'));
}

async function saveStaff({ stores, user, body, httpError, hashSecret, revokeStaff = async () => {} }) {
  if (!canManageStaff(user)) throw httpError(403, 'FORBIDDEN', '직원 명단은 관리자 웹이나 사장님 재고 앱에서만 바꿀 수 있어요.');
  const storeId = user.store;
  const b = body || {};
  const [doc, account] = await Promise.all([stores.getStaffDoc(storeId), stores.getAccount(storeId)]);
  const members = membersOf(doc);
  const oldAccounts = (account && account.staffAccounts && typeof account.staffAccounts === 'object') ? account.staffAccounts : {};
  const hashes = new Map(); // 아이디 → 해시 (그대로 두는 것)
  for (const [id, a] of Object.entries(oldAccounts)) if (a && typeof a.hash === 'string') hashes.set(id, a.hash);
  const revoke = new Set();
  const find = () => {
    const m = members.find((x) => x.key === b.key);
    if (!m) throw httpError(404, 'NO_STAFF', '명단에 없는 직원이에요. 화면을 새로 고쳐 주세요.');
    return m;
  };
  const nameFree = (name, except) => {
    if (members.some((x) => x !== except && x.name === name)) throw httpError(409, 'SAME_NAME', '이미 있는 이름이에요. (기록에서 헷갈리지 않게 이름은 서로 달라야 해요)');
  };
  const idFree = (id, except) => {
    if (members.some((x) => x !== except && x.id === id)) throw httpError(409, 'SAME_ID', '이미 다른 직원이 쓰는 아이디예요.');
  };

  switch (b.action) {
    case 'add': {
      const name = cleanName(b.name);
      if (!name) throw httpError(400, 'NO_NAME', '이름을 써 주세요.');
      if (members.length >= MAX_STAFF) throw httpError(400, 'TOO_MANY', `직원은 ${MAX_STAFF}명까지예요.`);
      nameFree(name, null);
      const m = { key: newKey(), name, id: null, active: true, shifts: b.shifts == null ? [] : checkShifts(b.shifts, httpError) };
      if (b.id != null && String(b.id).trim() !== '') {
        const id = checkStaffId(b.id, httpError);
        idFree(id, null);
        hashes.set(id, hashSecret(checkStaffPassword(b.password, httpError)));
        m.id = id;
      }
      members.push(m);
      break;
    }
    case 'rename': {
      const m = find();
      const name = cleanName(b.name);
      if (!name) throw httpError(400, 'NO_NAME', '이름을 써 주세요.');
      nameFree(name, m);
      m.name = name;
      break;
    }
    case 'active': {
      const m = find();
      m.active = b.active === true;
      if (!m.active && m.id) revoke.add(m.id);
      break;
    }
    case 'shifts': {
      const m = find();
      m.shifts = checkShifts(b.shifts, httpError);
      break;
    }
    case 'login': {
      const m = find();
      const id = checkStaffId(b.id, httpError);
      idFree(id, m);
      const password = checkStaffPassword(b.password, httpError);
      if (m.id) revoke.add(m.id); // 아이디를 바꾸거나 비밀번호를 초기화하면 쓰던 휴대폰은 다시 로그인
      if (m.id && m.id !== id) hashes.delete(m.id);
      m.id = id;
      hashes.set(id, hashSecret(password));
      break;
    }
    case 'remove': {
      const m = find();
      if (m.id) {
        revoke.add(m.id);
        hashes.delete(m.id);
      }
      members.splice(members.indexOf(m), 1);
      break;
    }
    case 'sync': // 예전 이름 명단을 그대로 서버 명단으로 옮기기만 (key 받기)
      break;
    default:
      throw httpError(400, 'BAD_ACTION', '알 수 없는 요청이에요.');
  }

  const accounts = {};
  for (const m of members) {
    if (m.id && hashes.has(m.id)) accounts[m.id] = { key: m.key, name: m.name, hash: hashes.get(m.id), active: m.active };
    else m.id = null;
  }
  await stores.saveStaff(storeId, {
    members,
    names: members.filter((m) => m.active).map((m) => m.name),
  }, accounts);
  if (revoke.size) {
    await Promise.resolve(revokeStaff(storeId, [...revoke]))
      .catch((e) => console.warn('[직원] 로그인 끊기 실패', storeId, e && e.message));
  }
  console.log(`[직원 명단] ${storeId} ${b.action} (${members.length}명)`);
  return { ok: true, members };
}

module.exports = { STAFF_ID_RE, RESERVED_STAFF_IDS, MAX_STAFF, MAX_SHIFTS_PER_STAFF, membersOf, saveStaff, canManageStaff, checkStaffPassword };
