import { Plan, PlanStop, PoiType, PoiZone, TransportMode, TripConstraints } from '../model/Models';

/** 持久化传输结构（全部可选，解析时逐项校验） */
interface StopDTO {
  id?: string;
  poiId?: string;
  name?: string;
  type?: string;
  zone?: string;
  transitMin?: number;
  transitKm?: number;
  transitFrom?: string;
  startMin?: number;
  endMin?: number;
  costPerPerson?: number;
  indoor?: boolean;
  parking?: boolean;
  tags?: string[];
  tip?: string;
  lat?: number;
  lng?: number;
  replaced?: boolean;
  arrived?: boolean;
  durationMin?: number;
}

interface PlanDTO {
  id?: string;
  title?: string;
  destinationName?: string;
  destinationId?: string;
  dateISO?: string;
  dateLabel?: string;
  originName?: string;
  returnName?: string;
  startMin?: number;
  endMin?: number;
  returnStartMin?: number;
  returnEndMin?: number;
  outboundMin?: number;
  outboundKm?: number;
  returnMin?: number;
  returnKm?: number;
  stopList?: StopDTO[];
  totalCostPerPerson?: number;
  travelCostPerPerson?: number;
  budgetPerPerson?: number;
  people?: number;
  dietary?: string[];
  preferences?: string[];
  transport?: string;
  summary?: string;
  warnings?: string[];
  suggestions?: string[];
  generatedBy?: string;
  summaryBy?: string;
  revision?: number;
  calendarEventIds?: number[];
  calendarSynced?: boolean;
  reminderSet?: boolean;
  syncedPeers?: number;
  active?: boolean;
  activeIndex?: number;
}

function num(v: number | undefined, def: number): number {
  return typeof v === 'number' && !isNaN(v) ? v : def;
}

function str(v: string | undefined, def: string): string {
  return typeof v === 'string' ? v : def;
}

function bool(v: boolean | undefined, def: boolean): boolean {
  return typeof v === 'boolean' ? v : def;
}

function strArray(v: string[] | undefined): string[] {
  return Array.isArray(v) ? v.filter((x: string) => typeof x === 'string') : [];
}

function numArray(v: number[] | undefined): number[] {
  return Array.isArray(v) ? v : [];
}

/**
 * 行程序列化 / 反序列化。
 * 用于应用被杀后的行程恢复（首选项持久化），避免 @ObservedV2 实体直接反序列化失真。
 */
export class PlanCodec {
  static encode(plan: Plan): string {
    // 注意：@ObservedV2 实体的属性在运行时带有内部前缀，不能直接 JSON.stringify，
    // 必须逐字段投影为普通 DTO 后再序列化。
    const stops: StopDTO[] = [];
    for (const s of plan.stopList) {
      const dto: StopDTO = {
        id: s.id,
        poiId: s.poiId,
        name: s.name,
        type: s.type as string,
        zone: s.zone as string,
        transitMin: s.transitMin,
        transitKm: s.transitKm,
        transitFrom: s.transitFrom,
        startMin: s.startMin,
        endMin: s.endMin,
        costPerPerson: s.costPerPerson,
        indoor: s.indoor,
        parking: s.parking,
        tags: s.tags,
        tip: s.tip,
        lat: s.lat,
        lng: s.lng,
        replaced: s.replaced,
        arrived: s.arrived,
        durationMin: s.durationMin
      };
      stops.push(dto);
    }
    const dto: PlanDTO = {
      id: plan.id,
      title: plan.title,
      destinationName: plan.destinationName,
      destinationId: plan.destinationId,
      dateISO: plan.dateISO,
      dateLabel: plan.dateLabel,
      originName: plan.originName,
      returnName: plan.returnName,
      startMin: plan.startMin,
      endMin: plan.endMin,
      returnStartMin: plan.returnStartMin,
      returnEndMin: plan.returnEndMin,
      outboundMin: plan.outboundMin,
      outboundKm: plan.outboundKm,
      returnMin: plan.returnMin,
      returnKm: plan.returnKm,
      stopList: stops,
      totalCostPerPerson: plan.totalCostPerPerson,
      travelCostPerPerson: plan.travelCostPerPerson,
      budgetPerPerson: plan.budgetPerPerson,
      people: plan.people,
      dietary: plan.dietary,
      preferences: plan.preferences,
      transport: plan.transport as string,
      summary: plan.summary,
      warnings: plan.warnings,
      suggestions: plan.suggestions,
      generatedBy: plan.generatedBy,
      summaryBy: plan.summaryBy,
      revision: plan.revision,
      calendarEventIds: plan.calendarEventIds,
      calendarSynced: plan.calendarSynced,
      reminderSet: plan.reminderSet,
      syncedPeers: plan.syncedPeers,
      active: plan.active,
      activeIndex: plan.activeIndex
    };
    return JSON.stringify(dto);
  }

  static decode(json: string): Plan | null {
    if (json.length === 0) {
      return null;
    }
    try {
      const dto = JSON.parse(json) as PlanDTO;
      const plan = new Plan();
      plan.id = str(dto.id, 'plan_restored');
      plan.title = str(dto.title, '行程');
      plan.destinationName = str(dto.destinationName, '');
      plan.destinationId = str(dto.destinationId, '');
      plan.dateISO = str(dto.dateISO, '');
      plan.dateLabel = str(dto.dateLabel, '');
      plan.originName = str(dto.originName, '');
      plan.returnName = str(dto.returnName, '').length > 0 ? str(dto.returnName, '') : (plan.originName.length > 0 ? plan.originName : '家');
      plan.startMin = num(dto.startMin, 540);
      plan.endMin = num(dto.endMin, 1080);
      plan.returnStartMin = num(dto.returnStartMin, 0);
      plan.returnEndMin = num(dto.returnEndMin, 0);
      plan.outboundMin = num(dto.outboundMin, 70);
      plan.outboundKm = num(dto.outboundKm, 60);
      plan.returnMin = num(dto.returnMin, plan.outboundMin);
      plan.returnKm = num(dto.returnKm, plan.outboundKm);
      plan.totalCostPerPerson = num(dto.totalCostPerPerson, 0);
      plan.travelCostPerPerson = num(dto.travelCostPerPerson, 0);
      plan.budgetPerPerson = num(dto.budgetPerPerson, 200);
      plan.people = num(dto.people, 2);
      plan.dietary = strArray(dto.dietary);
      plan.preferences = strArray(dto.preferences);
      plan.warnings = strArray(dto.warnings);
      plan.suggestions = strArray(dto.suggestions);
      plan.summary = str(dto.summary, '');
      plan.generatedBy = str(dto.generatedBy, 'offline');
      plan.summaryBy = dto.summaryBy === 'llm' ? 'llm' : 'local';
      plan.revision = num(dto.revision, 1);
      plan.calendarEventIds = numArray(dto.calendarEventIds);
      plan.calendarSynced = bool(dto.calendarSynced, false);
      plan.reminderSet = bool(dto.reminderSet, false);
      plan.syncedPeers = num(dto.syncedPeers, 0);
      plan.active = false;
      plan.activeIndex = num(dto.activeIndex, 0);
      plan.transport = dto.transport === TransportMode.TRANSIT ? TransportMode.TRANSIT : TransportMode.DRIVE;

      const stops: PlanStop[] = [];
      const rawStops: StopDTO[] = Array.isArray(dto.stopList) ? dto.stopList : [];
      for (const s of rawStops) {
        const stop = new PlanStop();
        stop.id = str(s.id, '');
        stop.poiId = str(s.poiId, '');
        stop.name = str(s.name, '');
        stop.type = s.type === PoiType.FOOD ? PoiType.FOOD :
          (s.type === PoiType.EXPERIENCE ? PoiType.EXPERIENCE : PoiType.SIGHT);
        stop.zone = s.zone === PoiZone.NEARBY ? PoiZone.NEARBY : PoiZone.CORE;
        stop.transitMin = num(s.transitMin, 0);
        stop.transitKm = num(s.transitKm, 0);
        stop.transitFrom = str(s.transitFrom, '');
        stop.startMin = num(s.startMin, 0);
        stop.endMin = num(s.endMin, 0);
        stop.costPerPerson = num(s.costPerPerson, 0);
        stop.indoor = bool(s.indoor, false);
        stop.parking = bool(s.parking, false);
        stop.tags = strArray(s.tags);
        stop.tip = str(s.tip, '');
        stop.lat = num(s.lat, 0);
        stop.lng = num(s.lng, 0);
        stop.replaced = bool(s.replaced, false);
        stop.arrived = bool(s.arrived, false);
        stop.durationMin = num(s.durationMin, stop.endMin - stop.startMin);
        if (stop.name.length > 0) {
          stops.push(stop);
        }
      }
      plan.stopList = stops;
      return stops.length > 0 ? plan : null;
    } catch (e) {
      return null;
    }
  }

  static encodeConstraints(c: TripConstraints): string {
    return JSON.stringify(c);
  }

  static decodeConstraints(json: string): TripConstraints | null {
    if (json.length === 0) {
      return null;
    }
    try {
      const dto = JSON.parse(json) as TripConstraints;
      if (typeof dto.destinationId !== 'string' || dto.destinationId.length === 0) {
        return null;
      }
      // 兼容旧版本持久化的约束：补齐后加字段
      if (!Array.isArray(dto.dietary)) {
        dto.dietary = [];
      }
      if (!Array.isArray(dto.preferences)) {
        dto.preferences = [];
      }
      if (typeof dto.needParking !== 'boolean') {
        dto.needParking = false;
      }
      if (typeof dto.returnName !== 'string' || dto.returnName.length === 0) {
        dto.returnName = dto.originName.length > 0 ? dto.originName : '家';
      }
      return dto;
    } catch (e) {
      return null;
    }
  }
}
