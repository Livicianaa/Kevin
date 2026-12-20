const crypto = require('crypto');

const RISK_KOKLERI = [
  'gonder',
  'sil',
  'ode',
  'satin al',
  'kapat',
  'cikis',
  'onayla',
  'yayinla',
  'paylas',
  'send',
  'delete',
  'remove',
  'pay',
  'buy',
  'purchase',
  'checkout',
  'close',
  'quit',
  'logout',
  'sign out',
  'post',
  'publish',
  'submit',
  'confirm',
];

const RISKLI_ARACLAR = new Set([
  'click',
  'perform_action',
  'press_key',
  'type_text',
  'set_value',
]);

function normalizeText(str) {
  return String(str || '')
    .replace(/([a-zçğıöşü])([A-ZÇĞİÖŞÜ])/g, '$1 $2')
    .replace(/[İIı]/g, 'i')
    .replace(/[Ğğ]/g, 'g')
    .replace(/[Üü]/g, 'u')
    .replace(/[Şş]/g, 's')
    .replace(/[Öö]/g, 'o')
    .replace(/[Çç]/g, 'c')
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function escapeRegExp(s) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function kokVarMi(text, kokler = RISK_KOKLERI) {
  const norm = normalizeText(text);
  if (!norm) return false;
  for (const kok of kokler) {
    const k = normalizeText(kok);
    if (!k) continue;
    const re = new RegExp(`(?:^|[^a-z0-9])${escapeRegExp(k)}`);
    if (re.test(norm)) return true;
  }
  return false;
}

function parseToolCall(call) {
  if (!call || typeof call !== 'object') return { name: '', args: {} };
  const fn = call.function && typeof call.function === 'object' ? call.function : call;
  const name = String(fn.name || call.name || '');
  const rawArgs = fn.arguments !== undefined ? fn.arguments : (call.arguments !== undefined ? call.arguments : call.args);
  let args = {};
  if (typeof rawArgs === 'string') {
    try {
      const parsed = JSON.parse(rawArgs || '{}');
      if (parsed && typeof parsed === 'object') args = parsed;
    } catch {}
  } else if (rawArgs && typeof rawArgs === 'object') {
    args = rawArgs;
  }
  return { name, args };
}

function collectStrings(value, out) {
  if (value === null || value === undefined) return;
  if (typeof value === 'string') {
    if (value.trim()) out.push(value);
    return;
  }
  if (Array.isArray(value)) {
    for (const item of value) collectStrings(item, out);
    return;
  }
  if (typeof value === 'object') {
    for (const v of Object.values(value)) collectStrings(v, out);
  }
}

function isEnterKey(key) {
  const k = normalizeText(key);
  if (!k) return false;
  if (/\bshift\b/.test(k)) return false;
  return /(?:^|\+|\s)(?:enter|return|kp enter|ret)$/.test(k);
}

function isCoordinateOnlyClick(name, args) {
  if (name !== 'click') return false;
  const hasCoord = typeof args.x === 'number' || typeof args.y === 'number';
  if (!hasCoord) return false;
  const hasSemantic = Boolean(
    args.name || args.text || args.role || args.window_title || args.app_id || args.wm_class ||
    (args.element_index !== undefined && args.element_index !== null),
  );
  return !hasSemantic;
}

function resolveTargetElement(call, args, ctx) {
  const parts = [];
  if (call && call.target) collectStrings(call.target, parts);
  if (call && call.element) collectStrings(call.element, parts);
  if (ctx && ctx.targetElement) collectStrings(ctx.targetElement, parts);
  const idx = args.element_index;
  if (ctx && ctx.elements && idx !== undefined && idx !== null && ctx.elements[idx]) {
    collectStrings(ctx.elements[idx], parts);
  }
  return parts;
}

function riskliMi(call, lastUserMessage = '', ctx = {}) {
  const { name, args } = parseToolCall(call);
  if (!RISKLI_ARACLAR.has(name)) return false;

  const texts = [];
  collectStrings(args, texts);
  texts.push(...resolveTargetElement(call, args, ctx));

  for (const t of texts) {
    if (kokVarMi(t)) return true;
  }

  const prevTool = (ctx && ctx.prevTool) || (call && call.prevTool) || '';
  if (name === 'press_key' && prevTool === 'type_text' && isEnterKey(args.key || args.keys || '')) {
    return true;
  }

  if (isCoordinateOnlyClick(name, args) && kokVarMi(lastUserMessage)) {
    return true;
  }

  return false;
}

function parseElementsFromAppState(content) {
  const elements = {};
  let appTitle = '';
  const texts = [];
  if (typeof content === 'string') {
    texts.push(content);
  } else if (Array.isArray(content)) {
    for (const item of content) {
      if (item && item.type === 'text' && typeof item.text === 'string') texts.push(item.text);
    }
  }
  const full = texts.join('\n');
  if (!full) return { elements, appTitle };

  try {
    const parsed = JSON.parse(full);
    const walk = (node) => {
      if (!node || typeof node !== 'object') return;
      if (Array.isArray(node)) {
        for (const item of node) walk(item);
        return;
      }
      if (!appTitle && typeof node.title === 'string' && node.title.trim()) appTitle = node.title.trim();
      if (!appTitle && typeof node.app_name === 'string' && node.app_name.trim()) appTitle = node.app_name.trim();
      const idx = node.element_index ?? node.index;
      if (typeof idx === 'number') {
        const label = [node.name, node.text, node.label, node.title].filter((x) => typeof x === 'string' && x.trim()).join(' ').trim();
        if (label) elements[idx] = label;
      }
      for (const v of Object.values(node)) walk(v);
    };
    walk(parsed);
  } catch {
    for (const line of full.split('\n')) {
      const m = line.match(/^\s*\[(\d+)\]\s*(.+)$/);
      if (m) elements[Number(m[1])] = m[2].trim();
      if (!appTitle) {
        const tm = line.match(/^(?:window|title|app)\s*[:=]\s*(.+)$/i);
        if (tm) appTitle = tm[1].trim();
      }
    }
  }
  return { elements, appTitle };
}

function clip(str, maxLen) {
  const s = String(str || '').replace(/\s+/g, ' ').trim();
  if (s.length <= maxLen) return s;
  return `${s.slice(0, maxLen - 3).trim()}...`;
}

function cleanAppName(raw) {
  const s = String(raw || '').trim();
  if (!s) return '';
  const parts = s.split(/\s+[-—|]\s+/);
  const pick = parts.length > 1 ? parts[parts.length - 1] : parts[0];
  return clip(pick.replace(/\.desktop$/i, ''), 28);
}

function trDative(word) {
  const s = String(word || '').trim();
  if (!s) return '';
  const lower = s.toLocaleLowerCase('tr');
  const lastChar = lower[lower.length - 1];
  const vowels = 'aeıioöuü';
  const endsVowel = vowels.includes(lastChar);
  let lastVowel = 'a';
  for (let i = lower.length - 1; i >= 0; i--) {
    if (vowels.includes(lower[i])) {
      lastVowel = lower[i];
      break;
    }
  }
  const back = 'aıou'.includes(lastVowel);
  const suffix = (endsVowel ? 'y' : '') + (back ? 'a' : 'e');
  return `${s}'${suffix}`;
}

function eylemOzeti(call, lastUserMessage = '', ctx = {}, langCode = 'tr') {
  const { name, args } = parseToolCall(call);
  const prevTool = (ctx && ctx.prevTool) || (call && call.prevTool) || '';
  const prevArgs = (ctx && ctx.prevArgs) || {};
  const isTr = langCode === 'tr';

  const appRaw = args.title || args.window_title || args.app_id || args.wm_class ||
    prevArgs.title || prevArgs.window_title || prevArgs.app_id || prevArgs.wm_class ||
    (ctx && ctx.lastAppTitle) || '';
  const app = cleanAppName(appRaw);

  const resolvedEl = resolveTargetElement(call, args, ctx).join(' ').trim();
  const label = clip(args.name || args.text || resolvedEl || args.element_identifier || '', 44);

  if (name === 'press_key' && prevTool === 'type_text' && isEnterKey(args.key || args.keys || '')) {
    const typed = clip(prevArgs.text || '', 44);
    let baslik;
    if (isTr) {
      const target = app ? `${trDative(app)} gönder` : 'Gönder';
      baslik = typed ? `${target}: '${typed}'` : target;
    } else {
      const target = app ? `Send to ${app}` : 'Send';
      baslik = typed ? `${target}: '${typed}'` : target;
    }
    const detay = isTr ? 'Enter ile gönderilecek' : 'Will submit with Enter';
    return { baslik: clip(baslik, 76), detay };
  }

  if (name === 'click') {
    const what = label || (isCoordinateOnlyClick(name, args) ? clip(lastUserMessage, 44) : '');
    const prefix = app ? `${app} · ` : '';
    const baslik = isTr
      ? `${prefix}${what ? `Tıkla: '${what}'` : 'Riskli tıklama'}`
      : `${prefix}${what ? `Click: '${what}'` : 'Risky click'}`;
    const detay = appRaw && appRaw !== app ? clip(appRaw, 64) : 'click';
    return { baslik: clip(baslik, 76), detay };
  }

  if (name === 'perform_action') {
    const act = clip(args.action || '', 24);
    const prefix = app ? `${app} · ` : '';
    const baslik = isTr
      ? `${prefix}${label ? `Eylem: '${label}'` : 'Riskli eylem'}`
      : `${prefix}${label ? `Action: '${label}'` : 'Risky action'}`;
    const detay = act ? `perform_action · ${act}` : 'perform_action';
    return { baslik: clip(baslik, 76), detay };
  }

  if (name === 'press_key') {
    const k = clip(args.key || args.keys || '', 32);
    const prefix = app ? `${app} · ` : '';
    const baslik = isTr ? `${prefix}Tuş: ${k}` : `${prefix}Key: ${k}`;
    return { baslik: clip(baslik, 76), detay: 'press_key' };
  }

  if (name === 'type_text') {
    const typed = clip(args.text || '', 44);
    const prefix = app ? `${app} · ` : '';
    const baslik = isTr ? `${prefix}Yaz: '${typed}'` : `${prefix}Type: '${typed}'`;
    return { baslik: clip(baslik, 76), detay: 'type_text' };
  }

  if (name === 'set_value') {
    const val = clip(args.value || '', 40);
    const prefix = app ? `${app} · ` : '';
    const baslik = isTr
      ? `${prefix}${label ? `Değer yaz: '${label}'` : 'Değer yaz'}`
      : `${prefix}${label ? `Set value: '${label}'` : 'Set value'}`;
    return { baslik: clip(baslik, 76), detay: val ? `'${val}'` : 'set_value' };
  }

  return {
    baslik: clip(isTr ? `Onay: ${name}` : `Confirm: ${name}`, 76),
    detay: clip(label || app, 64),
  };
}

function createOnayKapisi({ send, isConnected, timeoutMs = 20000 }) {
  const pending = new Map();

  function iste({ baslik, detay }) {
    if (isConnected && !isConnected()) {
      return Promise.resolve({ onay: false, reason: 'no_body' });
    }
    const id = crypto.randomUUID();
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        pending.delete(id);
        resolve({ onay: false, reason: 'timeout' });
      }, timeoutMs);
      pending.set(id, { resolve, timer });
      send({
        type: 'onay_iste',
        id,
        baslik: String(baslik || ''),
        detay: String(detay || ''),
        sure: Math.max(1, Math.round(timeoutMs / 1000)),
      });
    });
  }

  function cevapla(msg) {
    if (!msg || typeof msg.id !== 'string') return false;
    const entry = pending.get(msg.id);
    if (!entry) return false;
    clearTimeout(entry.timer);
    pending.delete(msg.id);
    const approved = msg.onay === true;
    entry.resolve({ onay: approved, reason: approved ? 'approved' : 'cancelled' });
    return true;
  }

  function hepsiniIptalEt(reason = 'disconnected') {
    for (const [id, entry] of pending) {
      clearTimeout(entry.timer);
      pending.delete(id);
      entry.resolve({ onay: false, reason });
    }
  }

  return {
    iste,
    cevapla,
    hepsiniIptalEt,
    pendingSize: () => pending.size,
  };
}

module.exports = {
  RISK_KOKLERI,
  RISKLI_ARACLAR,
  normalizeText,
  kokVarMi,
  parseElementsFromAppState,
  riskliMi,
  eylemOzeti,
  createOnayKapisi,
};
