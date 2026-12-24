/** 时间与地理计算工具（纯函数，无副作用） */

export function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

/** 分钟数 -> HH:mm */
export function fmtMin(min: number): string {
  const m = ((Math.round(min) % 1440) + 1440) % 1440;
  return pad2(Math.floor(m / 60)) + ':' + pad2(m % 60);
}

/** 分钟数 -> "1 小时 20 分" */
export function fmtDuration(min: number): string {
  const m = Math.max(0, Math.round(min));
  if (m < 60) {
    return m + ' 分钟';
  }
  const h = Math.floor(m / 60);
  const rest = m % 60;
  return rest === 0 ? h + ' 小时' : h + ' 小时 ' + rest + ' 分';
}

/** Date -> yyyy-MM-dd */
export function toISO(date: Date): string {
  return date.getFullYear() + '-' + pad2(date.getMonth() + 1) + '-' + pad2(date.getDate());
}

/** yyyy-MM-dd -> Date（本地零点） */
export function parseISO(dateISO: string): Date {
  const parts = dateISO.split('-');
  const y = Number(parts[0]);
  const m = Number(parts[1]);
  const d = Number(parts[2]);
  return new Date(y, m - 1, d, 0, 0, 0);
}

const WEEK_CN: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

/** 取某天的中文星期 */
export function weekdayCN(dateISO: string): string {
  return WEEK_CN[parseISO(dateISO).getDay()];
}

/** "12月26日 · 周六" */
export function dateDisplay(dateISO: string): string {
  const d = parseISO(dateISO);
  return (d.getMonth() + 1) + '月' + d.getDate() + '日 · ' + WEEK_CN[d.getDay()];
}

function makeISO(year: number, month: number, day: number): string {
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return '';
  }
  const d = new Date(year, month - 1, day, 0, 0, 0);
  if (d.getFullYear() !== year || d.getMonth() !== month - 1 || d.getDate() !== day) {
    return '';
  }
  return toISO(d);
}

/** 具体月日按「最近一个未来日期（含今天）」补全年份：已过则顺延到明年 */
function nearestFutureISO(base: Date, baseISO: string, month: number, day: number): string {
  let iso = makeISO(base.getFullYear(), month, day);
  if (iso.length === 0) {
    return '';
  }
  if (iso < baseISO) {
    iso = makeISO(base.getFullYear() + 1, month, day);
  }
  return iso;
}

/**
 * 抽取用户明确说出的具体日期（如「1月1日」「1月1」「2027-01-01」「元旦」），返回 yyyy-MM-dd；未提及返回空串。
 * 无年份时取最近一个未来日期（含今天），已过则顺延到明年。
 */
export function extractExplicitDateISO(text: string, baseISO: string): string {
  const base = parseISO(baseISO);
  let m = text.match(/(20\d{2})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?/);
  if (m !== null) {
    return makeISO(Number(m[1]), Number(m[2]), Number(m[3]));
  }
  m = text.match(/(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?/);
  if (m !== null) {
    return nearestFutureISO(base, baseISO, Number(m[1]), Number(m[2]));
  }
  if (/元旦|新年第一天/.test(text)) {
    return nearestFutureISO(base, baseISO, 1, 1);
  }
  return '';
}

/** 明确日期用于标题/轨迹的短标签，如「1月1日」 */
export function explicitDateLabel(dateISO: string): string {
  const d = parseISO(dateISO);
  return (d.getMonth() + 1) + '月' + d.getDate() + '日';
}

/**
 * 把口语相对日期（今天 / 明天 / 后天 / 周一~周日 / 下周六 / 周末 / 空）解析成具体日期。
 * 规则：无「下」时取最近一个未来日期（含今天）；有「下」时取下一个自然周对应星期；未提及默认最近的周六。
 */
export function resolveDateISO(label: string, baseISO: string): string {
  const base = parseISO(baseISO);
  const t = label.trim();
  if (/今天|今日/.test(t)) {
    return baseISO;
  }
  if (/大后天/.test(t)) {
    base.setDate(base.getDate() + 3);
    return toISO(base);
  }
  if (/后天/.test(t)) {
    base.setDate(base.getDate() + 2);
    return toISO(base);
  }
  if (/明天|明日/.test(t)) {
    base.setDate(base.getDate() + 1);
    return toISO(base);
  }
  if (/周末|礼拜末/.test(t) && !/(?:周|星期|礼拜)\s*[一二三四五六日天]/.test(t)) {
    const delta = /下/.test(t) ? (7 - base.getDay()) + 6 : (6 - base.getDay() + 7) % 7;
    const r = new Date(base.getTime());
    r.setDate(r.getDate() + delta);
    return toISO(r);
  }
  const dowPairs: [RegExp, number][] = [
    [/(?:周|星期|礼拜)\s*日/, 0], [/(?:周|星期|礼拜)\s*天/, 0],
    [/(?:周|星期|礼拜)\s*一/, 1], [/(?:周|星期|礼拜)\s*二/, 2],
    [/(?:周|星期|礼拜)\s*三/, 3], [/(?:周|星期|礼拜)\s*四/, 4],
    [/(?:周|星期|礼拜)\s*五/, 5], [/(?:周|星期|礼拜)\s*六/, 6]
  ];
  let targetDow = -1;
  for (const pair of dowPairs) {
    if (pair[0].test(t)) {
      targetDow = pair[1];
      break;
    }
  }
  if (targetDow < 0) {
    targetDow = 6; // 默认最近的下一个周六
  }
  const delta = /下/.test(t) ? (7 - base.getDay()) + targetDow : (targetDow - base.getDay() + 7) % 7;
  const result = new Date(base.getTime());
  result.setDate(result.getDate() + delta);
  return toISO(result);
}

/** 指定日期 + 分钟数 -> 毫秒时间戳 */
export function toTimestamp(dateISO: string, min: number): number {
  const d = parseISO(dateISO);
  d.setMinutes(d.getMinutes() + Math.round(min));
  return d.getTime();
}

/** 球面距离（公里） */
export function haversineKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const rad = Math.PI / 180;
  const dLat = (lat2 - lat1) * rad;
  const dLng = (lng2 - lng1) * rad;
  const a = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLng / 2) * Math.sin(dLng / 2);
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

/** 距离格式化：<1km 用米 */
export function fmtDistance(km: number): string {
  if (km < 1) {
    return Math.round(km * 1000) + ' 米';
  }
  return km.toFixed(1) + ' 公里';
}
