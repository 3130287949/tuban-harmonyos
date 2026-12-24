import {
  DestinationInfo,
  DisruptionType,
  Feasibility,
  Plan,
  PlanStop,
  Poi,
  PoiType,
  PoiZone,
  ReplanOption,
  TransportMode,
  TripConstraints
} from '../model/Models';
import { getDestination, getPoi, getPoisByDestination } from '../data/PoiData';
import { fmtMin, haversineKm } from '../utils/TimeUtil';
import { returnPhrase, validCoord } from './PlaceUtil';

/** 核心区内两点平均转场时间（分钟） */
const INTERNAL_TRANSIT = 6;
/** 取车 / 驶离停车场的缓冲（分钟） */
const RETURN_BUFFER = 10;
/** 午餐锚点：11:40 开始 */
const LUNCH_ANCHOR = 700;
/** 上午最后一站必须在 11:30（690）前结束 */
const MORNING_DEADLINE = 690;
/** 午餐最晚 13:50 必须结束 */
const LUNCH_DEADLINE = 830;
/** 一次行程最多站点数（含午餐） */
const MAX_STOPS = 4;

export interface BuildResult {
  plan: Plan | null;
  feasibility: Feasibility;
}

/** 单程公里数：出发地 / 返程地有定位坐标时按直线距离 × 1.3 估算，否则用目的地默认里程 */
export function legKm(c: TripConstraints, d: DestinationInfo, isReturn: boolean): number {
  const lat = isReturn ? c.returnLat : c.originLat;
  const lng = isReturn ? c.returnLng : c.originLng;
  if (typeof lat === 'number' && typeof lng === 'number' && validCoord(lat, lng)) {
    return Math.max(1, Math.round(haversineKm(lat, lng, d.centerLat, d.centerLng) * 1.3));
  }
  return d.driveKm;
}

/** 单程耗时（分钟）：有定位坐标时按距离估算（自驾均速 42 km/h，公交 22 km/h + 候车），否则用目的地默认值 */
export function legMinutes(c: TripConstraints, d: DestinationInfo, isReturn: boolean): number {
  const lat = isReturn ? c.returnLat : c.originLat;
  const lng = isReturn ? c.returnLng : c.originLng;
  if (typeof lat === 'number' && typeof lng === 'number' && validCoord(lat, lng)) {
    const km = haversineKm(lat, lng, d.centerLat, d.centerLng) * 1.3;
    if (c.transport === TransportMode.TRANSIT) {
      return Math.max(12, Math.round(km / 22 * 60 + 8));
    }
    return Math.max(5, Math.round(km / 42 * 60 + 3));
  }
  return c.transport === TransportMode.TRANSIT ? d.transitMin : d.driveMin;
}

/** 去程交通耗时（单程，分钟） */
export function travelMinutes(c: TripConstraints, d: DestinationInfo): number {
  return legMinutes(c, d, false);
}

/** 返程交通耗时（单程，分钟） */
export function returnTravelMinutes(c: TripConstraints, d: DestinationInfo): number {
  return legMinutes(c, d, true);
}

/** 往返交通人均成本（元）：自驾按 0.75 元/km 油费过路费、去返程分别计程后同车分摊；公共交通按票价 ×2 */
export function travelCostPerPerson(c: TripConstraints, d: DestinationInfo): number {
  if (c.transport === TransportMode.TRANSIT) {
    return d.transitFare * 2;
  }
  const people = Math.max(1, c.people);
  const totalKm = legKm(c, d, false) + legKm(c, d, true);
  return Math.round((totalKm * 0.75) / people);
}

/** 两个点位之间的转场估算（分钟） */
export function estimateTransit(from: PoiZone, to: PoiZone): number {
  if (from === PoiZone.CORE && to === PoiZone.CORE) {
    return INTERNAL_TRANSIT;
  }
  if (from === PoiZone.CORE && to === PoiZone.NEARBY) {
    return 20;
  }
  if (from === PoiZone.NEARBY && to === PoiZone.CORE) {
    return 22;
  }
  return 14;
}

/** 转场距离估算（公里，仅用于展示） */
function estimateTransitKm(from: PoiZone, to: PoiZone): number {
  if (from === PoiZone.CORE && to === PoiZone.CORE) {
    return 1.2;
  }
  return 8.5;
}

/** 可选午餐点（严格尊重忌口，优先有停车位，按评分排序） */
function lunchCandidates(pois: Poi[], c: TripConstraints): Poi[] {
  const noSpicy = c.dietary.indexOf('不辣') >= 0;
  let list = pois.filter((p: Poi) => p.type === PoiType.FOOD && (!noSpicy || !p.spicy));
  if (c.needParking) {
    const parked = list.filter((p: Poi) => p.parking);
    if (parked.length > 0) {
      list = parked;
    }
  }
  if (c.preferences.indexOf('省钱优先') >= 0) {
    list.sort((a: Poi, b: Poi) => (a.costPerPerson - b.costPerPerson) || (b.rating - a.rating));
  } else if (c.preferences.indexOf('室内优先') >= 0) {
    list.sort((a: Poi, b: Poi) => ((a.indoor ? 1 : 0) - (b.indoor ? 1 : 0)) || (b.rating - a.rating));
  } else {
    list.sort((a: Poi, b: Poi) => (b.rating - a.rating) || (a.costPerPerson - b.costPerPerson));
  }
  return list;
}

/** 约束可行性检查：给出冲突项与最小放宽建议，不输出不可执行行程 */
export function checkFeasibility(c: TripConstraints, dest: DestinationInfo): Feasibility {
  const conflicts: string[] = [];
  const suggestions: string[] = [];
  const outMin = travelMinutes(c, dest);
  const retMin = returnTravelMinutes(c, dest);
  const travelCost = travelCostPerPerson(c, dest);
  const pois = getPoisByDestination(c.destinationId);
  const foods = lunchCandidates(pois, c);
  const minLunchCost = foods.length > 0 ? foods[0].costPerPerson : 0;
  const windowMin = c.endMin - c.startMin;

  // 最短可执行时长 = 去程 + 一顿午餐 + 返程 + 驶离缓冲
  const minRequired = outMin + retMin + RETURN_BUFFER + 50;
  if (windowMin < minRequired) {
    conflicts.push('时间窗仅 ' + windowMin + ' 分钟，不足以完成「往返 ' + (outMin + retMin) + ' 分钟 + 一顿午餐」');
    const suggestedEnd = c.startMin + minRequired + 30;
    suggestions.push('把返程时间放宽到 ' + fmtMin(suggestedEnd) + ' 之后（至少预留 ' + minRequired + ' 分钟）');
  }

  const minBudget = travelCost + minLunchCost;
  if (c.budgetPerPerson < minBudget) {
    conflicts.push('人均预算 ¥' + c.budgetPerPerson + ' 低于最低开销 ¥' + minBudget +
      '（往返交通 ¥' + travelCost + ' + 午餐 ¥' + minLunchCost + '）');
    suggestions.push('把人均预算提高到 ¥' + (minBudget + 30) + ' 以上，或改乘公共交通');
  }

  if (foods.length === 0) {
    conflicts.push('没有符合忌口（' + (c.dietary.length > 0 ? c.dietary.join('、') : '无') + '）的午餐点');
    suggestions.push('放宽忌口限制，或自备午餐');
  }

  const ok = conflicts.length === 0;
  return { ok: ok, conflicts: conflicts, suggestions: suggestions };
}

/** 构造一个时间轴站点 */
function makeStop(poi: Poi, transitMin: number, transitKm: number, transitFrom: string,
  startMin: number, c: TripConstraints): PlanStop {
  const stop = new PlanStop();
  stop.id = 'stop_' + poi.id + '_' + startMin;
  stop.poiId = poi.id;
  stop.name = poi.name;
  stop.type = poi.type;
  stop.zone = poi.zone;
  stop.transitMin = transitMin;
  stop.transitKm = transitKm;
  stop.transitFrom = transitFrom;
  stop.startMin = startMin;
  stop.endMin = startMin + poi.durationMin;
  stop.durationMin = poi.durationMin;
  stop.costPerPerson = poi.costPerPerson;
  stop.indoor = poi.indoor;
  stop.parking = poi.parking;
  stop.tags = poi.tags.slice();
  stop.lat = poi.lat;
  stop.lng = poi.lng;
  stop.replaced = false;
  stop.arrived = false;
  stop.tip = buildTip(poi, c);
  return stop;
}

/** 站点提示语：把约束落实成一句人话 */
function buildTip(poi: Poi, c: TripConstraints): string {
  if (poi.type === PoiType.FOOD) {
    if (c.dietary.indexOf('不辣') >= 0 && !poi.spicy) {
      return '已按忌口筛选：口味清淡不辣，适合同行者';
    }
    return '距上一站约 6 分钟路程，建议提前 10 分钟到店';
  }
  if (poi.queueRisk) {
    return '周末 11:00 后常排队 30–40 分钟，建议错峰或提前取号';
  }
  if (c.needParking && !poi.parking) {
    return '无专属车位，可停附近公共停车场（步行约 6 分钟）';
  }
  if (poi.indoor) {
    return '室内点位，雨天可照常进行';
  }
  return '建议停留 ' + poi.durationMin + ' 分钟 · ' + poi.tags.join(' / ');
}

interface PickResult {
  poi: Poi;
  startMin: number;
  transitMin: number;
  transitKm: number;
}

function prefEnabled(c: TripConstraints, name: string): boolean {
  return c.preferences.indexOf(name) >= 0;
}

function hasAnyTag(tags: string[], keyword: string): boolean {
  for (const t of tags) {
    if (t.indexOf(keyword) >= 0) {
      return true;
    }
  }
  return false;
}

function hasPhotoTag(tags: string[]): boolean {
  for (const t of tags) {
    if (/拍照|出片|日落|网红|古镇核心|美术馆/.test(t)) {
      return true;
    }
  }
  return false;
}

/** 站点是否与当前偏好明显冲突（调整方案时尝试把未到达的冲突站点换成更匹配的候选） */
function prefConflictStop(stop: PlanStop, c: TripConstraints): boolean {
  const poi = getPoi(stop.poiId);
  if (stop.type === PoiType.FOOD) {
    return c.dietary.indexOf('不辣') >= 0 && (poi !== undefined ? poi.spicy : false);
  }
  if (prefEnabled(c, '室内优先') && !stop.indoor) {
    return true;
  }
  if (prefEnabled(c, '少走路') && stop.zone === PoiZone.NEARBY) {
    return true;
  }
  if (prefEnabled(c, '少排队') && (poi !== undefined ? poi.queueRisk : false)) {
    return true;
  }
  if (prefEnabled(c, '亲子友好') && hasAnyTag(stop.tags, '徒步')) {
    return true;
  }
  return false;
}

function prefConflictPoi(p: Poi, c: TripConstraints): boolean {
  if (p.type === PoiType.FOOD) {
    return c.dietary.indexOf('不辣') >= 0 && p.spicy;
  }
  if (prefEnabled(c, '室内优先') && !p.indoor) {
    return true;
  }
  if (prefEnabled(c, '少走路') && p.zone === PoiZone.NEARBY) {
    return true;
  }
  if (prefEnabled(c, '少排队') && p.queueRisk) {
    return true;
  }
  if (prefEnabled(c, '亲子友好') && hasAnyTag(p.tags, '徒步')) {
    return true;
  }
  return false;
}

/** 评分：同类里优先高分、少排队、有车位、不走远路，并叠加同行偏好权重 */
function scorePoi(p: Poi, c: TripConstraints): number {
  let s = p.rating * 10;
  if (p.queueRisk) {
    s -= 5;
  }
  if (c.needParking && !p.parking) {
    s -= 4;
  }
  if (p.zone === PoiZone.NEARBY) {
    s -= 8;
  }
  if (p.type === PoiType.EXPERIENCE) {
    s += 2;
  }
  if (prefEnabled(c, '少走路')) {
    s += p.zone === PoiZone.CORE ? 6 : -16;
  }
  if (prefEnabled(c, '亲子友好')) {
    if (hasAnyTag(p.tags, '亲子')) {
      s += 20;
    } else if (p.type === PoiType.EXPERIENCE) {
      s += 4;
    }
    if (hasAnyTag(p.tags, '徒步')) {
      s -= 12;
    }
  }
  if (prefEnabled(c, '室内优先')) {
    s += p.indoor ? 16 : -8;
  }
  if (prefEnabled(c, '拍照出片') && hasPhotoTag(p.tags)) {
    s += 20;
  }
  if (prefEnabled(c, '少排队')) {
    s += p.queueRisk ? -18 : 5;
  }
  if (prefEnabled(c, '省钱优先')) {
    s -= p.costPerPerson * 0.5;
    if (p.costPerPerson === 0) {
      s += 8;
    }
  }
  if (prefEnabled(c, '慢节奏')) {
    if (p.type === PoiType.EXPERIENCE || p.durationMin >= 60) {
      s += 6;
    }
    if (p.zone === PoiZone.NEARBY) {
      s -= 8;
    }
  }
  return s;
}

/**
 * 在当前时间轴上挑选下一站。
 * t 为上一站结束时间（首站为出发时间），first 表示尚未安排任何站点。
 */
function pickActivity(pois: Poi[], chosen: string[], c: TripConstraints, dest: DestinationInfo,
  t: number, first: boolean, prevZone: PoiZone, deadlineEnd: number, spent: number, outMin: number): PickResult | null {
  let best: PickResult | null = null;
  let bestScore = -99999;
  for (const p of pois) {
    if (p.type === PoiType.FOOD) {
      continue;
    }
    if (chosen.indexOf(p.id) >= 0) {
      continue;
    }
    const transit = first ? outMin : estimateTransit(prevZone, p.zone);
    const arrive = first ? (c.startMin + transit) : (t + transit);
    let start = arrive;
    if (start < p.openMin) {
      start = p.openMin;
    }
    const end = start + p.durationMin;
    if (end > p.closeMin || end > deadlineEnd) {
      continue;
    }
    if (spent + p.costPerPerson > c.budgetPerPerson) {
      continue;
    }
    const s = scorePoi(p, c);
    if (s > bestScore) {
      bestScore = s;
      best = {
        poi: p,
        startMin: start,
        transitMin: transit,
        transitKm: first ? (c.transport === TransportMode.TRANSIT ? 0 : legKm(c, dest, false)) : estimateTransitKm(prevZone, p.zone)
      };
    }
  }
  return best;
}

/** 忌口提示：列出当前目的地被排除的偏辣餐馆（动态目的地没有则只给通用说明） */
function avoidedSpicyWarning(destinationId: string): string {
  const names: string[] = [];
  for (const p of getPoisByDestination(destinationId)) {
    if (p.type === PoiType.FOOD && p.spicy) {
      names.push(p.name);
    }
  }
  return names.length > 0
    ? '已避开偏辣餐馆（' + names.join('、') + ' 未进入候选）'
    : '已按忌口「不辣」筛选午餐，未安排偏辣餐馆';
}

/** 主流程：由约束生成可执行时间轴 */
export function buildPlan(c: TripConstraints): BuildResult {
  const dest = getDestination(c.destinationId);
  if (dest === undefined) {
    const f: Feasibility = {
      ok: false,
      conflicts: ['目的地「' + c.destinationName + '」不在离线 POI 知识库中'],
      suggestions: ['目前覆盖「青溪古镇」「白鹭湾艺术村」，换成其中之一即可规划']
    };
    return { plan: null, feasibility: f };
  }
  const feas = checkFeasibility(c, dest);
  if (!feas.ok) {
    return { plan: null, feasibility: feas };
  }

  const pois = getPoisByDestination(c.destinationId);
  const outMin = travelMinutes(c, dest);
  const retMin = returnTravelMinutes(c, dest);
  const outKm = legKm(c, dest, false);
  const retKm = legKm(c, dest, true);
  const originName = c.originName.length > 0 ? c.originName : dest.originName;
  const returnName = c.returnName.length > 0 ? c.returnName : '家';
  const travelCost = travelCostPerPerson(c, dest);
  const latestReturnStart = c.endMin - retMin - RETURN_BUFFER;
  const foods = lunchCandidates(pois, c);
  const lunch: Poi | undefined = foods.length > 0 ? foods[0] : undefined;
  const noSpicy = c.dietary.indexOf('不辣') >= 0;

  const chosen: string[] = [];
  const stops: PlanStop[] = [];
  let spent = travelCost;
  const warnings: string[] = [];

  // ---------- 上午：最多 1 站，须在 11:30 前结束 ----------
  if (lunch !== undefined) {
    const morning = pickActivity(pois, chosen, c, dest, c.startMin, true, PoiZone.CORE,
      MORNING_DEADLINE, spent, outMin);
    if (morning !== null) {
      stops.push(makeStop(morning.poi, morning.transitMin, morning.transitKm, originName,
        morning.startMin, c));
      chosen.push(morning.poi.id);
      spent += morning.poi.costPerPerson;
    }
  }

  // ---------- 午餐：锚定在 11:40 左右 ----------
  let lunchSkipped = lunch === undefined;
  if (lunch !== undefined) {
    const first = stops.length === 0;
    const prevZone = first ? PoiZone.CORE : stops[stops.length - 1].zone;
    const prevEnd = first ? c.startMin : stops[stops.length - 1].endMin;
    const transit = first ? outMin : estimateTransit(prevZone, lunch.zone);
    let lunchStart = Math.max(first ? c.startMin + transit : prevEnd + transit, LUNCH_ANCHOR);
    if (lunchStart < lunch.openMin) {
      lunchStart = lunch.openMin;
    }
    const lunchEnd = lunchStart + lunch.durationMin;
    if (lunchStart >= lunch.openMin && lunchEnd <= lunch.closeMin && lunchEnd <= LUNCH_DEADLINE &&
      lunchEnd <= latestReturnStart && spent + lunch.costPerPerson <= c.budgetPerPerson) {
      stops.push(makeStop(lunch, transit, first ? 0 : estimateTransitKm(prevZone, lunch.zone),
        first ? originName : stops[stops.length - 1].name, lunchStart, c));
      chosen.push(lunch.id);
      spent += lunch.costPerPerson;
    } else {
      lunchSkipped = true;
    }
  }
  if (lunchSkipped) {
    warnings.push('抵达时间偏晚，已跳过正餐安排，建议出发前先用餐或自备干粮');
  }

  // ---------- 下午：贪心填充剩余时间窗与预算 ----------
  while (stops.length < MAX_STOPS) {
    const first = stops.length === 0;
    const prevZone = first ? PoiZone.CORE : stops[stops.length - 1].zone;
    const prevEnd = first ? c.startMin : stops[stops.length - 1].endMin;
    const next = pickActivity(pois, chosen, c, dest, prevEnd, first, prevZone,
      latestReturnStart, spent, outMin);
    if (next === null) {
      break;
    }
    stops.push(makeStop(next.poi, next.transitMin, next.transitKm,
      first ? originName : stops[stops.length - 1].name, next.startMin, c));
    chosen.push(next.poi.id);
    spent += next.poi.costPerPerson;
  }

  if (stops.length === 0) {
    const f: Feasibility = {
      ok: false,
      conflicts: ['在当前时间窗与预算内没有可安排的站点'],
      suggestions: ['放宽返程时间或提高人均预算后再试']
    };
    return { plan: null, feasibility: f };
  }

  // ---------- 收尾与约束校验 ----------
  if (noSpicy) {
    warnings.push(avoidedSpicyWarning(c.destinationId));
  }
  if (c.needParking) {
    const noParkingStops = stops.filter((s: PlanStop) => !s.parking && s.type !== PoiType.FOOD);
    if (noParkingStops.length > 0) {
      warnings.push(noParkingStops.map((s: PlanStop) => s.name).join('、') +
        ' 无专属车位，可停附近公共停车场（步行约 6 分钟）');
    }
  }
  if (c.budgetPerPerson - spent < 20) {
    warnings.push('预算余量不足 ¥20，建议预留应急开销或减少一站');
  }
  if (stops.length < 3) {
    warnings.push('时间窗较紧，仅安排了 ' + stops.length + ' 站，可放宽返程时间获得更完整的体验');
  }

  const plan = new Plan();
  plan.id = 'plan_' + c.dateISO + '_' + Date.now().toString();
  plan.title = c.destinationName + ' · ' + c.dateLabel + '行程';
  plan.destinationName = c.destinationName;
  plan.destinationId = c.destinationId;
  plan.dateISO = c.dateISO;
  plan.dateLabel = c.dateLabel;
  plan.originName = originName;
  plan.returnName = returnName;
  plan.startMin = c.startMin;
  plan.endMin = c.endMin;
  plan.outboundMin = outMin;
  plan.outboundKm = outKm;
  plan.returnMin = retMin;
  plan.returnKm = retKm;
  plan.stopList = stops;
  plan.travelCostPerPerson = travelCost;
  plan.totalCostPerPerson = spent;
  plan.budgetPerPerson = c.budgetPerPerson;
  plan.people = c.people;
  plan.dietary = c.dietary.slice();
  plan.preferences = c.preferences.slice();
  plan.transport = c.transport;
  plan.warnings = warnings;
  plan.suggestions = [];
  plan.generatedBy = 'offline';
  plan.revision = 1;

  retimeTail(plan, retMin);
  plan.summary = offlineSummary(c, plan);
  const result: Feasibility = { ok: true, conflicts: [], suggestions: [] };
  return { plan: plan, feasibility: result };
}

/** 根据最后一站回填返程时间 */
function retimeTail(plan: Plan, outMin: number): void {
  const last = plan.stopList[plan.stopList.length - 1];
  plan.returnStartMin = last.endMin + 5;
  plan.returnEndMin = plan.returnStartMin + outMin + RETURN_BUFFER;
}

/** 本地生成的行程解读（LLM 不可用时的兜底文案） */
export function offlineSummary(c: TripConstraints, plan: Plan): string {
  const names = plan.stopList.map((s: PlanStop) => s.name).join(' → ');
  const dietary = c.dietary.length > 0 ? '已按忌口筛选（' + c.dietary.join('、') + '）' :
    '未指定忌口';
  const parking = c.needParking ? '停车位已逐站核对' : '未要求停车位';
  const pref = c.preferences.length > 0 ? '，已兼顾偏好（' + c.preferences.join('、') + '）' : '';
  return fmtMin(plan.startMin) + ' 从' + plan.originName + '出发，' + plan.stopList.length + ' 站串联：' +
    names + '；人均约 ¥' + plan.totalCostPerPerson + '（预算 ¥' + plan.budgetPerPerson + '），' +
    dietary + '，' + parking + pref + '，' + fmtMin(plan.returnEndMin) + returnPhrase(plan.returnName, false) + '。';
}

/** 给定行程与异常，找到受影响的站点下标 */
function locateAffected(plan: Plan, trigger: DisruptionType): number {
  const list = plan.stopList;
  if (trigger === DisruptionType.RAIN) {
    for (let i = 0; i < list.length; i++) {
      if (list[i].type !== PoiType.FOOD && !list[i].indoor) {
        return i;
      }
    }
  }
  if (trigger === DisruptionType.CROWD) {
    // 优先找有排队风险的景点，其次任意非餐饮站点
    for (let i = 0; i < list.length; i++) {
      if (list[i].type !== PoiType.FOOD) {
        const poi = getPoi(list[i].poiId);
        if (poi !== undefined && poi.queueRisk) {
          return i;
        }
      }
    }
  }
  for (let i = 0; i < list.length; i++) {
    if (list[i].type !== PoiType.FOOD) {
      return i;
    }
  }
  return 0;
}

interface RebuildResult {
  plan: Plan;
  dropped: number;
  keptCount: number;
}

/**
 * 以 candidate 替换 index 处的站点，并从该点起重新推算后续时间轴；
 * 若后续站点超时则自动舍去（dropped 记录舍去数量）。
 */
function replaceAndRetime(plan: Plan, c: TripConstraints, dest: DestinationInfo, index: number,
  candidate: Poi | null, replaceMode: boolean): RebuildResult {
  const outMin = travelMinutes(c, dest);
  const retMin = returnTravelMinutes(c, dest);
  const outKm = legKm(c, dest, false);
  const latestReturnStart = c.endMin - retMin - RETURN_BUFFER;
  const newStops: PlanStop[] = [];
  const originList = plan.stopList;

  for (let i = 0; i < index; i++) {
    newStops.push(PlanStop.from(originList[i]));
  }

  if (replaceMode && candidate !== null) {
    const first = newStops.length === 0;
    const prevZone = first ? PoiZone.CORE : newStops[newStops.length - 1].zone;
    const prevEnd = first ? c.startMin : newStops[newStops.length - 1].endMin;
    const transit = first ? outMin : estimateTransit(prevZone, candidate.zone);
    let start = first ? c.startMin + outMin : prevEnd + transit;
    if (start < candidate.openMin) {
      start = candidate.openMin;
    }
    const stop = makeStop(candidate, transit,
      first ? (c.transport === TransportMode.TRANSIT ? 0 : outKm) : estimateTransitKm(prevZone, candidate.zone),
      first ? plan.originName : newStops[newStops.length - 1].name, start, c);
    stop.replaced = true;
    newStops.push(stop);
  }

  let dropped = 0;
  // 被影响的这一站（index）无论替换还是跳过都不再保留，从它的下一站开始重排
  for (let i = index + 1; i < originList.length; i++) {
    const prev = newStops[newStops.length - 1];
    const src = originList[i];
    const first = newStops.length === 0;
    const transit = first ? outMin : estimateTransit(prev.zone, src.zone);
    const start = first ? c.startMin + outMin : prev.endMin + transit;
    const end = start + src.durationMin;
    if (end > latestReturnStart) {
      dropped++;
      continue;
    }
    const stop = PlanStop.from(src);
    stop.transitMin = transit;
    stop.transitKm = first ? (c.transport === TransportMode.TRANSIT ? 0 : outKm) : estimateTransitKm(prev.zone, src.zone);
    stop.transitFrom = first ? plan.originName : prev.name;
    stop.startMin = start;
    stop.endMin = end;
    stop.tip = buildTipByStop(stop, c);
    newStops.push(stop);
  }

  const newPlan = Plan.from(plan);
  newPlan.revision = plan.revision + 1;
  newPlan.stopList = newStops;
  newPlan.totalCostPerPerson = newPlan.travelCostPerPerson +
    newStops.reduce((sum: number, s: PlanStop) => sum + s.costPerPerson, 0);
  newPlan.calendarSynced = false;
  newPlan.calendarEventIds = [];
  newPlan.reminderSet = false;
  newPlan.active = false;
  newPlan.activeIndex = 0;
  retimeTail(newPlan, retMin);
  return { plan: newPlan, dropped: dropped, keptCount: newStops.length };
}

function buildTipByStop(stop: PlanStop, c: TripConstraints): string {
  if (stop.type === PoiType.FOOD) {
    return c.dietary.indexOf('不辣') >= 0 ? '已按忌口筛选：口味清淡不辣，适合同行者' : '午餐已为你锁定座位时段';
  }
  if (c.needParking && !stop.parking) {
    return '无专属车位，可停附近公共停车场（步行约 6 分钟）';
  }
  return '建议停留 ' + stop.durationMin + ' 分钟 · ' + stop.tags.join(' / ');
}

/**
 * 异常重规划：返回 1–2 个不冲突的替代方案。
 * 原则：保留已完成的站点，只替换受影响的这一站并重排后续。
 */
export function buildReplanOptions(plan: Plan, c: TripConstraints, trigger: DisruptionType): ReplanOption[] {
  const dest = getDestination(c.destinationId);
  if (dest === undefined) {
    return [];
  }
  const pois = getPoisByDestination(c.destinationId);
  const outMin = travelMinutes(c, dest);
  const retMin = returnTravelMinutes(c, dest);
  const latestReturnStart = c.endMin - retMin - RETURN_BUFFER;
  const index = locateAffected(plan, trigger);
  const affected = plan.stopList[index];
  const noSpicy = c.dietary.indexOf('不辣') >= 0;
  const options: ReplanOption[] = [];

  // 候选：未被安排的同类 POI（雨天只取室内），并校验营业时间与预算
  const cands: Poi[] = [];
  const plannedIds = plan.stopList.map((s: PlanStop) => s.poiId);
  for (const p of pois) {
    if (plannedIds.indexOf(p.id) >= 0) {
      continue;
    }
    if (affected.type === PoiType.FOOD) {
      if (p.type !== PoiType.FOOD || (noSpicy && p.spicy)) {
        continue;
      }
    } else {
      if (p.type === PoiType.FOOD) {
        continue;
      }
      if (trigger === DisruptionType.RAIN && !p.indoor) {
        continue;
      }
    }
    if (plan.totalCostPerPerson - affected.costPerPerson + p.costPerPerson > c.budgetPerPerson) {
      continue;
    }
    const first = index === 0;
    const prevZone = first ? PoiZone.CORE : plan.stopList[index - 1].zone;
    const prevEnd = first ? c.startMin : plan.stopList[index - 1].endMin;
    const transit = first ? outMin : estimateTransit(prevZone, p.zone);
    let start = first ? c.startMin + outMin : prevEnd + transit;
    if (start < p.openMin) {
      start = p.openMin;
    }
    if (start + p.durationMin > p.closeMin || start + p.durationMin > latestReturnStart) {
      continue;
    }
    cands.push(p);
  }
  cands.sort((a: Poi, b: Poi) => scorePoi(b, c) - scorePoi(a, c));

  for (const cand of cands.slice(0, 2)) {
    const rebuilt = replaceAndRetime(plan, c, dest, index, cand, true);
    const np = rebuilt.plan;
    if (rebuilt.keptCount === 0) {
      continue;
    }
    np.summary = '已把「' + affected.name + '」换成「' + cand.name + '」：' + cand.tags.join(' / ') +
      '，停留 ' + cand.durationMin + ' 分钟' +
      (rebuilt.dropped > 0 ? '；为保证 ' + fmtMin(c.endMin) + ' 前返程，舍去了后面 ' + rebuilt.dropped + ' 站' : '') +
      '。人均变为 ¥' + np.totalCostPerPerson + '（预算 ¥' + np.budgetPerPerson + '）。';
    np.generatedBy = 'rule';
    np.summaryBy = 'local';

    const opt = new ReplanOption();
    opt.id = 'opt_' + cand.id + '_' + plan.revision;
    opt.trigger = trigger;
    opt.badge = trigger === DisruptionType.RAIN ? '室内避雨' :
      (trigger === DisruptionType.CROWD ? '同类替换' : '正常营业');
    opt.title = cand.name;
    opt.replacedName = affected.name;
    opt.plan = np;
    opt.reason = cand.desc + (rebuilt.dropped > 0 ? '（后续行程已自动压缩 ' + rebuilt.dropped + ' 站）' : '');
    opt.deltaCost = np.totalCostPerPerson - plan.totalCostPerPerson;
    opt.deltaMin = np.returnEndMin - plan.returnEndMin;
    options.push(opt);
  }

  // 保守方案：直接跳过这一站，把时间留给后面的行程或提前返程
  if (options.length < 2) {
    const skip = replaceAndRetime(plan, c, dest, index, null, false);
    if (skip.keptCount > 0) {
      const np = skip.plan;
      np.summary = '跳过「' + affected.name + '」，后续行程整体前移，' +
        fmtMin(np.returnEndMin) + returnPhrase(np.returnName, false) + '，人均 ¥' + np.totalCostPerPerson + '。';
      np.generatedBy = 'rule';
      np.summaryBy = 'local';
      const opt = new ReplanOption();
      opt.id = 'opt_skip_' + plan.revision;
      opt.trigger = trigger;
      opt.badge = '保守方案';
      opt.title = '跳过这一站';
      opt.replacedName = affected.name;
      opt.plan = np;
      opt.reason = '不替换新点位，直接放弃受影响的「' + affected.name + '」，后续站点前移、更早返程。';
      opt.deltaCost = np.totalCostPerPerson - plan.totalCostPerPerson;
      opt.deltaMin = np.returnEndMin - plan.returnEndMin;
      options.push(opt);
    }
  }

  // 仍不足 2 个方案：给出「提前返程」兜底
  if (options.length < 2) {
    const newPlan = Plan.from(plan);
    newPlan.revision = plan.revision + 1;
    const kept: PlanStop[] = [];
    for (let i = 0; i < index; i++) {
      kept.push(PlanStop.from(plan.stopList[i]));
    }
    newPlan.stopList = kept;
    newPlan.totalCostPerPerson = newPlan.travelCostPerPerson +
      kept.reduce((sum: number, s: PlanStop) => sum + s.costPerPerson, 0);
    newPlan.calendarSynced = false;
    newPlan.calendarEventIds = [];
    newPlan.reminderSet = false;
    newPlan.active = false;
    if (kept.length === 0) {
      newPlan.returnStartMin = c.startMin + outMin;
      newPlan.returnEndMin = newPlan.returnStartMin + retMin + RETURN_BUFFER;
    } else {
      retimeTail(newPlan, retMin);
    }
    newPlan.summary = '受影响的「' + affected.name + '」暂无合适替代，建议结束游览提前返程，' +
      fmtMin(newPlan.returnEndMin) + returnPhrase(newPlan.returnName, false) + '。';
    newPlan.generatedBy = 'rule';
    newPlan.summaryBy = 'local';
    const opt = new ReplanOption();
    opt.id = 'opt_early_' + plan.revision;
    opt.trigger = trigger;
    opt.badge = '提前返程';
    opt.title = '提前返程';
    opt.replacedName = affected.name;
    opt.plan = newPlan;
    opt.reason = '保留已完成的 ' + kept.length + ' 站，取消剩余安排直接返程，最省心也最省预算。';
    opt.deltaCost = newPlan.totalCostPerPerson - plan.totalCostPerPerson;
    opt.deltaMin = newPlan.returnEndMin - plan.returnEndMin;
    options.push(opt);
  }

  return options;
}

/** 给重规划后的行程重算 Agent 解读（供 LLM 成功时覆盖使用） */
export function rebuildSummary(c: TripConstraints, plan: Plan): string {
  return offlineSummary(c, plan);
}


// ==================== 在原有方案上调整 / 现场校准 ====================

export interface PlanEditResult {
  plan: Plan | null;
  feasibility: Feasibility;
  keptCount: number;
  dropped: number;
  /** 按偏好就地替换的未到达站点数 */
  replaced: number;
}

/**
 * 在原有方案上按新约束就地调整（保持已选站点与顺序，不重新洗牌）：
 *  - 人数 / 预算 / 忌口 / 停车变化：保留原站点，重算人均交通与提示，超预算时从尾部舍去未到达站点；
 *  - 出发 / 返程时间变化：保留已到达站点，其余站点按新时间窗顺延或压缩，超时站点从尾部舍去。
 */
export function editPlanWithConstraints(plan: Plan, oldC: TripConstraints, newC: TripConstraints): PlanEditResult {
  const dest = getDestination(newC.destinationId);
  if (dest === undefined) {
    return {
      plan: null, keptCount: 0, dropped: 0, replaced: 0,
      feasibility: { ok: false, conflicts: ['目的地不在离线 POI 知识库中'], suggestions: ['返回首页重新生成行程'] }
    };
  }
  const feas = checkFeasibility(newC, dest);
  if (!feas.ok) {
    return { plan: null, feasibility: feas, keptCount: 0, dropped: 0, replaced: 0 };
  }
  const outMin = travelMinutes(newC, dest);
  const retMin = returnTravelMinutes(newC, dest);
  const outKm = legKm(newC, dest, false);
  const retKm = legKm(newC, dest, true);
  const travelCost = travelCostPerPerson(newC, dest);
  const latestReturnStart = newC.endMin - retMin - RETURN_BUFFER;
  const oldOutMin = travelMinutes(oldC, dest);
  const oldRetMin = returnTravelMinutes(oldC, dest);
  const timeChanged = newC.startMin !== oldC.startMin || newC.endMin !== oldC.endMin ||
    outMin !== oldOutMin || retMin !== oldRetMin;
  const prefsChanged = newC.preferences.join('|') !== oldC.preferences.join('|') ||
    (newC.dietary.indexOf('不辣') >= 0) !== (oldC.dietary.indexOf('不辣') >= 0);

  let prefix = 0;
  while (prefix < plan.stopList.length && plan.stopList[prefix].arrived) {
    prefix++;
  }

  const newStops: PlanStop[] = [];
  let dropped = 0;
  let replaced = 0;
  let forceRetime = false;
  let prev: PlanStop | null = null;
  for (let i = 0; i < plan.stopList.length; i++) {
    const src = plan.stopList[i];
    const stop = PlanStop.from(src);
    const poi = getPoi(src.poiId);
    const arrived = i < prefix;
    stop.arrived = arrived;

    let transit = src.transitMin;
    let transitKm = src.transitKm;
    let transitFrom = src.transitFrom;
    let start = src.startMin;
    let end = src.endMin;

    if ((timeChanged || forceRetime) && !arrived) {
      const first = prev === null;
      transit = first ? outMin : estimateTransit(prev!.zone, stop.zone);
      transitFrom = first ? newC.originName : prev!.name;
      transitKm = first ? (newC.transport === TransportMode.TRANSIT ? 0 : outKm) :
        estimateTransitKm(prev!.zone, stop.zone);
      const base = first ? newC.startMin : prev!.endMin;
      start = base + transit;
      if (poi !== undefined && start < poi.openMin) {
        start = poi.openMin;
      }
      end = start + stop.durationMin;
      const close = poi !== undefined ? poi.closeMin : 1440;
      if (end > close || end > latestReturnStart) {
        dropped++;
        continue;
      }
    }
    if (end > latestReturnStart && !arrived) {
      // 时间窗收紧时（即使出发时间未变）也要移除超出返程缓冲的站点
      dropped++;
      continue;
    }
    // 偏好变化：未到达且明显冲突的站点，在原位置换成同类型、更匹配偏好的未安排候选
    if (!arrived && prefsChanged && prefConflictStop(stop, newC)) {
      const pois = getPoisByDestination(newC.destinationId);
      const usedIds: string[] = [];
      for (const kept of newStops) {
        usedIds.push(kept.poiId);
      }
      for (let k = i + 1; k < plan.stopList.length; k++) {
        usedIds.push(plan.stopList[k].poiId);
      }
      const wantFood = stop.type === PoiType.FOOD;
      let bestCand: Poi | undefined = undefined;
      let bestScore = -99999;
      for (const cand of pois) {
        if (usedIds.indexOf(cand.id) >= 0) {
          continue;
        }
        if (wantFood !== (cand.type === PoiType.FOOD)) {
          continue;
        }
        if (prefConflictPoi(cand, newC)) {
          continue;
        }
        const cTransit = prev === null ? outMin : estimateTransit(prev.zone, cand.zone);
        let cStart = (prev === null ? newC.startMin : prev.endMin) + cTransit;
        if (cStart < cand.openMin) {
          cStart = cand.openMin;
        }
        const cEnd = cStart + cand.durationMin;
        if (cEnd > cand.closeMin || cEnd > latestReturnStart) {
          continue;
        }
        if (travelCost + sumStopCost(newStops) + cand.costPerPerson > newC.budgetPerPerson) {
          continue;
        }
        const sc = scorePoi(cand, newC);
        if (sc > bestScore) {
          bestScore = sc;
          bestCand = cand;
        }
      }
      if (bestCand !== undefined) {
        const cTransit = prev === null ? outMin : estimateTransit(prev.zone, bestCand.zone);
        let cStart = (prev === null ? newC.startMin : prev.endMin) + cTransit;
        if (cStart < bestCand.openMin) {
          cStart = bestCand.openMin;
        }
        const cKm = prev === null ? (newC.transport === TransportMode.TRANSIT ? 0 : outKm) :
          estimateTransitKm(prev.zone, bestCand.zone);
        const cFrom = prev === null ? newC.originName : prev.name;
        const replacement = makeStop(bestCand, cTransit, cKm, cFrom, cStart, newC);
        replacement.arrived = false;
        newStops.push(replacement);
        prev = replacement;
        replaced++;
        forceRetime = true;
        continue;
      }
    }
    stop.transitMin = transit;
    stop.transitKm = transitKm;
    stop.transitFrom = transitFrom;
    stop.startMin = start;
    stop.endMin = end;
    stop.tip = buildTipByStop(stop, newC);
    newStops.push(stop);
    prev = stop;
  }

  // 预算收紧：从尾部舍去未到达站点，保证人均不超预算
  let total = travelCost + sumStopCost(newStops);
  while (total > newC.budgetPerPerson && newStops.length > prefix) {
    const removed = newStops.pop();
    if (removed !== undefined) {
      total -= removed.costPerPerson;
      dropped++;
    }
  }
  if (newStops.length === 0) {
    return {
      plan: null, keptCount: 0, dropped: dropped, replaced: replaced,
      feasibility: {
        ok: false,
        conflicts: ['按新条件（人均预算 ¥' + newC.budgetPerPerson + '、' + fmtMin(newC.startMin) + '–' +
          fmtMin(newC.endMin) + '）保留原方案时没有可执行站点'],
        suggestions: ['提高人均预算、放宽返程时间，或返回首页重新生成行程']
      }
    };
  }
  total = travelCost + sumStopCost(newStops);

  const next = Plan.from(plan);
  next.stopList = newStops;
  next.startMin = newC.startMin;
  next.endMin = newC.endMin;
  next.budgetPerPerson = newC.budgetPerPerson;
  next.people = newC.people;
  next.dietary = newC.dietary.slice();
  next.preferences = newC.preferences.slice();
  next.transport = newC.transport;
  next.originName = newC.originName;
  next.returnName = newC.returnName;
  next.outboundMin = outMin;
  next.outboundKm = outKm;
  next.returnMin = retMin;
  next.returnKm = retKm;
  next.travelCostPerPerson = travelCost;
  next.totalCostPerPerson = total;
  next.revision = plan.revision + 1;
  next.generatedBy = 'rule';
  next.summaryBy = 'local';
  next.calendarSynced = false;
  next.calendarEventIds = [];
  next.reminderSet = false;
  next.activeIndex = plan.active ? Math.min(prefix, newStops.length) : plan.activeIndex;

  if (newStops.length > 0) {
    retimeTail(next, retMin);
  }
  const warnings: string[] = [];
  if (newC.dietary.indexOf('不辣') >= 0) {
    warnings.push(avoidedSpicyWarning(newC.destinationId));
  }
  if (newC.needParking) {
    const noParkingStops = newStops.filter((s: PlanStop) => !s.parking && s.type !== PoiType.FOOD);
    if (noParkingStops.length > 0) {
      warnings.push(noParkingStops.map((s: PlanStop) => s.name).join('、') +
        ' 无专属车位，可停附近公共停车场（步行约 6 分钟）');
    }
  }
  if (newC.budgetPerPerson - next.totalCostPerPerson < 20) {
    warnings.push('预算余量不足 ¥20，建议预留应急开销或减少一站');
  }
  if (newStops.length < 3) {
    warnings.push('当前安排仅 ' + newStops.length + ' 站，可放宽时间或预算获得更完整的体验');
  }
  if (dropped > 0) {
    warnings.push('按新条件调整后，为保证 ' + fmtMin(newC.endMin) + ' 前返程且不超预算，舍去 ' + dropped + ' 站');
  }
  const prefWarns = collectPrefWarnings(newC, newStops);
  for (const w of prefWarns) {
    warnings.push(w);
  }
  next.warnings = warnings;
  let suffix = '';
  if (dropped > 0) {
    suffix += '，按新条件舍去 ' + dropped + ' 站';
  }
  if (replaced > 0) {
    suffix += '，按偏好替换 ' + replaced + ' 站';
  }
  next.summary = offlineSummary(newC, next) + (suffix.length > 0 ? '（' + suffix.substring(1) + '）' : '');
  return {
    plan: next, feasibility: { ok: true, conflicts: [], suggestions: [] },
    keptCount: newStops.length, dropped: dropped, replaced: replaced
  };
}

/** 原方案调整后仍与偏好冲突的站点说明（已到达站点不替换，只提示） */
function collectPrefWarnings(c: TripConstraints, stops: PlanStop[]): string[] {
  const out: string[] = [];
  if (prefEnabled(c, '室内优先')) {
    const names: string[] = [];
    for (const s of stops) {
      if (s.type !== PoiType.FOOD && !s.indoor) {
        names.push(s.name);
      }
    }
    if (names.length > 0) {
      out.push('「室内优先」未完全满足：' + names.join('、') + ' 为户外点位（已到达站点保留，或暂无更合适的室内替代）');
    }
  }
  if (prefEnabled(c, '少走路')) {
    const names: string[] = [];
    for (const s of stops) {
      if (s.zone === PoiZone.NEARBY) {
        names.push(s.name);
      }
    }
    if (names.length > 0) {
      out.push('「少走路」未完全满足：' + names.join('、') + ' 位于核心区外，需额外车程与步行');
    }
  }
  if (prefEnabled(c, '少排队')) {
    const names: string[] = [];
    for (const s of stops) {
      const poi = getPoi(s.poiId);
      if (poi !== undefined && poi.queueRisk) {
        names.push(s.name);
      }
    }
    if (names.length > 0) {
      out.push('「少排队」未完全满足：' + names.join('、') + ' 周末易排队，建议错峰或提前取号');
    }
  }
  return out;
}

function sumStopCost(stops: PlanStop[]): number {
  let sum = 0;
  for (const s of stops) {
    sum += s.costPerPerson;
  }
  return sum;
}

export interface RecalibrateResult {
  plan: Plan | null;
  feasibility: Feasibility;
  keptCount: number;
  dropped: number;
  /** 返程到家时间变化（分钟，正数=更晚） */
  deltaMin: number;
  /** 下一站相对原计划的时间差（分钟，正数=晚到，负数=早到） */
  shiftMin: number;
  nextStopName: string;
  activeIndex: number;
}

/**
 * 现场校准：按当前时刻 / 定位重新推算未到达站点。
 * prefixCount 为已到达（或定位刚刚判定到达）的前缀站数；readyMin 为已到达下一站可开始的时间
 * （已包含从当前位置到下一站的接驳耗时）。保留已到达站点，后续按营业时间与返程时间窗重排，
 * 放不下的站点自动舍去。
 */
export function recalibrateFrom(plan: Plan, c: TripConstraints, prefixCount: number, readyMin: number,
  nowMin: number): RecalibrateResult {
  const dest = getDestination(c.destinationId);
  const outMin = dest !== undefined ? travelMinutes(c, dest) : plan.outboundMin;
  const retMin = dest !== undefined ? returnTravelMinutes(c, dest) : plan.returnMin;
  const travelCost = dest !== undefined ? travelCostPerPerson(c, dest) : plan.travelCostPerPerson;
  const latestReturnStart = c.endMin - retMin - RETURN_BUFFER;
  const totalStops = plan.stopList.length;
  const prefix = Math.min(totalStops, Math.max(0, prefixCount));

  const newStops: PlanStop[] = [];
  for (let i = 0; i < prefix; i++) {
    const copy = PlanStop.from(plan.stopList[i]);
    copy.arrived = true;
    newStops.push(copy);
  }

  let dropped = 0;
  let prev: PlanStop | null = newStops.length > 0 ? newStops[newStops.length - 1] : null;
  let firstRemaining = true;
  for (let i = prefix; i < totalStops; i++) {
    const src = plan.stopList[i];
    const poi = getPoi(src.poiId);
    let transit: number;
    let transitKm: number;
    let transitFrom: string;
    let arrive: number;
    if (firstRemaining) {
      transitFrom = prev !== null ? prev.name : plan.originName;
      arrive = readyMin;
      const actual = Math.max(0, Math.round(readyMin - nowMin));
      transit = actual > 0 ? actual : (i === 0 ? plan.outboundMin : src.transitMin);
      transitKm = i === 0 ? (c.transport === TransportMode.TRANSIT ? 0 : plan.outboundKm) : src.transitKm;
      firstRemaining = false;
    } else {
      transitFrom = prev !== null ? prev.name : plan.originName;
      transit = prev !== null ? estimateTransit(prev.zone, src.zone) : src.transitMin;
      transitKm = prev !== null ? estimateTransitKm(prev.zone, src.zone) : src.transitKm;
      arrive = prev !== null ? prev.endMin + transit : readyMin + transit;
    }
    let start = arrive;
    if (poi !== undefined && start < poi.openMin) {
      start = poi.openMin;
    }
    const end = start + src.durationMin;
    const close = poi !== undefined ? poi.closeMin : 1440;
    if (end > close || end > latestReturnStart) {
      dropped++;
      continue;
    }
    const stop = PlanStop.from(src);
    stop.arrived = false;
    stop.transitMin = transit;
    stop.transitKm = transitKm;
    stop.transitFrom = transitFrom;
    stop.startMin = start;
    stop.endMin = end;
    stop.tip = buildTipByStop(stop, c);
    newStops.push(stop);
    prev = stop;
  }

  if (newStops.length === 0) {
    return {
      plan: null, keptCount: 0, dropped: dropped, deltaMin: 0, shiftMin: 0, nextStopName: '返程', activeIndex: 0,
      feasibility: {
        ok: false,
        conflicts: ['当前时间 ' + fmtMin(nowMin) + ' 已不足以完成任何剩余站点（需 ' + fmtMin(c.endMin) + ' 前返程）'],
        suggestions: ['直接结束游览返程，或放宽返程时间后再校准']
      }
    };
  }

  const next = Plan.from(plan);
  next.stopList = newStops;
  next.totalCostPerPerson = travelCost + sumStopCost(newStops);
  next.travelCostPerPerson = travelCost;
  next.revision = plan.revision + 1;
  next.generatedBy = 'rule';
  next.summaryBy = 'local';
  next.calendarSynced = false;
  next.calendarEventIds = [];
  next.reminderSet = false;
  next.active = true;
  next.activeIndex = prefix < newStops.length ? prefix : newStops.length;

  const pendingKept = newStops.length > prefix;
  if (pendingKept) {
    retimeTail(next, retMin);
  } else {
    // 所有站点已到达 / 剩余站点全部舍去：从当前时刻直接返程
    next.returnStartMin = nowMin;
    next.returnEndMin = nowMin + retMin + RETURN_BUFFER;
  }

  let shiftMin = 0;
  if (prefix < totalStops) {
    const origStart = plan.stopList[prefix].startMin;
    if (pendingKept) {
      shiftMin = newStops[prefix].startMin - origStart;
    } else {
      shiftMin = 0;
    }
  }
  const nextStopName = prefix < totalStops ? plan.stopList[prefix].name : '返程';

  const warnings: string[] = [];
  for (const w of plan.warnings) {
    if (!w.startsWith('现场校准') && !w.startsWith('按新条件调整后') && !w.startsWith('当前安排仅')) {
      warnings.push(w);
    }
  }
  if (dropped > 0) {
    warnings.push('现场校准后为保证 ' + fmtMin(c.endMin) + ' 前返程，舍去后面 ' + dropped + ' 站');
  }
  next.warnings = warnings;

  let note: string;
  if (!pendingKept) {
    note = prefix >= totalStops ? '全部 ' + totalStops + ' 站已到达，' + fmtMin(nowMin) + ' 起直接返程，预计 ' +
      fmtMin(next.returnEndMin) + returnPhrase(next.returnName, true) :
      '剩余站点已排不进 ' + fmtMin(c.endMin) + ' 前的返程时间窗，' + fmtMin(nowMin) + ' 起直接返程，预计 ' +
      fmtMin(next.returnEndMin) + returnPhrase(next.returnName, true);
  } else if (shiftMin > 2) {
    note = '比原计划晚到约 ' + shiftMin + ' 分钟，已将后续站点顺延';
  } else if (shiftMin < -2) {
    note = '比原计划早到约 ' + (-shiftMin) + ' 分钟，已将后续站点前移';
  } else {
    note = '进度与原计划基本一致';
  }
  next.summary = '现场校准（' + fmtMin(nowMin) + '）：' + note +
    (dropped > 0 ? '，并舍去 ' + dropped + ' 站' : '') + '。' +
    (pendingKept ? offlineSummary(c, next) : '');

  return {
    plan: next,
    feasibility: { ok: true, conflicts: [], suggestions: [] },
    keptCount: newStops.length,
    dropped: dropped,
    deltaMin: next.returnEndMin - plan.returnEndMin,
    shiftMin: shiftMin,
    nextStopName: nextStopName,
    activeIndex: next.activeIndex
  };
}
