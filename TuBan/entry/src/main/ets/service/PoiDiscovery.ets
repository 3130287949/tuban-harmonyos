import { ChatMessage, DestinationInfo, LlmConfig, Poi, PoiType, PoiZone } from '../model/Models';
import { DynamicBundle } from '../data/PoiData';
import { LlmError, LlmService } from './LlmService';

interface DiscoveryDestDto {
  name?: string;
  tagline?: string;
  originName?: string;
  originLat?: number;
  originLng?: number;
  centerLat?: number;
  centerLng?: number;
  driveKm?: number;
  driveMin?: number;
  transitMin?: number;
  transitFare?: number;
  highlights?: string[];
}

interface DiscoveryPoiDto {
  name?: string;
  type?: string;
  zone?: string;
  nearbyMin?: number;
  lat?: number;
  lng?: number;
  durationMin?: number;
  costPerPerson?: number;
  open?: string;
  close?: string;
  indoor?: boolean;
  parking?: boolean;
  spicy?: boolean;
  rating?: number;
  queueRisk?: boolean;
  tags?: string[];
  desc?: string;
}

interface DiscoveryDto {
  destination?: DiscoveryDestDto;
  pois?: DiscoveryPoiDto[];
}

const DISCOVERY_SYSTEM_PROMPT: string =
  '你是「途伴」App 的本地生活向导。用户想去的目的地未被离线知识库收录，请利用你对当地旅游与餐饮的了解，' +
  '分析该目的地及周边（车程 30 分钟内）值得去的景点/体验与适合吃午饭的饭店，只输出一个 JSON 对象，不要解释或 Markdown。\n' +
  '出发地规则：若目的地在杭州周边 200 km 内，出发地填「杭州·城西」（纬度 30.2741，经度 120.1551）；' +
  '若目的地是外地城市（如深圳、成都），按「当地市区出发的一日短途」估算，出发地填「城市名·市区」，' +
  '单程里程按 10–150 km、单程车程按 20–120 分钟估算，不要填跨省上千公里。\n' +
  'JSON 结构：\n' +
  '{"destination":{"name":"标准名称","tagline":"一句话特色","originName":"出发地","driveKm":60,"driveMin":70,' +
  '"transitMin":110,"transitFare":26,"centerLat":30.63,"centerLng":119.70,"highlights":["特色1","特色2","特色3"]},' +
  '"pois":[{"name":"名称","type":"sight|experience|food","zone":"core|nearby","nearbyMin":5,"lat":30.63,"lng":119.70,' +
  '"durationMin":90,"costPerPerson":0,"open":"08:30","close":"17:30","indoor":false,"parking":true,"spicy":false,' +
  '"rating":4.6,"queueRisk":false,"tags":["标签1","标签2"],"desc":"20–50 字客观介绍"}]}\n' +
  '要求：\n' +
  '1) pois 给 5–6 个：至少 2 个景点/体验（type=sight 或 experience，本地标志性、优先免费或低价，至少 1 个 indoor=true 可雨天备选）；' +
  '至少 2 个餐饮（type=food，至少 1 个 spicy=false 的不辣餐馆）；\n' +
  '2) 数值合理：durationMin 40–120，costPerPerson 0–200，rating 4.0–5.0，open 07:00–10:00，close 16:30–21:30；\n' +
  '3) 若用户提到忌口（如不吃辣），餐饮务必至少 1 家 spicy=false；\n' +
  '4) 坐标用接近真实的经纬度（中国境内）；不确定的数值按常识合理估算，不要留空或输出 null；\n' +
  '5) 推荐当地真实常见的地名、小吃与餐馆类型，desc 客观不夸大。';

function clampNum(v: number | undefined, min: number, max: number, def: number): number {
  if (typeof v !== 'number' || isNaN(v)) {
    return def;
  }
  return Math.min(max, Math.max(min, v));
}

function clampInt(v: number | undefined, min: number, max: number, def: number): number {
  return Math.round(clampNum(v, min, max, def));
}

function validLat(v: number | undefined): boolean {
  return typeof v === 'number' && !isNaN(v) && v >= 15 && v <= 55;
}

function validLng(v: number | undefined): boolean {
  return typeof v === 'number' && !isNaN(v) && v >= 70 && v <= 140;
}

function parseClock(text: string | undefined, def: number): number {
  if (typeof text !== 'string') {
    return def;
  }
  const m = text.trim().match(/^(\d{1,2})[:：](\d{1,2})$/);
  if (m === null) {
    return def;
  }
  const h = parseInt(m[1]);
  const mi = parseInt(m[2]);
  if (isNaN(h) || isNaN(mi) || h < 0 || h > 23 || mi < 0 || mi > 59) {
    return def;
  }
  return h * 60 + mi;
}

function cleanText(v: string | undefined, maxLen: number): string {
  if (typeof v !== 'string') {
    return '';
  }
  const t = v.trim().replace(/\s+/g, ' ');
  return t.length > maxLen ? t.substring(0, maxLen) : t;
}

function cleanTags(v: string[] | undefined, fallback: string[]): string[] {
  const out: string[] = [];
  if (Array.isArray(v)) {
    for (const item of v) {
      if (typeof item === 'string') {
        const t = item.trim();
        if (t.length > 0 && t.length <= 12 && out.indexOf(t) < 0 && out.length < 5) {
          out.push(t);
        }
      }
    }
  }
  return out.length > 0 ? out : fallback;
}

/** 由目的地名称生成稳定 id：同一目的地重复分析可覆盖更新，也便于恢复与分享 */
function destIdFor(name: string): string {
  let h = 0;
  for (let i = 0; i < name.length; i++) {
    h = (h * 31 + name.charCodeAt(i)) % 2147483647;
  }
  return 'dyn_' + h.toString(36);
}

function typeLabel(type: PoiType): string {
  if (type === PoiType.FOOD) {
    return '餐饮';
  }
  if (type === PoiType.EXPERIENCE) {
    return '体验';
  }
  return '景点';
}

/**
 * 在线分析未收录目的地：调用一次 LLM 生成「目的地信息 + 周边景点/体验/饭店」结构化点位，
 * 校验与裁剪后返回动态包；失败抛 LlmError 由调用方降级为追问。
 */
export class PoiDiscovery {
  static async discover(name: string, text: string, config: LlmConfig): Promise<DynamicBundle> {
    if (!LlmService.isConfigured(config)) {
      throw new LlmError('尚未配置在线模型', 'NOT_CONFIGURED');
    }
    const messages: ChatMessage[] = [
      { role: 'system', content: DISCOVERY_SYSTEM_PROMPT },
      { role: 'user', content: '用户原话：' + text + '\n未收录的目的地：' + name }
    ];
    // 未收录目的地的景点/饭店分析输出 JSON 较长：千问系列关闭思考模式，40 秒读超时
    const raw = await LlmService.chat(config, messages, 0.4, {
      readTimeoutMs: 40000,
      maxTokens: 1400,
      disableThinking: true
    });
    let dto: DiscoveryDto;
    try {
      dto = JSON.parse(LlmService.extractJson(raw)) as DiscoveryDto;
    } catch (e) {
      throw new LlmError('在线分析返回内容不是合法 JSON', 'DISCOVERY_PARSE');
    }
    return PoiDiscovery.build(name, dto);
  }

  private static build(requestedName: string, dto: DiscoveryDto): DynamicBundle {
    const dd: DiscoveryDestDto = dto.destination !== undefined && dto.destination !== null ? dto.destination : {};
    const destName = cleanText(dd.name, 20).length > 0 ? cleanText(dd.name, 20) : requestedName;
    const destId = destIdFor(destName);
    const isLocal = destName === '青溪古镇' || destName === '白鹭湾艺术村';
    const centerLat: number = validLat(dd.centerLat) ? (dd.centerLat as number) : (isLocal ? 30.6300 : 30.2741);
    const centerLng: number = validLng(dd.centerLng) ? (dd.centerLng as number) : (isLocal ? 119.7000 : 120.1551);
    const originName = cleanText(dd.originName, 16).length > 0 ? cleanText(dd.originName, 16) : '杭州·城西';
    const defaultLat = originName.indexOf('杭州') >= 0 ? 30.2741 : centerLat;
    const defaultLng = originName.indexOf('杭州') >= 0 ? 120.1551 : centerLng;
    const originLat: number = validLat(dd.originLat) ? (dd.originLat as number) : defaultLat;
    const originLng: number = validLng(dd.originLng) ? (dd.originLng as number) : defaultLng;
    const driveKm = clampInt(dd.driveKm, 10, 180, 80);
    const driveMin = clampInt(dd.driveMin, 15, 160, Math.max(20, Math.round(driveKm * 1.1)));
    const transitMin = clampInt(dd.transitMin, 20, 260, Math.min(240, driveMin + 45));
    const transitFare = clampInt(dd.transitFare, 2, 80, Math.max(6, Math.round(driveKm * 0.35)));
    const highlights = cleanTags(dd.highlights, ['当地特色', '步行漫游', '地道美食']);
    const tagline = cleanText(dd.tagline, 48).length > 0 ? cleanText(dd.tagline, 48) :
      '在线 Agent 现场分析的目的地（' + driveKm + ' km 短途）';

    const aliases: string[] = [];
    for (const a of [destName, requestedName]) {
      if (a.length > 0 && aliases.indexOf(a) < 0) {
        aliases.push(a);
      }
    }

    const dest: DestinationInfo = {
      id: destId,
      name: destName,
      aliases: aliases,
      tagline: tagline,
      centerLat: centerLat,
      centerLng: centerLng,
      originName: originName,
      originLat: originLat,
      originLng: originLng,
      driveMin: driveMin,
      driveKm: driveKm,
      transitMin: transitMin,
      transitFare: transitFare,
      highlights: highlights
    };

    const rawPois: DiscoveryPoiDto[] = Array.isArray(dto.pois) ? dto.pois : [];
    const pois: Poi[] = [];
    const usedNames: string[] = [];
    for (let i = 0; i < rawPois.length && pois.length < 8; i++) {
      const rd = rawPois[i];
      const pname = cleanText(rd.name, 24);
      if (pname.length === 0 || usedNames.indexOf(pname) >= 0) {
        continue;
      }
      usedNames.push(pname);
      const type: PoiType = rd.type === 'food' ? PoiType.FOOD :
        (rd.type === 'experience' ? PoiType.EXPERIENCE : PoiType.SIGHT);
      const zone: PoiZone = rd.zone === 'nearby' ? PoiZone.NEARBY : PoiZone.CORE;
      const defaultCost: number = type === PoiType.FOOD ? 50 : (type === PoiType.EXPERIENCE ? 40 : 0);
      const durationMin = clampInt(rd.durationMin, 30, 150, type === PoiType.FOOD ? 60 : 75);
      const costPerPerson = clampInt(rd.costPerPerson, 0, 500, defaultCost);
      let openMin = parseClock(rd.open, 540);
      let closeMin = parseClock(rd.close, 1020);
      if (openMin < 300 || openMin > 720) {
        openMin = 540;
      }
      if (closeMin <= openMin + 30 || closeMin > 1380) {
        closeMin = Math.min(1380, Math.max(openMin + 60, 1020));
      }
      const nearbyMin = clampInt(rd.nearbyMin, 0, 45, zone === PoiZone.NEARBY ? 15 : 5);
      const lat: number = validLat(rd.lat) ? (rd.lat as number) : centerLat + ((i % 3) - 1) * 0.004;
      const lng: number = validLng(rd.lng) ? (rd.lng as number) : centerLng + (((i + 1) % 3) - 1) * 0.004;
      const indoor = typeof rd.indoor === 'boolean' ? rd.indoor : (zone === PoiZone.CORE && type === PoiType.EXPERIENCE);
      const parking = typeof rd.parking === 'boolean' ? rd.parking : true;
      const spicy = typeof rd.spicy === 'boolean' ? rd.spicy : false;
      const rating = Math.round(clampNum(rd.rating, 3.5, 5, 4.5) * 10) / 10;
      const queueRisk = typeof rd.queueRisk === 'boolean' ? rd.queueRisk : false;
      const fallbackTags: string[] = [typeLabel(type)];
      if (indoor) {
        fallbackTags.push('室内');
      }
      if (type === PoiType.FOOD && !spicy) {
        fallbackTags.push('不辣');
      }
      const tags = cleanTags(rd.tags, fallbackTags);
      let desc = cleanText(rd.desc, 120);
      if (desc.length === 0) {
        desc = destName + '的' + typeLabel(type) + '点位，' + tags.join(' / ') + '。';
      }
      const poi: Poi = {
        id: destId + '_p' + i,
        destinationId: destId,
        name: pname,
        type: type,
        zone: zone,
        nearbyMin: nearbyMin,
        lat: lat,
        lng: lng,
        durationMin: durationMin,
        costPerPerson: costPerPerson,
        openMin: openMin,
        closeMin: closeMin,
        indoor: indoor,
        parking: parking,
        spicy: spicy,
        rating: rating,
        queueRisk: queueRisk,
        tags: tags,
        desc: desc
      };
      pois.push(poi);
    }

    let foodCount = 0;
    let sightCount = 0;
    for (const p of pois) {
      if (p.type === PoiType.FOOD) {
        foodCount++;
      } else {
        sightCount++;
      }
    }
    if (pois.length < 3 || foodCount === 0 || sightCount === 0) {
      throw new LlmError('在线分析返回的点位不足（需要至少 3 个，含景点与餐饮）', 'DISCOVERY_INVALID');
    }
    return { dest: dest, pois: pois };
  }
}
