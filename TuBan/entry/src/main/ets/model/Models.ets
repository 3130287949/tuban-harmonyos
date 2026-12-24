/**
 * 途伴 · 数据模型
 * 状态管理统一使用 V2：需要被 UI 直接响应式观察的实体用 @ObservedV2 + @Trace，
 * 纯数据传输对象（DTO）用 interface。
 */

/** 出行方式 */
export enum TransportMode {
  DRIVE = 'drive',
  TRANSIT = 'transit',
  UNKNOWN = 'unknown'
}

/** POI 类型 */
export enum PoiType {
  SIGHT = 'sight',
  FOOD = 'food',
  EXPERIENCE = 'experience'
}

/** 异常触发类型 */
export enum DisruptionType {
  CROWD = 'crowd',
  RAIN = 'rain',
  CLOSED = 'closed'
}

/** 地区：古镇核心区 / 周边（需短途车程） */
export enum PoiZone {
  CORE = 'core',
  NEARBY = 'nearby'
}

/** 同行偏好（调整方案 / 需求解析可多选；「不辣」会同步写入 dietary 用于筛选午餐） */
export const PREF_OPTIONS: string[] = [
  '不辣',
  '少走路',
  '亲子友好',
  '室内优先',
  '拍照出片',
  '少排队',
  '省钱优先',
  '慢节奏'
];

/** 用户约束（由自然语言抽取） */
export interface TripConstraints {
  destinationId: string;
  destinationName: string;
  dateISO: string;
  dateLabel: string;
  startMin: number;      // 出发时间，距 0 点的分钟数
  endMin: number;        // 必须返回到达返程地的时间
  budgetPerPerson: number;
  people: number;
  dietary: string[];     // 例如 ['不辣']
  needParking: boolean;
  /** 同行偏好（少走路 / 亲子友好 / 室内优先 / 拍照出片 / 少排队 / 省钱优先 / 慢节奏） */
  preferences: string[];
  transport: TransportMode;
  /** 出发地名称（默认取目的地常用出发地；可按定位或自定义覆盖） */
  originName: string;
  /** 返程地名称（默认同出发地；可按定位或自定义覆盖） */
  returnName: string;
  /** 出发地坐标（按定位选择时有效；0 表示未知，按目的地默认耗时估算） */
  originLat?: number;
  originLng?: number;
  /** 返程地坐标（按定位选择时有效；0 表示未知） */
  returnLat?: number;
  returnLng?: number;
  rawText: string;
}

/** 首页设置的出发地 / 返程地选择（auto / location / custom；origin / location / custom） */
export interface PlaceSelection {
  originMode: string;
  originName: string;
  originLat: number;
  originLng: number;
  returnMode: string;
  returnName: string;
  returnLat: number;
  returnLng: number;
}

/** 意图识别结果 */
export interface IntentResult {
  constraints: TripConstraints;
  /** 缺失的关键约束，非空时需要向用户追问 1 轮 */
  missing: string[];
  followUp: string;
  /** 抽取结果来源：llm = 在线模型，offline = 本地规则 */
  source: string;
  rawText: string;
}

/** 目的地基础信息（含出发地往返参数） */
export interface DestinationInfo {
  id: string;
  name: string;
  aliases: string[];
  tagline: string;
  centerLat: number;
  centerLng: number;
  originName: string;
  originLat: number;
  originLng: number;
  driveMin: number;
  driveKm: number;
  transitMin: number;
  transitFare: number;
  /** 建议游玩标签 */
  highlights: string[];
}

/** POI 静态数据 */
export interface Poi {
  id: string;
  destinationId: string;
  name: string;
  type: PoiType;
  zone: PoiZone;
  /** 从目的地中心出发的车程（分钟） */
  nearbyMin: number;
  lat: number;
  lng: number;
  durationMin: number;
  costPerPerson: number;
  openMin: number;
  closeMin: number;
  indoor: boolean;
  parking: boolean;
  spicy: boolean;
  rating: number;
  queueRisk: boolean;
  tags: string[];
  desc: string;
}

/** 时间轴上的一站（V2 响应式实体） */
@ObservedV2
export class PlanStop {
  @Trace id: string = '';
  @Trace poiId: string = '';
  @Trace name: string = '';
  @Trace type: PoiType = PoiType.SIGHT;
  @Trace zone: PoiZone = PoiZone.CORE;
  /** 从上一站出发到本站所需时间（第一站为从家出发） */
  @Trace transitMin: number = 0;
  @Trace transitKm: number = 0;
  @Trace transitFrom: string = '';
  @Trace startMin: number = 0;
  @Trace endMin: number = 0;
  @Trace costPerPerson: number = 0;
  @Trace indoor: boolean = false;
  @Trace parking: boolean = false;
  @Trace tags: string[] = [];
  @Trace tip: string = '';
  @Trace lat: number = 0;
  @Trace lng: number = 0;
  /** 是否为异常重规划后替换的站点 */
  @Trace replaced: boolean = false;
  /** 是否已到达（定位触发） */
  @Trace arrived: boolean = false;
  @Trace durationMin: number = 0;

  static from(source: PlanStop): PlanStop {
    const copy = new PlanStop();
    copy.id = source.id;
    copy.poiId = source.poiId;
    copy.name = source.name;
    copy.type = source.type;
    copy.zone = source.zone;
    copy.transitMin = source.transitMin;
    copy.transitKm = source.transitKm;
    copy.transitFrom = source.transitFrom;
    copy.startMin = source.startMin;
    copy.endMin = source.endMin;
    copy.costPerPerson = source.costPerPerson;
    copy.indoor = source.indoor;
    copy.parking = source.parking;
    copy.tags = source.tags.slice();
    copy.tip = source.tip;
    copy.lat = source.lat;
    copy.lng = source.lng;
    copy.replaced = source.replaced;
    copy.arrived = source.arrived;
    copy.durationMin = source.durationMin;
    return copy;
  }
}

/** 行程方案（V2 响应式实体） */
@ObservedV2
export class Plan {
  @Trace id: string = '';
  @Trace title: string = '';
  @Trace destinationName: string = '';
  @Trace destinationId: string = '';
  @Trace dateISO: string = '';
  @Trace dateLabel: string = '';
  @Trace originName: string = '';
  @Trace returnName: string = '';
  @Trace startMin: number = 0;
  @Trace endMin: number = 0;
  @Trace returnStartMin: number = 0;
  @Trace returnEndMin: number = 0;
  @Trace outboundMin: number = 0;
  @Trace outboundKm: number = 0;
  @Trace returnMin: number = 0;
  @Trace returnKm: number = 0;
  @Trace stopList: PlanStop[] = [];
  @Trace totalCostPerPerson: number = 0;
  @Trace travelCostPerPerson: number = 0;
  @Trace budgetPerPerson: number = 0;
  @Trace people: number = 1;
  @Trace dietary: string[] = [];
  @Trace preferences: string[] = [];
  @Trace transport: TransportMode = TransportMode.DRIVE;
  @Trace summary: string = '';
  @Trace warnings: string[] = [];
  @Trace suggestions: string[] = [];
  @Trace generatedBy: string = 'offline';
  /** 行程解读来源：llm = 在线模型生成，local = 本地模板兜底 */
  @Trace summaryBy: string = 'local';
  @Trace revision: number = 1;
  @Trace calendarEventIds: number[] = [];
  @Trace calendarSynced: boolean = false;
  @Trace reminderSet: boolean = false;
  @Trace syncedPeers: number = 0;
  @Trace active: boolean = false;
  @Trace activeIndex: number = 0;

  /** 复制一份 V2 实体用于生成新版本（@ObservedV2 对象不能使用对象展开） */
  static from(source: Plan): Plan {
    const copy = new Plan();
    copy.id = source.id;
    copy.title = source.title;
    copy.destinationName = source.destinationName;
    copy.destinationId = source.destinationId;
    copy.dateISO = source.dateISO;
    copy.dateLabel = source.dateLabel;
    copy.originName = source.originName;
    copy.returnName = source.returnName;
    copy.startMin = source.startMin;
    copy.endMin = source.endMin;
    copy.returnStartMin = source.returnStartMin;
    copy.returnEndMin = source.returnEndMin;
    copy.outboundMin = source.outboundMin;
    copy.outboundKm = source.outboundKm;
    copy.returnMin = source.returnMin;
    copy.returnKm = source.returnKm;
    copy.totalCostPerPerson = source.totalCostPerPerson;
    copy.travelCostPerPerson = source.travelCostPerPerson;
    copy.budgetPerPerson = source.budgetPerPerson;
    copy.people = source.people;
    copy.transport = source.transport;
    copy.summary = source.summary;
    copy.generatedBy = source.generatedBy;
    copy.summaryBy = source.summaryBy;
    copy.revision = source.revision;
    copy.calendarSynced = source.calendarSynced;
    copy.reminderSet = source.reminderSet;
    copy.syncedPeers = source.syncedPeers;
    copy.active = source.active;
    copy.activeIndex = source.activeIndex;
    copy.dietary = source.dietary.slice();
    copy.preferences = source.preferences.slice();
    copy.warnings = source.warnings.slice();
    copy.suggestions = source.suggestions.slice();
    copy.calendarEventIds = source.calendarEventIds.slice();
    copy.stopList = source.stopList.map((s: PlanStop) => PlanStop.from(s));
    return copy;
  }

  /**
   * 原地覆盖当前实例的字段（不替换对象身份）。
   * 页面 @Builder 通过参数持有 Plan 引用，若直接替换 store.plan，旧的 Builder 参数不会失效；
   * 原地更新各 @Trace 字段可以让依赖这些字段的元素自行刷新。
   */
  assignFrom(source: Plan): void {
    this.title = source.title;
    this.destinationName = source.destinationName;
    this.destinationId = source.destinationId;
    this.dateISO = source.dateISO;
    this.dateLabel = source.dateLabel;
    this.originName = source.originName;
    this.returnName = source.returnName;
    this.startMin = source.startMin;
    this.endMin = source.endMin;
    this.returnStartMin = source.returnStartMin;
    this.returnEndMin = source.returnEndMin;
    this.outboundMin = source.outboundMin;
    this.outboundKm = source.outboundKm;
    this.returnMin = source.returnMin;
    this.returnKm = source.returnKm;
    this.stopList = source.stopList.slice();
    this.totalCostPerPerson = source.totalCostPerPerson;
    this.travelCostPerPerson = source.travelCostPerPerson;
    this.budgetPerPerson = source.budgetPerPerson;
    this.people = source.people;
    this.dietary = source.dietary.slice();
    this.preferences = source.preferences.slice();
    this.transport = source.transport;
    this.summary = source.summary;
    this.warnings = source.warnings.slice();
    this.suggestions = source.suggestions.slice();
    this.generatedBy = source.generatedBy;
    this.summaryBy = source.summaryBy;
    this.revision = source.revision;
    this.calendarEventIds = source.calendarEventIds.slice();
    this.calendarSynced = source.calendarSynced;
    this.reminderSet = source.reminderSet;
    this.syncedPeers = source.syncedPeers;
    this.active = source.active;
    this.activeIndex = source.activeIndex;
  }
}

/** 重规划候选方案 */
@ObservedV2
export class ReplanOption {
  @Trace id: string = '';
  @Trace trigger: DisruptionType = DisruptionType.CROWD;
  @Trace badge: string = '';
  @Trace title: string = '';
  @Trace reason: string = '';
  @Trace replacedName: string = '';
  @Trace deltaCost: number = 0;
  @Trace deltaMin: number = 0;
  @Trace plan: Plan = new Plan();
}

/** LLM 配置 */
export interface LlmConfig {
  baseUrl: string;
  apiKey: string;
  model: string;
}

/** 聊天消息 */
export interface ChatMessage {
  role: string;
  content: string;
}

/** Agent 执行轨迹（展示链路用） */
export interface AgentTrace {
  step: string;
  label: string;
  detail: string;
  status: string; // done | fallback | failed
  ms: number;
}

/** 约束可行性检查结果 */
export interface Feasibility {
  ok: boolean;
  conflicts: string[];
  suggestions: string[];
}

/** 定位点 */
export interface GeoPoint {
  lat: number;
  lng: number;
  accuracy: number;
  fromMock: boolean;
}
