import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AgentTrace,
  DisruptionType,
  Feasibility,
  GeoPoint,
  IntentResult,
  LlmConfig,
  PlaceSelection,
  Plan,
  PlanStop,
  ReplanOption,
  TransportMode,
  TripConstraints
} from '../model/Models';
import { AgentService, AgentPlanOutcome } from '../service/AgentService';
import { LlmService } from '../service/LlmService';
import { finalizeIntent } from '../service/OfflineParser';
import { PlanCodec } from '../service/PlanCodec';
import { ShareCodec } from '../service/ShareCodec';
import {
  KEY_DEFAULT_BASE_URL,
  KEY_DEFAULT_MODEL,
  KEY_DYNAMIC_BUNDLE,
  KEY_LAST_CONSTRAINTS,
  KEY_LAST_PLAN,
  KEY_LAST_SHARE_CODE,
  KEY_LLM_API_KEY,
  KEY_LLM_BASE_URL,
  KEY_LLM_MODEL,
  KEY_PLACE_PREFS,
  SystemServices
} from '../service/SystemServices';
import {
  editPlanWithConstraints,
  estimateTransit,
  PlanEditResult,
  RecalibrateResult,
  recalibrateFrom,
  travelMinutes
} from '../service/ItinerarySolver';
import { DynamicBundle, getAllDynamicBundles, getDestination, registerDynamicBundle } from '../data/PoiData';
import {
  applyPlaceSelection,
  cleanPlaceMode,
  cleanPlaceText,
  defaultPlaceSelection,
  validCoord
} from '../service/PlaceUtil';
import { dateDisplay, fmtDistance, fmtMin, haversineKm, pad2, toISO } from '../utils/TimeUtil';

const DOMAIN = 0x0000;
const TAG = 'TuBanStore';

/**
 * 全局状态仓库（状态管理 V2）。
 * 页面通过 @Provider / @Consumer 共享同一个实例，所有 UI 状态变更都经由这里完成，
 * 避免页面之间各自持有副本导致状态不一致。
 */
@ObservedV2
export class TripStore {
  // ---- 基础设施 ----
  navStack: NavPathStack | null = null;
  private ctx: common.UIAbilityContext | null = null;
  /** 被新需求替换掉的旧行程：等新结果落定后再清理它写入的日历，避免追问/失败时误删 */
  private stalePlan: Plan | null = null;

  @Trace todayISO: string = '';
  @Trace llm: LlmConfig = { baseUrl: KEY_DEFAULT_BASE_URL, apiKey: '', model: KEY_DEFAULT_MODEL };
  @Trace llmLoaded: boolean = false;

  // ---- 首页出发地 / 返程地设置（auto / location / custom） ----
  @Trace originMode: string = 'auto';
  @Trace originPlace: string = '';
  @Trace originLat: number = 0;
  @Trace originLng: number = 0;
  @Trace returnMode: string = 'auto';
  @Trace returnPlace: string = '';
  @Trace returnLat: number = 0;
  @Trace returnLng: number = 0;
  @Trace placeBusy: string = ''; // '' | 'origin' | 'return'
  @Trace placeMessage: string = '';

  // ---- Agent 主流程 ----
  @Trace phase: string = 'idle'; // idle | working | clarifying | done | infeasible
  @Trace inputText: string = '';
  @Trace intent: IntentResult | null = null;
  @Trace constraints: TripConstraints | null = null;
  @Trace plan: Plan | null = null;
  @Trace feasibility: Feasibility | null = null;
  @Trace traceList: AgentTrace[] = [];
  @Trace usedLlm: boolean = false;
  @Trace degradeReason: string = '';
  @Trace restoredFromDisk: boolean = false;

  // ---- 重规划 ----
  @Trace replanVisible: boolean = false;
  @Trace replanOptions: ReplanOption[] = [];
  @Trace replanTrace: AgentTrace[] = [];

  // ---- 在原有方案上调整约束 ----
  @Trace editVisible: boolean = false;
  @Trace editMessage: string = '';
  @Trace editPeople: number = 2;
  @Trace editBudget: number = 200;
  @Trace editStartMin: number = 540;
  @Trace editEndMin: number = 1080;
  /** 弹层里勾选的同行偏好（含「不辣」，应用时拆分到 dietary / preferences） */
  @Trace editPrefs: string[] = [];

  // ---- 现场校准（早到 / 晚到） ----
  @Trace calibrateVisible: boolean = false;
  @Trace calibrateBusy: boolean = false;
  @Trace calibrateMessage: string = '';
  /** 演示用行程时钟锚点：非行程当天时，以「开始行程」时刻为 计划出发时间 推算“现在” */
  private tripStartedAtMs: number = 0;

  // ---- 同行分享 / 导入 ----
  @Trace shareCode: string = '';
  @Trace importText: string = '';
  @Trace importMessage: string = '';
  @Trace shareBusy: boolean = false;

  // ---- 系统能力状态 ----
  @Trace calendarBusy: boolean = false;
  @Trace activeTrip: boolean = false;
  @Trace trackingMode: string = 'none'; // none | gps | mock | denied
  @Trace trackingMessage: string = '';
  @Trace lastGeo: GeoPoint | null = null;
  @Trace distanceToNextKm: number = -1;
  @Trace progressText: string = '';

  // ---- 提示 ----
  @Trace notice: string = '';
  @Trace noticeSeq: number = 0;
  @Trace syncMessage: string = '';

  // ---- LLM 配置测试 ----
  @Trace llmTesting: boolean = false;
  @Trace llmTestMessage: string = '';
  @Trace llmTestOk: boolean = false;

  // ==================== 初始化 ====================

  async init(context: common.UIAbilityContext): Promise<void> {
    this.ctx = context;
    this.todayISO = toISO(new Date());
    const base = await SystemServices.getString(context, KEY_LLM_BASE_URL, KEY_DEFAULT_BASE_URL);
    const key = await SystemServices.getString(context, KEY_LLM_API_KEY, '');
    const model = await SystemServices.getString(context, KEY_LLM_MODEL, KEY_DEFAULT_MODEL);
    this.llm = { baseUrl: base, apiKey: key, model: model };
    this.llmLoaded = true;

    // 恢复首页设置的出发地 / 返程地（定位或自定义）
    const placeJson = await SystemServices.getString(context, KEY_PLACE_PREFS, '');
    if (placeJson.length > 0) {
      try {
        const p = JSON.parse(placeJson) as PlaceSelection;
        this.originMode = cleanPlaceMode(p.originMode);
        this.originPlace = cleanPlaceText(p.originName);
        this.originLat = validCoord(p.originLat, p.originLng) ? p.originLat : 0;
        this.originLng = validCoord(p.originLat, p.originLng) ? p.originLng : 0;
        this.returnMode = cleanPlaceMode(p.returnMode);
        this.returnPlace = cleanPlaceText(p.returnName);
        this.returnLat = validCoord(p.returnLat, p.returnLng) ? p.returnLat : 0;
        this.returnLng = validCoord(p.returnLat, p.returnLng) ? p.returnLng : 0;
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'restore place prefs failed');
      }
    }

    // 恢复在线分析得到的未收录目的地与点位（先于行程恢复，保证点位介绍 / 重规划可用）
    const dynJson = await SystemServices.getString(context, KEY_DYNAMIC_BUNDLE, '');
    if (dynJson.length > 0) {
      try {
        const list = JSON.parse(dynJson) as DynamicBundle[];
        if (Array.isArray(list)) {
          for (const b of list) {
            if (b !== null && b !== undefined && b.dest !== undefined && Array.isArray(b.pois)) {
              registerDynamicBundle(b.dest, b.pois);
            }
          }
        }
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'restore dynamic bundles failed');
      }
    }

    // 行程持久化恢复：应用被杀后重新打开可继续上次行程
    const planJson = await SystemServices.getString(context, KEY_LAST_PLAN, '');
    const restored = PlanCodec.decode(planJson);
    if (restored !== null && this.plan === null) {
      this.plan = restored;
      this.restoredFromDisk = true;
      const cJson = await SystemServices.getString(context, KEY_LAST_CONSTRAINTS, '');
      const c = PlanCodec.decodeConstraints(cJson);
      if (c !== null) {
        this.constraints = c;
      }
    }
  }

  // ==================== 提示 ====================

  toast(message: string): void {
    this.notice = message;
    this.noticeSeq = this.noticeSeq + 1;
  }

  // ==================== 导航 ====================

  openPlan(): void {
    if (this.navStack !== null) {
      this.navStack.pushPathByName('plan', null);
    }
  }

  /** 导入同行行程后关闭「同行共享」页并自动进入行程页（避免返回时又落回共享页） */
  private focusPlanAfterImport(): void {
    const stack = this.navStack;
    if (stack === null) {
      return;
    }
    stack.removeByName('share');
    const names = stack.getAllPathName();
    if (names.indexOf('plan') >= 0) {
      stack.popToName('plan');
    } else {
      stack.pushPathByName('plan', null);
    }
  }

  openSettings(): void {
    if (this.navStack !== null) {
      this.navStack.pushPathByName('settings', null);
    }
  }

  goBack(): void {
    if (this.navStack !== null) {
      this.navStack.pop();
    }
  }

  // ==================== LLM 配置 ====================

  async saveLlm(context: common.UIAbilityContext, baseUrl: string, apiKey: string, model: string): Promise<void> {
    let url = baseUrl.trim();
    if (url.length === 0) {
      url = KEY_DEFAULT_BASE_URL;
    }
    const cfg: LlmConfig = { baseUrl: url, apiKey: apiKey.trim(), model: model.trim().length > 0 ? model.trim() : KEY_DEFAULT_MODEL };
    this.llm = cfg;
    this.ctx = context;
    await SystemServices.putString(context, KEY_LLM_BASE_URL, cfg.baseUrl);
    await SystemServices.putString(context, KEY_LLM_API_KEY, cfg.apiKey);
    await SystemServices.putString(context, KEY_LLM_MODEL, cfg.model);
    this.toast(cfg.apiKey.length > 0 ? '已保存在线模型配置（本机首选项）' : '已清空 API Key，将使用离线规则模式');
  }

  async testLlm(cfg: LlmConfig): Promise<void> {
    if (this.llmTesting) {
      return;
    }
    this.llmTesting = true;
    this.llmTestMessage = '正在请求模型…';
    this.llmTestOk = false;
    try {
      if (!LlmService.isConfigured(cfg)) {
        this.llmTestMessage = '请先填写 Base URL、模型名与 API Key';
      } else {
        const reply = await LlmService.testConnection(cfg);
        this.llmTestOk = true;
        this.llmTestMessage = '连接成功，模型回复：' + reply.trim().substring(0, 20);
      }
    } catch (e) {
      const err = e as Error;
      this.llmTestOk = false;
      this.llmTestMessage = '连接失败：' + (err.message !== undefined ? err.message : '未知错误');
    }
    this.llmTesting = false;
  }

  // ==================== 出发地 / 返程地设置 ====================

  private placeSnapshot(): PlaceSelection {
    return {
      originMode: this.originMode,
      originName: this.originPlace,
      originLat: this.originLat,
      originLng: this.originLng,
      returnMode: this.returnMode,
      returnName: this.returnPlace,
      returnLat: this.returnLat,
      returnLng: this.returnLng
    };
  }

  private async persistPlace(): Promise<void> {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    try {
      await SystemServices.putString(context, KEY_PLACE_PREFS, JSON.stringify(this.placeSnapshot()));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'persist place prefs failed');
    }
  }

  /** 首页切换出发地 / 返程地模式；按定位会动态申请权限并反查地名，失败降级为自定义 */
  async setPlaceMode(kind: string, mode: string): Promise<void> {
    if (this.placeBusy.length > 0) {
      return;
    }
    const target = cleanPlaceMode(mode);
    if (target === 'location') {
      await this.locatePlace(kind);
      return;
    }
    if (kind === 'origin') {
      this.originMode = target;
      if (target === 'auto') {
        this.originPlace = '';
        this.originLat = 0;
        this.originLng = 0;
      }
    } else {
      this.returnMode = target;
      if (target === 'auto') {
        this.returnPlace = '';
        this.returnLat = 0;
        this.returnLng = 0;
      }
    }
    this.placeMessage = '';
    await this.persistPlace();
  }

  private async locatePlace(kind: string): Promise<void> {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    this.placeBusy = kind;
    this.placeMessage = '正在获取当前位置…';
    const granted = await SystemServices.requestLocationPermission(context);
    let point: GeoPoint | null = null;
    if (granted) {
      point = await SystemServices.getCurrentLocation();
    }
    const name = point !== null ? await SystemServices.reverseGeocode(point) : '';
    this.placeBusy = '';
    if (!granted || point === null) {
      // 按需求：拒绝定位或定位不可用时降级为手动选择出发地，不阻断规划
      if (kind === 'origin') {
        this.originMode = 'custom';
        this.originLat = 0;
        this.originLng = 0;
        this.placeMessage = (granted ? '定位暂不可用' : '未授予定位权限') + '，已切换为自定义输入出发地';
      } else {
        this.returnMode = 'custom';
        this.returnLat = 0;
        this.returnLng = 0;
        this.placeMessage = (granted ? '定位暂不可用' : '未授予定位权限') + '，已切换为自定义输入返程地';
      }
      this.toast(this.placeMessage);
      await this.persistPlace();
      return;
    }
    const label = name.length > 0 ? name : '当前位置';
    if (kind === 'origin') {
      this.originMode = 'location';
      this.originPlace = label;
      this.originLat = point.lat;
      this.originLng = point.lng;
      this.placeMessage = '已按定位设置出发地：' + label + '（按实际距离估算车程）';
    } else {
      this.returnMode = 'location';
      this.returnPlace = label;
      this.returnLat = point.lat;
      this.returnLng = point.lng;
      this.placeMessage = '已按定位设置返程地：' + label + '（按实际距离估算车程）';
    }
    this.toast(this.placeMessage);
    await this.persistPlace();
  }

  /** 自定义地点文本变更（生成时持久化并写入约束） */
  setPlaceText(kind: string, text: string): void {
    const value = cleanPlaceText(text);
    if (kind === 'origin') {
      this.originPlace = value;
    } else {
      this.returnPlace = value;
    }
  }

  /** 放弃当前追问 / 结果，回到初始输入状态 */
  resetFlow(): void {
    if (this.phase === 'working') {
      return;
    }
    this.phase = 'idle';
    this.intent = null;
    this.constraints = null;
    this.feasibility = null;
    this.traceList = [];
  }

  // ==================== Agent 主流程 ====================

  private keyFor(context: common.UIAbilityContext): void {
    this.ctx = context;
  }

  async generate(context: common.UIAbilityContext, text: string): Promise<void> {
    if (this.phase === 'working') {
      return;
    }
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      this.toast('先说说你的出行想法，比如「周六去古镇，9 点出发，18 点前回，人均 200」');
      return;
    }
    this.keyFor(context);
    // 新需求开始前，结束上一段行程的定位追踪
    if (this.activeTrip) {
      SystemServices.stopLocationWatch();
      this.activeTrip = false;
      this.trackingMode = 'none';
      this.trackingMessage = '';
      this.distanceToNextKm = -1;
      this.progressText = '';
    }
    this.inputText = trimmed;
    this.phase = 'working';
    this.traceList = [];
    this.feasibility = null;
    if (this.plan !== null) {
      this.stalePlan = this.plan;
    }
    this.plan = null;
    this.restoredFromDisk = false;
    this.replanVisible = false;
    this.replanOptions = [];
    this.editVisible = false;
    this.calibrateVisible = false;
    this.shareCode = '';
    this.syncMessage = '';
    this.degradeReason = '';
    try {
      const outcome: AgentPlanOutcome = await AgentService.run(trimmed, this.todayISO, this.llm, this.placeSnapshot());
      await this.persistPlace();
      await this.persistDynamicBundles(context);
      await this.applyOutcome(outcome);
    } catch (e) {
      const err = e as Error;
      this.phase = 'idle';
      this.toast('生成失败：' + (err.message !== undefined ? err.message : '未知错误'));
    }
  }

  /** 新行程落定后，清理被替换旧行程写入的日历事件，避免新旧日程叠加冲突 */
  private async cleanupStalePlan(): Promise<void> {
    const old = this.stalePlan;
    this.stalePlan = null;
    const context = this.ctx;
    if (old !== null && context !== null && old.calendarSynced && old.calendarEventIds.length > 0) {
      await SystemServices.removeCalendarEvents(context, old.calendarEventIds);
    }
  }

  private async applyOutcome(outcome: AgentPlanOutcome): Promise<void> {
    this.traceList = outcome.trace;
    this.usedLlm = outcome.usedLlm;
    this.degradeReason = outcome.degradeReason;
    this.intent = outcome.intent;
    this.constraints = outcome.intent.constraints;
    if (outcome.needFollowUp) {
      this.phase = 'clarifying';
      return;
    }
    await this.cleanupStalePlan();
    if (outcome.plan !== null) {
      this.plan = outcome.plan;
      this.feasibility = null;
      this.phase = 'done';
      this.restoredFromDisk = false;
      this.persistPlan();
      this.openPlan();
      return;
    }
    this.plan = null;
    this.feasibility = outcome.feasibility;
    this.phase = 'infeasible';
    this.openPlan();
  }

  /** 回答 Agent 的追问（目的地 / 出行方式），然后继续规划 */
  async resolveFollowUp(kind: string, value: string): Promise<void> {
    const current = this.intent;
    if (current === null || current.constraints === null) {
      return;
    }
    const c = current.constraints;
    if (kind === 'destination') {
      const dest = getDestination(value);
      if (dest !== undefined) {
        c.destinationId = dest.id;
        c.destinationName = dest.name;
        c.originName = dest.originName;
        applyPlaceSelection(c, this.placeSnapshot());
      }
    } else if (kind === 'transport') {
      c.transport = value === 'drive' ? TransportMode.DRIVE : TransportMode.TRANSIT;
    }
    const sources = current.source;
    this.intent = finalizeIntent(c, sources, this.inputText);
    this.constraints = c;
    if (this.intent.missing.length > 0) {
      return;
    }
    this.phase = 'working';
    try {
      const outcome = await AgentService.planWithConstraints(this.intent, this.llm, this.usedLlm, this.placeSnapshot());
      this.traceList = this.traceList.concat(outcome.trace);
      this.feasibility = null;
      await this.cleanupStalePlan();
      if (outcome.plan !== null) {
        this.plan = outcome.plan;
        this.phase = 'done';
        this.restoredFromDisk = false;
        this.persistPlan();
        this.openPlan();
      } else {
        this.plan = null;
        this.feasibility = outcome.feasibility;
        this.phase = 'infeasible';
        this.openPlan();
      }
    } catch (e) {
      const err = e as Error;
      this.phase = 'clarifying';
      this.toast('继续规划失败：' + (err.message !== undefined ? err.message : '未知错误'));
    }
  }

  // ==================== 重规划 ====================

  startReplan(trigger: DisruptionType): void {
    if (this.plan === null || this.constraints === null) {
      return;
    }
    const outcome = AgentService.replan(this.plan, this.constraints, trigger);
    this.replanOptions = outcome.options;
    this.replanTrace = outcome.trace;
    this.replanVisible = true;
  }

  closeReplan(): void {
    this.replanVisible = false;
    this.replanOptions = [];
    this.replanTrace = [];
  }

  async applyReplan(option: ReplanOption): Promise<void> {
    const cur = this.plan;
    const context = this.ctx;
    if (cur === null || context === null) {
      return;
    }
    const next = option.plan;
    const wasCalendarSynced = cur.calendarSynced;
    const oldEventIds = cur.calendarEventIds.slice();
    const keepPeers = cur.syncedPeers;
    const keepReminder = cur.reminderSet;

    if (wasCalendarSynced && oldEventIds.length > 0) {
      await SystemServices.removeCalendarEvents(context, oldEventIds);
    }
    if (this.activeTrip) {
      SystemServices.stopLocationWatch();
      this.activeTrip = false;
      this.trackingMode = 'none';
      this.trackingMessage = '';
      this.distanceToNextKm = -1;
    }

    // 原地更新：保持响应式对象身份，页面上的时间轴/预算/标题随 @Trace 字段刷新
    cur.assignFrom(next);
    cur.syncedPeers = keepPeers;
    cur.reminderSet = keepReminder;
    cur.calendarSynced = false;
    cur.calendarEventIds = [];
    cur.active = false;
    cur.activeIndex = 0;
    for (const s of cur.stopList) {
      s.arrived = false;
    }
    this.replanVisible = false;
    this.replanOptions = [];
    this.replanTrace = [];
    this.syncMessage = '已通知同行者：新行程生效，旧安排撤回';

    if (wasCalendarSynced) {
      const res = await SystemServices.writePlanToCalendar(context, cur);
      if (res.ok) {
        cur.calendarEventIds = res.eventIds;
        cur.calendarSynced = true;
        this.syncMessage = '已同步：系统日历 ' + dateDisplay(cur.dateISO) + ' 已更新 ' + cur.stopList.length + ' 条，同行者端收到新时间轴';
      } else {
        cur.calendarSynced = false;
        this.syncMessage = '同行者已同步，但日历更新失败：' + res.message;
      }
    }
    if (cur.reminderSet && cur.stopList.length > 0) {
      await SystemServices.publishNotification(1002, '途伴 · 行程已更新',
        '新的下一站：「' + cur.stopList[0].name + '」，' + fmtMin(cur.returnEndMin) + ' 前到家');
    }
    this.persistPlan();
  }

  // ==================== 系统能力动作 ====================

  async writeCalendar(): Promise<void> {
    const plan = this.plan;
    const context = this.ctx;
    if (plan === null || context === null || this.calendarBusy) {
      return;
    }
    if (plan.calendarSynced) {
      this.toast('这个行程已经写入系统日历了，无需重复写入');
      return;
    }
    this.calendarBusy = true;
    const granted = await SystemServices.requestCalendarPermission(context);
    if (!granted) {
      this.calendarBusy = false;
      this.toast('未授予日历读写权限，无法写入日程；可以在系统设置中重新开启');
      return;
    }
    const res = await SystemServices.writePlanToCalendar(context, plan);
    this.calendarBusy = false;
    if (res.ok) {
      plan.calendarEventIds = res.eventIds;
      plan.calendarSynced = true;
      this.toast('已写入系统日历 ' + dateDisplay(plan.dateISO) + ' 共 ' + res.eventIds.length + ' 条日程，每条提前 10 分钟提醒');
      this.persistPlan();
    } else {
      this.toast(res.message);
    }
  }

  /** 清除「途伴」写入系统日历的全部日程（清理历史残留，或演示前一键复位） */
  async clearCalendar(): Promise<void> {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    const granted = await SystemServices.requestCalendarPermission(context);
    if (!granted) {
      this.toast('未授予日历读写权限，无法清理日程；可以在系统设置中重新开启');
      return;
    }
    const res = await SystemServices.clearAppCalendarEvents(context);
    if (!res.ok) {
      this.toast(res.message);
      return;
    }
    if (this.plan !== null && this.plan.calendarSynced) {
      this.plan.calendarEventIds = [];
      this.plan.calendarSynced = false;
      this.persistPlan();
    }
    this.toast(res.message + (res.removed > 0 ? '，可在行程页重新写入当前行程' : ''));
  }

  async publishDepartureReminder(): Promise<void> {
    const plan = this.plan;
    const context = this.ctx;
    if (plan === null || context === null) {
      return;
    }
    const granted = await SystemServices.requestNotification(context);
    if (!granted) {
      this.toast('未开启通知权限，无法发布提醒');
      return;
    }
    const first = plan.stopList.length > 0 ? plan.stopList[0] : null;
    const text = fmtMin(plan.startMin) + ' 从 ' + plan.originName + ' 出发' +
      (first !== null ? '，首站「' + first.name + '」' : '') + '；出发前 30 分钟会再次提醒你检查停车与天气。';
    const ok = await SystemServices.publishNotification(1001, '途伴 · 出发提醒', text);
    if (ok) {
      plan.reminderSet = true;
      this.toast('出发提醒已发布，可在通知中心查看');
      this.persistPlan();
    } else {
      this.toast('通知发布失败，请检查通知权限');
    }
  }

  syncPeers(): void {
    const plan = this.plan;
    if (plan === null) {
      return;
    }
    plan.syncedPeers = 1;
    this.syncMessage = '已同步给同行者「阿哲」：对方看到同一条时间轴（演示：本机模拟同行端）';
    this.persistPlan();
  }

  // ==================== 行程执行：定位与到达提醒 ====================

  private mockOrigin(): GeoPoint {
    const plan = this.plan;
    if (plan !== null) {
      const dest = getDestination(plan.destinationId);
      if (dest !== undefined) {
        return { lat: dest.originLat, lng: dest.originLng, accuracy: 100, fromMock: true };
      }
    }
    return { lat: 30.2741, lng: 120.1551, accuracy: 100, fromMock: true };
  }

  async startTrip(): Promise<void> {
    const plan = this.plan;
    const context = this.ctx;
    if (plan === null || context === null || this.activeTrip) {
      return;
    }
    plan.active = true;
    plan.activeIndex = 0;
    for (const s of plan.stopList) {
      s.arrived = false;
    }
    this.activeTrip = true;
    this.tripStartedAtMs = Date.now();
    this.calibrateMessage = '';
    this.progressText = '行程进行中 · 0 / ' + plan.stopList.length + ' 站已到达';

    await SystemServices.requestNotification(context);
    const granted = await SystemServices.requestLocationPermission(context);
    if (!granted) {
      this.trackingMode = 'denied';
      this.trackingMessage = '未授予定位权限：到达提醒已禁用，行程仍可手动推进';
      this.toast('未授予定位权限，已禁用到达提醒；不影响行程查看');
      this.persistPlan();
      return;
    }
    const started = SystemServices.startLocationWatch((point: GeoPoint) => {
      this.onLocation(point);
    });
    const current = await SystemServices.getCurrentLocation();
    if (started) {
      this.trackingMode = 'gps';
      this.trackingMessage = '定位追踪中：距下一站 500 米内自动触发到达提醒';
      if (current !== null) {
        this.onLocation(current);
      } else {
        this.distanceToNextKm = -1;
      }
    } else {
      this.trackingMode = 'mock';
      this.trackingMessage = '定位服务暂不可用，已切换为模拟定位（演示模式）';
      this.onLocation(current !== null ? current : this.mockOrigin());
    }
    this.persistPlan();
  }

  private onLocation(point: GeoPoint): void {
    const plan = this.plan;
    if (plan === null || !this.activeTrip) {
      return;
    }
    this.lastGeo = point;
    const idx = plan.activeIndex;
    if (idx >= plan.stopList.length) {
      this.distanceToNextKm = -1;
      return;
    }
    const stop = plan.stopList[idx];
    const dist = haversineKm(point.lat, point.lng, stop.lat, stop.lng);
    this.distanceToNextKm = dist;
    if (dist <= 0.5) {
      this.markArrived(stop, idx);
    }
  }

  private markArrived(stop: PlanStop, idx: number): void {
    const plan = this.plan;
    if (plan === null) {
      return;
    }
    stop.arrived = true;
    plan.activeIndex = idx + 1;
    const nextStop = idx + 1 < plan.stopList.length ? plan.stopList[idx + 1] : null;
    this.progressText = '行程进行中 · ' + (idx + 1) + ' / ' + plan.stopList.length + ' 站已到达';
    this.distanceToNextKm = -1;
    const text = nextStop !== null
      ? '你已抵达「' + stop.name + '」，下一站「' + nextStop.name + '」，建议 ' + fmtMin(nextStop.startMin) + ' 前到'
      : '你已抵达「' + stop.name + '」，之后返程，' + fmtMin(plan.returnStartMin) + ' 左右出发回家';
    this.toast('已到达「' + stop.name + '」' + (nextStop !== null ? '，下一站：' + nextStop.name : '，接下来返程'));
    void SystemServices.publishNotification(1003, '途伴 · 到达提醒', text);
    this.persistPlan();
  }

  /** 演示辅助：把当前位置模拟到下一站坐标，触发一次真实的到达判定与通知 */
  simulateArrival(): void {
    const plan = this.plan;
    if (plan === null || !this.activeTrip) {
      return;
    }
    const idx = plan.activeIndex;
    if (idx >= plan.stopList.length) {
      this.toast('所有站点都已到达，可以结束行程了');
      return;
    }
    const stop = plan.stopList[idx];
    // 演示时钟同步推进到该站结束时刻，后续「现场校准」才能体现真实的早到 / 晚到
    this.tripStartedAtMs = Date.now() - Math.max(0, stop.endMin - plan.startMin) * 60000;
    this.onLocation({ lat: stop.lat, lng: stop.lng, accuracy: 8, fromMock: true });
  }

  endTrip(): void {
    const plan = this.plan;
    SystemServices.stopLocationWatch();
    this.activeTrip = false;
    this.trackingMode = 'none';
    this.trackingMessage = '';
    this.distanceToNextKm = -1;
    this.lastGeo = null;
    this.tripStartedAtMs = 0;
    this.calibrateMessage = '';
    this.progressText = '';
    if (plan !== null) {
      plan.active = false;
      this.toast('已结束行程 · 定位回调已释放');
      this.persistPlan();
    }
  }

  /** 页面销毁时释放定位回调，避免内存泄漏与无效耗电 */
  releaseTracking(): void {
    SystemServices.stopLocationWatch();
    if (this.activeTrip) {
      this.activeTrip = false;
      this.trackingMode = 'none';
      this.distanceToNextKm = -1;
      if (this.plan !== null) {
        this.plan.active = false;
      }
    }
  }

  // ==================== 在原有方案上调整（加人 / 预算 / 时间 / 停车 / 忌口） ====================

  openEditSheet(): void {
    const c = this.constraints;
    if (this.plan === null || c === null) {
      return;
    }
    this.editPeople = c.people;
    this.editBudget = c.budgetPerPerson;
    this.editStartMin = c.startMin;
    this.editEndMin = c.endMin;
    this.editPrefs = c.preferences.slice();
    if (c.dietary.indexOf('不辣') >= 0 && this.editPrefs.indexOf('不辣') < 0) {
      this.editPrefs.push('不辣');
    }
    this.editMessage = '';
    this.editVisible = true;
  }

  closeEditSheet(): void {
    this.editVisible = false;
    this.editMessage = '';
  }

  bumpEdit(kind: string, delta: number): void {
    if (kind === 'people') {
      this.editPeople = Math.min(12, Math.max(1, this.editPeople + delta));
    } else if (kind === 'budget') {
      this.editBudget = Math.min(5000, Math.max(20, this.editBudget + delta));
    } else if (kind === 'start') {
      this.editStartMin = Math.min(23 * 60, Math.max(0, this.editStartMin + delta));
      if (this.editEndMin < this.editStartMin + 90) {
        this.editEndMin = Math.min(24 * 60, this.editStartMin + 90);
      }
    } else if (kind === 'end') {
      this.editEndMin = Math.min(24 * 60, Math.max(this.editStartMin + 90, this.editEndMin + delta));
    }
  }

  toggleEditPref(pref: string): void {
    const idx = this.editPrefs.indexOf(pref);
    if (idx >= 0) {
      const next = this.editPrefs.slice();
      next.splice(idx, 1);
      this.editPrefs = next;
    } else {
      this.editPrefs = this.editPrefs.concat([pref]);
    }
  }

  private prefLabels(c: TripConstraints): string[] {
    const list = c.preferences.slice();
    if (c.dietary.indexOf('不辣') >= 0 && list.indexOf('不辣') < 0) {
      list.unshift('不辣');
    }
    return list;
  }

  private describeEdit(oldC: TripConstraints, newC: TripConstraints): string {
    const parts: string[] = [];
    if (newC.people !== oldC.people) {
      parts.push('人数 ' + oldC.people + '→' + newC.people + ' 人');
    }
    if (newC.budgetPerPerson !== oldC.budgetPerPerson) {
      parts.push('人均预算 ¥' + oldC.budgetPerPerson + '→¥' + newC.budgetPerPerson);
    }
    if (newC.startMin !== oldC.startMin || newC.endMin !== oldC.endMin) {
      parts.push('时间 ' + fmtMin(oldC.startMin) + '–' + fmtMin(oldC.endMin) + '→' +
        fmtMin(newC.startMin) + '–' + fmtMin(newC.endMin));
    }
    const oldPrefs = this.prefLabels(oldC);
    const newPrefs = this.prefLabels(newC);
    if (oldPrefs.join('|') !== newPrefs.join('|')) {
      const added: string[] = [];
      const removed: string[] = [];
      for (const p of newPrefs) {
        if (oldPrefs.indexOf(p) < 0) {
          added.push(p);
        }
      }
      for (const p of oldPrefs) {
        if (newPrefs.indexOf(p) < 0) {
          removed.push(p);
        }
      }
      const seg: string[] = [];
      if (added.length > 0) {
        seg.push('新增偏好：' + added.join('、'));
      }
      if (removed.length > 0) {
        seg.push('取消偏好：' + removed.join('、'));
      }
      parts.push(seg.join('，'));
    }
    return parts.length > 0 ? parts.join(' · ') : '参数未变';
  }

  /** 在原方案上按新约束就地调整，并同步更新日历 / 提醒 / 同行者 */
  async applyEdit(): Promise<void> {
    const cur = this.plan;
    const oldC = this.constraints;
    const context = this.ctx;
    if (cur === null || oldC === null || context === null) {
      return;
    }
    if (this.editEndMin <= this.editStartMin + 60) {
      this.editMessage = '返程时间需晚于出发时间至少 1 小时';
      return;
    }
    const newC: TripConstraints = {
      destinationId: oldC.destinationId,
      destinationName: oldC.destinationName,
      dateISO: oldC.dateISO,
      dateLabel: oldC.dateLabel,
      startMin: this.editStartMin,
      endMin: this.editEndMin,
      budgetPerPerson: this.editBudget,
      people: this.editPeople,
      dietary: this.editPrefs.indexOf('不辣') >= 0 ? ['不辣'] : [],
      needParking: oldC.needParking,
      preferences: this.editPrefs.filter((p: string) => p !== '不辣'),
      transport: oldC.transport,
      originName: oldC.originName,
      returnName: oldC.returnName,
      originLat: oldC.originLat,
      originLng: oldC.originLng,
      returnLat: oldC.returnLat,
      returnLng: oldC.returnLng,
      rawText: oldC.rawText
    };
    const res: PlanEditResult = editPlanWithConstraints(cur, oldC, newC);
    if (res.plan === null) {
      this.editMessage = res.feasibility.conflicts.join('；') +
        (res.feasibility.suggestions.length > 0 ? '。建议：' + res.feasibility.suggestions.join('；') : '');
      return;
    }
    const wasSynced = cur.calendarSynced;
    const oldIds = cur.calendarEventIds.slice();
    const keepPeers = cur.syncedPeers;
    const keepReminder = cur.reminderSet;
    const wasActive = cur.active;
    const prefix = cur.activeIndex;
    if (wasSynced && oldIds.length > 0) {
      await SystemServices.removeCalendarEvents(context, oldIds);
    }
    const oldTotal = cur.totalCostPerPerson;
    cur.assignFrom(res.plan);
    cur.active = wasActive;
    cur.activeIndex = prefix;
    cur.syncedPeers = keepPeers;
    cur.reminderSet = keepReminder;
    cur.calendarSynced = false;
    cur.calendarEventIds = [];
    this.constraints = newC;
    this.intent = finalizeIntent(newC, 'edit', newC.rawText);
    this.editVisible = false;
    this.editMessage = '';

    const diffText = this.describeEdit(oldC, newC);
    const arrivedCount = cur.stopList.filter((s: PlanStop) => s.arrived).length;
    if (wasActive) {
      this.progressText = '行程进行中 · ' + arrivedCount + ' / ' + cur.stopList.length + ' 站已到达';
    }
    const detail = diffText + ' → 保留 ' + res.keptCount + ' 站' +
      (res.replaced > 0 ? '，按偏好替换 ' + res.replaced + ' 站' : '') +
      (res.dropped > 0 ? '，舍去 ' + res.dropped + ' 站' : '') +
      ' · 人均 ¥' + oldTotal + '→¥' + cur.totalCostPerPerson + '（预算 ¥' + cur.budgetPerPerson + '）';
    this.traceList = this.traceList.concat([{
      step: 'edit', label: '调整方案 · 原方案上修改', detail: detail, status: 'done', ms: 0
    }]);
    this.syncMessage = '已按新条件调整：' + detail + (keepPeers > 0 ? '；同行者端已同步' : '');
    if (wasSynced) {
      const wr = await SystemServices.writePlanToCalendar(context, cur);
      if (wr.ok) {
        cur.calendarEventIds = wr.eventIds;
        cur.calendarSynced = true;
        this.syncMessage = this.syncMessage + '；系统日历已更新 ' + dateDisplay(cur.dateISO) + ' 共 ' + wr.eventIds.length + ' 条';
      } else {
        cur.calendarSynced = false;
        this.syncMessage = this.syncMessage + '；但日历更新失败：' + wr.message;
      }
    }
    if (cur.reminderSet && cur.stopList.length > 0) {
      await SystemServices.publishNotification(1002, '途伴 · 行程已调整',
        '下一站：「' + cur.stopList[0].name + '」，' + fmtMin(cur.returnEndMin) + ' 前到家');
    }
    this.persistPlan();
    this.toast('已调整方案：' + diffText + '（v' + cur.revision + '）');
  }

  // ==================== 现场校准（早到 / 晚到） ====================

  openCalibrateSheet(): void {
    if (this.plan === null || this.constraints === null) {
      return;
    }
    if (!this.activeTrip) {
      this.toast('先点「开始行程」，再按定位或当前时刻校准时间轴');
      return;
    }
    this.calibrateMessage = '';
    this.calibrateVisible = true;
  }

  closeCalibrateSheet(): void {
    this.calibrateVisible = false;
  }

  /** 行程“当前时刻”：行程当天用真实时钟；非当天（演示 / 提前查看）用开始行程时刻锚定 */
  private virtualNowMin(): number {
    const plan = this.plan;
    if (plan === null) {
      return 540;
    }
    const d = new Date();
    const real = d.getHours() * 60 + d.getMinutes();
    if (this.todayISO === plan.dateISO && real >= plan.startMin - 5 && real <= plan.endMin + 120) {
      return real;
    }
    if (this.tripStartedAtMs > 0) {
      return plan.startMin + Math.floor((Date.now() - this.tripStartedAtMs) / 60000);
    }
    return plan.startMin;
  }

  /**
   * 现场校准：可先用定位判断是否已到下一站并估算接驳时间，
   * 再按当前时刻重排剩余时间轴。offsetMin 为演示 / 手动微调（正数=晚到，负数=早到）。
   */
  async calibrate(useLocation: boolean, offsetMin: number = 0): Promise<void> {
    const cur = this.plan;
    const c = this.constraints;
    const context = this.ctx;
    if (cur === null || c === null || context === null || !this.activeTrip || this.calibrateBusy) {
      return;
    }
    this.calibrateBusy = true;
    const startedAt = Date.now();
    let geo: GeoPoint | null = null;
    let geoNote = '';
    let newlyArrivedName = '';
    let prefix = 0;
    while (prefix < cur.stopList.length && cur.stopList[prefix].arrived) {
      prefix++;
    }
    let transitMin = 0;

    if (useLocation) {
      const granted = await SystemServices.requestLocationPermission(context);
      if (granted) {
        geo = await SystemServices.getCurrentLocation();
      }
      if (geo === null) {
        geoNote = '定位不可用，按当前时刻校准';
      }
    }

    if (prefix < cur.stopList.length) {
      const next = cur.stopList[prefix];
      const dest = getDestination(c.destinationId);
      let usedGeoTransit = false;
      if (geo !== null && dest !== undefined) {
        const distCenter = haversineKm(geo.lat, geo.lng, dest.centerLat, dest.centerLng);
        if (distCenter <= 25) {
          const distNext = haversineKm(geo.lat, geo.lng, next.lat, next.lng);
          if (distNext <= 0.5) {
            // 定位显示已在下一站范围内：直接判定到达并推进一站
            newlyArrivedName = next.name;
            prefix++;
            geoNote = '定位显示已抵达「' + next.name + '」';
            // 到站后继续按「从该站到下一站」的计划转场时间衔接
            usedGeoTransit = false;
          } else {
            transitMin = Math.max(3, Math.min(90, Math.round(distNext * 2)));
            geoNote = '定位距「' + next.name + '」' + fmtDistance(distNext) + '，预计 ' + transitMin + ' 分钟到达';
            usedGeoTransit = true;
          }
        } else if (geoNote.length === 0) {
          geoNote = '当前不在目的地周边，按计划路程与时刻校准';
        }
      }
      if (prefix < cur.stopList.length && !usedGeoTransit) {
        if (prefix === 0) {
          transitMin = dest !== undefined ? travelMinutes(c, dest) : cur.outboundMin;
        } else {
          transitMin = estimateTransit(cur.stopList[prefix - 1].zone, cur.stopList[prefix].zone);
        }
      }
    }

    const nowMin = this.virtualNowMin() + offsetMin;
    const readyMin = prefix >= cur.stopList.length ? nowMin : nowMin + transitMin;
    const res: RecalibrateResult = recalibrateFrom(cur, c, prefix, readyMin, nowMin);
    if (res.plan === null) {
      this.calibrateBusy = false;
      this.calibrateMessage = res.feasibility.conflicts[0];
      this.toast(this.calibrateMessage);
      return;
    }

    const wasSynced = cur.calendarSynced;
    const oldIds = cur.calendarEventIds.slice();
    const keepPeers = cur.syncedPeers;
    const keepReminder = cur.reminderSet;
    if (wasSynced && oldIds.length > 0) {
      await SystemServices.removeCalendarEvents(context, oldIds);
    }
    const oldRevision = cur.revision;
    cur.assignFrom(res.plan);
    cur.active = true;
    cur.activeIndex = res.activeIndex;
    cur.syncedPeers = keepPeers;
    cur.reminderSet = keepReminder;
    cur.calendarSynced = false;
    cur.calendarEventIds = [];
    // 保留现实校准前的在线解读来源无意义，summaryBy 已为 local
    const arrivedCount = cur.stopList.filter((s: PlanStop) => s.arrived).length;
    this.progressText = '行程进行中 · ' + arrivedCount + ' / ' + cur.stopList.length + ' 站已到达';

    let changeText: string;
    if (res.shiftMin > 2) {
      changeText = '晚到约 ' + res.shiftMin + ' 分钟，后续已顺延';
    } else if (res.shiftMin < -2) {
      changeText = '早到约 ' + (-res.shiftMin) + ' 分钟，后续已前移';
    } else {
      changeText = '进度与原计划一致';
    }
    if (res.dropped > 0) {
      changeText = changeText + '，舍去 ' + res.dropped + ' 站';
    }
    if (res.deltaMin !== 0) {
      changeText = changeText + '；预计到家 ' + fmtMin(cur.returnEndMin) +
        (res.deltaMin > 0 ? '（晚 ' + res.deltaMin + ' 分）' : '（早 ' + (-res.deltaMin) + ' 分）');
    }
    const head = (newlyArrivedName.length > 0 ? '已到达「' + newlyArrivedName + '」 · ' : '') +
      (geoNote.length > 0 ? geoNote + ' · ' : '');
    const detail = head + '当前 ' + fmtMin(nowMin) + (offsetMin !== 0 ?
      '（' + (offsetMin > 0 ? '模拟晚到 ' : '模拟早到 ') + Math.abs(offsetMin) + ' 分钟）' : '') +
      ' · ' + changeText;
    this.traceList = this.traceList.concat([{
      step: 'calibrate', label: useLocation ? '现场校准 · 获取定位' : '现场校准 · 时间',
      detail: detail, status: 'done', ms: Date.now() - startedAt
    }]);
    this.calibrateMessage = detail;
    this.syncMessage = '现场校准（v' + cur.revision + '）：' + changeText +
      (keepPeers > 0 ? '；同行者端已同步' : '') +
      (wasSynced ? '；系统日历时间轴已更新' : '；未写入日历，可在本页随时写入');

    if (wasSynced) {
      const wr = await SystemServices.writePlanToCalendar(context, cur);
      if (wr.ok) {
        cur.calendarEventIds = wr.eventIds;
        cur.calendarSynced = true;
      } else {
        cur.calendarSynced = false;
        this.syncMessage = this.syncMessage + '（日历更新失败：' + wr.message + '）';
      }
    }
    if (cur.reminderSet && cur.stopList.length > 0) {
      const nextPending = res.activeIndex < cur.stopList.length ? cur.stopList[res.activeIndex] : null;
      await SystemServices.publishNotification(1002, '途伴 · 时间轴已校准',
        nextPending !== null
          ? '下一站「' + nextPending.name + '」建议 ' + fmtMin(nextPending.startMin) + ' 前到，' + fmtMin(cur.returnEndMin) + ' 前到家'
          : '所有站点已完成，' + fmtMin(cur.returnEndMin) + ' 前到家');
    }
    this.persistPlan();
    this.calibrateVisible = false;
    const toastMsg = '现场校准完成（v' + oldRevision + '→v' + cur.revision + '）：' + changeText;
    this.toast(toastMsg);
    this.calibrateBusy = false;
  }

  // ==================== 同行分享 / 导入（分享口令） ====================

  /** 用当前方案生成同行分享口令（只含约束与时间轴，不含 API Key） */
  private buildShareCode(): string {
    const p = this.plan;
    const c = this.constraints;
    if (p === null || c === null) {
      return '';
    }
    try {
      return ShareCodec.encode(p, c);
    } catch (e) {
      return '';
    }
  }

  refreshShareCode(): void {
    this.shareCode = this.buildShareCode();
  }

  openSharePage(): void {
    this.refreshShareCode();
    this.importMessage = '';
    if (this.navStack !== null) {
      this.navStack.pushPathByName('share', null);
    }
  }

  async copyShareCode(): Promise<void> {
    const code = this.shareCode.length > 0 ? this.shareCode : this.buildShareCode();
    if (code.length === 0) {
      this.toast('当前没有可分享的行程，先生成一份行程');
      return;
    }
    this.shareCode = code;
    const ok = SystemServices.copyText(code);
    const context = this.ctx;
    if (context !== null) {
      // 记录最近一次复制的口令，便于找回刚复制的内容
      await SystemServices.putString(context, KEY_LAST_SHARE_CODE, code);
    }
    const plan = this.plan;
    if (plan !== null) {
      if (plan.syncedPeers === 0) {
        plan.syncedPeers = 1;
      }
      this.syncMessage = '分享口令已复制：发给同行者，对方在途伴「同行共享」粘贴导入即可看到同一份时间轴';
      this.persistPlan();
    }
    this.toast(ok ? '分享口令已复制到剪贴板' : '写入剪贴板失败，请长按口令文本手动复制');
  }

  /** 尝试从系统剪贴板读取并导入；系统限制读取时给出明确的手动粘贴提示 */
  async importFromClipboard(): Promise<void> {
    const text = await SystemServices.readClipboardText();
    if (text.trim().length === 0) {
      this.importMessage = '系统未允许读取剪贴板：请长按上方输入框粘贴同行者的 TUBAN1. 口令';
      this.toast('未能读取剪贴板，请手动粘贴口令');
      return;
    }
    this.importText = text.trim();
    await this.importShareText(this.importText);
  }

  /** 导入口令文本：还原行程与约束，替换当前方案并清理旧日历 */
  async importShareText(raw: string): Promise<void> {
    if (this.shareBusy) {
      return;
    }
    const text = raw.trim();
    if (text.length === 0) {
      this.importMessage = '请先粘贴同行者发来的分享口令（以 TUBAN1. 开头）';
      return;
    }
    const parsed = ShareCodec.decode(text);
    if (parsed === null) {
      this.importMessage = '口令格式不正确或内容不完整，请确认复制了完整的 TUBAN1. 开头口令';
      return;
    }
    const context = this.ctx;
    if (context === null) {
      return;
    }
    this.shareBusy = true;
    try {
      if (this.activeTrip) {
        SystemServices.stopLocationWatch();
        this.activeTrip = false;
        this.trackingMode = 'none';
        this.trackingMessage = '';
        this.distanceToNextKm = -1;
        this.lastGeo = null;
        this.progressText = '';
        this.tripStartedAtMs = 0;
      }
      const old = this.plan;
      if (old !== null && old.calendarSynced && old.calendarEventIds.length > 0) {
        await SystemServices.removeCalendarEvents(context, old.calendarEventIds);
      }
      const c = parsed.constraints;
      const p = parsed.plan;
      p.calendarSynced = false;
      p.calendarEventIds = [];
      p.reminderSet = false;
      p.active = false;
      p.activeIndex = 0;
      p.syncedPeers = 1;
      for (const s of p.stopList) {
        s.arrived = false;
      }
      this.plan = p;
      this.constraints = c;
      this.intent = finalizeIntent(c, 'share', c.rawText);
      this.usedLlm = p.generatedBy === 'llm';
      this.degradeReason = '';
      this.feasibility = null;
      this.phase = 'done';
      this.restoredFromDisk = false;
      this.replanVisible = false;
      this.replanOptions = [];
      this.editVisible = false;
      this.calibrateVisible = false;
      this.shareCode = '';
      this.traceList = [
        {
          step: 'import', label: '导入同行口令',
          detail: '来自同行者分享：' + c.destinationName + ' · ' + dateDisplay(c.dateISO) + ' · ' +
            fmtMin(c.startMin) + '–' + fmtMin(c.endMin) + ' · ' + c.people + ' 人',
          status: 'done', ms: 0
        },
        {
          step: 'decode', label: '还原行程时间轴',
          detail: p.stopList.length + ' 站 · 人均 ¥' + p.totalCostPerPerson + '（预算 ¥' + p.budgetPerPerson +
            '）· 可直接写入日历或继续调整',
          status: 'done', ms: 0
        }
      ];
      this.syncMessage = '已导入同行者分享的行程（' + dateDisplay(p.dateISO) + ' · ' + p.stopList.length +
        ' 站）；本机可直接写入日历，调整方案后会再次生成新口令分享';
      this.importMessage = '导入成功：' + p.title + '（' + p.stopList.length + ' 站）';
      this.shareCode = this.buildShareCode();
      this.persistPlan();
      await this.persistDynamicBundles(context);
      this.toast('已导入同行者行程：' + p.title);
      this.focusPlanAfterImport();
    } catch (e) {
      const err = e as Error;
      this.importMessage = '导入失败：' + (err.message !== undefined ? err.message : '未知错误');
    }
    this.shareBusy = false;
  }

  /** 把在线分析得到的动态目的地与点位写入首选项（含追问阶段，重启后仍可继续） */
  private async persistDynamicBundles(context: common.UIAbilityContext): Promise<void> {
    const list = getAllDynamicBundles();
    if (list.length === 0) {
      return;
    }
    try {
      await SystemServices.putString(context, KEY_DYNAMIC_BUNDLE, JSON.stringify(list));
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'persistDynamicBundles failed: %{public}s', err.message);
    }
  }

  // ==================== 持久化 ====================

  private persistPlan(): void {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    const plan = this.plan;
    if (plan === null) {
      return;
    }
    try {
      void SystemServices.putString(context, KEY_LAST_PLAN, PlanCodec.encode(plan));
      if (this.constraints !== null) {
        void SystemServices.putString(context, KEY_LAST_CONSTRAINTS, PlanCodec.encodeConstraints(this.constraints));
      }
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'persistPlan failed: %{public}s', err.message);
    }
  }

  /** 首页上"继续上次行程"时调用 */
  continueSavedPlan(): void {
    if (this.plan !== null) {
      this.openPlan();
    }
  }

  /** 用于展示：当前时间字符串（仅调试） */
  nowLabel(): string {
    const d = new Date();
    return pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  }
}
