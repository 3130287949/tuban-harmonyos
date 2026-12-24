import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AgentTrace,
  DisruptionType,
  Feasibility,
  GeoPoint,
  IntentResult,
  LlmConfig,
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
import {
  KEY_DEFAULT_BASE_URL,
  KEY_DEFAULT_MODEL,
  KEY_LAST_CONSTRAINTS,
  KEY_LAST_PLAN,
  KEY_LLM_API_KEY,
  KEY_LLM_BASE_URL,
  KEY_LLM_MODEL,
  SystemServices
} from '../service/SystemServices';
import { getDestination } from '../data/PoiData';
import { dateDisplay, fmtMin, haversineKm, pad2, toISO } from '../utils/TimeUtil';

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
    this.syncMessage = '';
    this.degradeReason = '';
    try {
      const outcome: AgentPlanOutcome = await AgentService.run(trimmed, this.todayISO, this.llm);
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
      const outcome = await AgentService.planWithConstraints(this.intent, this.llm, this.usedLlm);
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
