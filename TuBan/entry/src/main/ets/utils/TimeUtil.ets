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

/**
 * 把口语日期（今天 / 明天 / 周六 / 周日 / 空）解析成具体日期。
 * 规则：相对今天取最近一个未来日期（含今天）。
 */
export function resolveDateISO(label: string, baseISO: string): string {
  const base = parseISO(baseISO);
  if (label === '明天') {
    base.setDate(base.getDate() + 1);
    return toISO(base);
  }
  if (label === '今天') {
    return baseISO;
  }
  let targetDow = -1;
  if (label.indexOf('六') >= 0) {
    targetDow = 6;
  } else if (label.indexOf('日') >= 0 || label.indexOf('天') >= 0) {
    targetDow = 0;
  }
  if (targetDow < 0) {
    // 默认最近的下一个周六
    targetDow = 6;
  }
  let delta = (targetDow - base.getDay() + 7) % 7;
  if (delta === 0 && label.indexOf('下') >= 0) {
    delta = 7;
  }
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
