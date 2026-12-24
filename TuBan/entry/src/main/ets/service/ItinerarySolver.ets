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
import { fmtMin } from '../utils/TimeUtil';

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

/** 往返交通耗时（单程，分钟） */
export function travelMinutes(c: TripConstraints, d: DestinationInfo): number {
  return c.transport === TransportMode.TRANSIT ? d.transitMin : d.driveMin;
}

/** 往返交通人均成本（元）：自驾按 0.75 元/km 油费过路费、同车人均分摊；公共交通按票价 ×2 */
export function travelCostPerPerson(c: TripConstraints, d: DestinationInfo): number {
  if (c.transport === TransportMode.TRANSIT) {
    return d.transitFare * 2;
  }
  const people = Math.max(1, c.people);
  return Math.round((d.driveKm * 2 * 0.75) / people);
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
  list.sort((a: Poi, b: Poi) => (b.rating - a.rating) || (a.costPerPerson - b.costPerPerson));
  return list;
}

/** 约束可行性检查：给出冲突项与最小放宽建议，不输出不可执行行程 */
export function checkFeasibility(c: TripConstraints, dest: DestinationInfo): Feasibility {
  const conflicts: string[] = [];
  const suggestions: string[] = [];
  const outMin = travelMinutes(c, dest);
  const travelCost = travelCostPerPerson(c, dest);
  const pois = getPoisByDestination(c.destinationId);
  const foods = lunchCandidates(pois, c);
  const minLunchCost = foods.length > 0 ? foods[0].costPerPerson : 0;
  const windowMin = c.endMin - c.startMin;

  // 最短可执行时长 = 去程 + 一顿午餐 + 返程 + 驶离缓冲
  const minRequired = outMin * 2 + RETURN_BUFFER + 50;
  if (windowMin < minRequired) {
    conflicts.push('时间窗仅 ' + windowMin + ' 分钟，不足以完成「往返 ' + (outMin * 2) + ' 分钟 + 一顿午餐」');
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
    return '无专属车位，可停古镇游客中心停车场（步行约 6 分钟，¥10/次）';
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

/** 评分：同类里优先高分、少排队、有车位、不走远路 */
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
        transitKm: first ? (c.transport === TransportMode.TRANSIT ? 0 : dest.driveKm) : estimateTransitKm(prevZone, p.zone)
      };
    }
  }
  return best;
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
  const travelCost = travelCostPerPerson(c, dest);
  const latestReturnStart = c.endMin - outMin - RETURN_BUFFER;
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
      stops.push(makeStop(morning.poi, morning.transitMin, morning.transitKm, dest.originName,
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
        first ? dest.originName : stops[stops.length - 1].name, lunchStart, c));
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
      first ? dest.originName : stops[stops.length - 1].name, next.startMin, c));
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
    warnings.push('已避开偏辣餐馆（阿婆私房菜、老街炭火烤鱼未进入候选）');
  }
  if (c.needParking) {
    const noParkingStops = stops.filter((s: PlanStop) => !s.parking && s.type !== PoiType.FOOD);
    if (noParkingStops.length > 0) {
      warnings.push(noParkingStops.map((s: PlanStop) => s.name).join('、') +
        ' 无专属车位，可停古镇游客中心停车场（步行约 6 分钟）');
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
  plan.originName = dest.originName;
  plan.startMin = c.startMin;
  plan.endMin = c.endMin;
  plan.outboundMin = outMin;
  plan.outboundKm = dest.driveKm;
  plan.stopList = stops;
  plan.travelCostPerPerson = travelCost;
  plan.totalCostPerPerson = spent;
  plan.budgetPerPerson = c.budgetPerPerson;
  plan.people = c.people;
  plan.dietary = c.dietary.slice();
  plan.transport = c.transport;
  plan.warnings = warnings;
  plan.suggestions = [];
  plan.generatedBy = 'offline';
  plan.revision = 1;

  retimeTail(plan, outMin);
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
  return fmtMin(plan.startMin) + ' 从' + plan.originName + '出发，' + plan.stopList.length + ' 站串联：' +
    names + '；人均约 ¥' + plan.totalCostPerPerson + '（预算 ¥' + plan.budgetPerPerson + '），' +
    dietary + '，' + parking + '，' + fmtMin(plan.returnEndMin) + ' 前到家。';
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
  const latestReturnStart = c.endMin - outMin - RETURN_BUFFER;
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
      first ? (c.transport === TransportMode.TRANSIT ? 0 : dest.driveKm) : estimateTransitKm(prevZone, candidate.zone),
      first ? dest.originName : newStops[newStops.length - 1].name, start, c);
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
    stop.transitKm = first ? (c.transport === TransportMode.TRANSIT ? 0 : dest.driveKm) : estimateTransitKm(prev.zone, src.zone);
    stop.transitFrom = first ? dest.originName : prev.name;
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
  retimeTail(newPlan, outMin);
  return { plan: newPlan, dropped: dropped, keptCount: newStops.length };
}

function buildTipByStop(stop: PlanStop, c: TripConstraints): string {
  if (stop.type === PoiType.FOOD) {
    return c.dietary.indexOf('不辣') >= 0 ? '已按忌口筛选：口味清淡不辣，适合同行者' : '午餐已为你锁定座位时段';
  }
  if (c.needParking && !stop.parking) {
    return '无专属车位，可停古镇游客中心停车场（步行约 6 分钟，¥10/次）';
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
  const latestReturnStart = c.endMin - outMin - RETURN_BUFFER;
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
        fmtMin(np.returnEndMin) + ' 即可到家，人均 ¥' + np.totalCostPerPerson + '。';
      np.generatedBy = 'rule';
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
      newPlan.returnEndMin = newPlan.returnStartMin + outMin + RETURN_BUFFER;
    } else {
      retimeTail(newPlan, outMin);
    }
    newPlan.summary = '受影响的「' + affected.name + '」暂无合适替代，建议结束游览提前返程，' +
      fmtMin(newPlan.returnEndMin) + ' 前到家。';
    newPlan.generatedBy = 'rule';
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
