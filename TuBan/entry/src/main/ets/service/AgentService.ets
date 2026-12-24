import {
  AgentTrace,
  ChatMessage,
  DestinationInfo,
  Feasibility,
  IntentResult,
  LlmConfig,
  Plan,
  PlaceSelection,
  PlanStop,
  ReplanOption,
  TripConstraints,
  TransportMode,
  DisruptionType,
  PoiType,
  PREF_OPTIONS
} from '../model/Models';
import { getDestination, getPoisByDestination, matchDestination, registerDynamicBundle } from '../data/PoiData';
import { finalizeIntent, offlineParse } from './OfflineParser';
import { LlmService } from './LlmService';
import { PoiDiscovery } from './PoiDiscovery';
import { buildPlan, buildReplanOptions, legKm, returnTravelMinutes, travelCostPerPerson, travelMinutes } from './ItinerarySolver';
import { applyPlaceSelection, defaultPlaceSelection } from './PlaceUtil';
import { dateDisplay, explicitDateLabel, extractExplicitDateISO, resolveDateISO, weekdayCN, fmtMin } from '../utils/TimeUtil';

/** LLM 返回的结构化意图 DTO（全部字段可选，需逐项校验后合并） */
interface LlmIntentDto {
  destination?: string;
  dateLabel?: string;
  startTime?: string;
  endTime?: string;
  budgetPerPerson?: number;
  people?: number;
  dietary?: string[];
  needParking?: boolean;
  preferences?: string[];
  transport?: string;
  missing?: string[];
  followUp?: string;
}

export interface AgentPlanOutcome {
  intent: IntentResult;
  plan: Plan | null;
  feasibility: Feasibility;
  trace: AgentTrace[];
  /** 是否使用了在线 LLM */
  usedLlm: boolean;
  /** 降级原因（空串表示未降级） */
  degradeReason: string;
  /** 是否需要追问 */
  needFollowUp: boolean;
}

export interface AgentReplanOutcome {
  options: ReplanOption[];
  trace: AgentTrace[];
}

const INTENT_SYSTEM_PROMPT: string =
  '你是「途伴」App 的意图解析器，把用户的短途出行口语需求解析成结构化约束。只输出一个 JSON 对象，不要输出任何解释或 Markdown。\n' +
  'JSON 字段：\n' +
  '- destination: string，目的地名称（如"青溪古镇"）\n' +
  '- dateLabel: 相对日期填 "今天"|"明天"|"后天"|"周一".."周日"|"下周一".."下周日"|"周末" 之一；用户明确说出具体月日（如"1月1日""2027-01-01""元旦"）时不要填 dateLabel，由本地日期解析为准\n' +
  '- startTime: "HH:mm"，出发时间，24 小时制\n' +
  '- endTime: "HH:mm"，最晚到家的时间\n' +
  '- budgetPerPerson: number，人均预算（元）\n' +
  '- people: number，同行人数\n' +
  '- dietary: string[]，忌口，如 ["不辣"]\n' +
  '- needParking: boolean，是否要求停车位\n' +
  '- preferences: string[]，同行偏好，可多选，取值仅限 "少走路"|"亲子友好"|"室内优先"|"拍照出片"|"少排队"|"省钱优先"|"慢节奏"，未提及给 []\n' +
  '- transport: "drive"（自驾）| "transit"（公共交通）| "unknown"\n' +
  '- missing: string[]，缺失且影响规划的关键项，取值 "destination" / "transport"\n' +
  '- followUp: string，需要向用户追问的一句话，没有缺失则为空串\n' +
  '规则：用户没有提到的字段不要编造；时间缺失按 09:00 出发、18:00 前返回；预算缺失按 200；人数缺失按 2；' +
  '出行方式未提及必须填 "unknown"；不要追问预算、人数等有默认值的字段。\n' +
  '示例输入：周日 2 人自驾去白鹭湾艺术村，10 点出发，17 点前到家，人均 150，要能停车，朋友不吃辣\n' +
  '示例输出：{"destination":"白鹭湾艺术村","dateLabel":"周日","startTime":"10:00","endTime":"17:00","budgetPerPerson":150,"people":2,"dietary":["不辣"],"needParking":true,"preferences":["室内优先"],"transport":"drive","missing":[],"followUp":""}\n' +
  '示例输入：周六去古镇，9 点出发，18 点前回，人均 200，要能停车，阿哲不吃辣\n' +
  '示例输出：{"destination":"青溪古镇","dateLabel":"周六","startTime":"09:00","endTime":"18:00","budgetPerPerson":200,"people":2,"dietary":["不辣"],"needParking":true,"preferences":["少走路"],"transport":"unknown","missing":["transport"],"followUp":"从杭州·城西过去约 70 分钟车程，打算自驾还是公共交通？"}\n' +
  '示例输入：1月1日2人自驾去乌镇，9点出发，18点前回，人均250，要不辣\n' +
  '示例输出：{"destination":"乌镇","dateLabel":"","startTime":"09:00","endTime":"18:00","budgetPerPerson":250,"people":2,"dietary":["不辣"],"needParking":false,"preferences":[],"transport":"drive","missing":[],"followUp":""}';

const SUMMARY_SYSTEM_PROMPT: string =
  '你是「途伴」的行程讲解员。根据用户约束与行程数据，用两句话（合计不超过 80 字）说明：①时间节奏如何安排；' +
  '②如何照顾了忌口、停车与预算。只能引用给定数据，不得编造店名、价格、时间。直接输出正文，不要标题、序号或 Markdown。';

/** 解析 "HH:mm" 字符串 */
function parseClockText(text: string): number {
  const m = text.match(/^(\d{1,2})[:：](\d{1,2})$/);
  if (m === null) {
    return -1;
  }
  const h = parseInt(m[1]);
  const minute = parseInt(m[2]);
  if (h > 23 || minute > 59) {
    return -1;
  }
  return h * 60 + minute;
}

function normalizeRange(c: TripConstraints): void {
  if (c.startMin < 0 || c.startMin >= 1440) {
    c.startMin = 540;
  }
  if (c.endMin > 1440) {
    c.endMin = 1440;
  }
  if (c.endMin <= c.startMin + 60) {
    c.endMin = Math.min(c.startMin + 540, 23 * 60 + 30);
  }
}

/** 合并 LLM 的结构化结果与离线解析基线（离线结果保证不出现空字段） */
function mergeLlmIntent(base: IntentResult, dto: LlmIntentDto, text: string, todayISO: string): IntentResult {
  const c = base.constraints;

  if (typeof dto.destination === 'string' && dto.destination.trim().length > 0) {
    const matched: DestinationInfo | undefined = matchDestination(dto.destination);
    if (matched !== undefined) {
      c.destinationId = matched.id;
      c.destinationName = matched.name;
      c.originName = matched.originName;
    } else {
      c.destinationId = '';
      c.destinationName = dto.destination.trim();
    }
  }

  // 用户明确说出的具体日期以本地解析为准，避免 LLM 把「1月1日」误读成「明天/周六」
  const explicitISO = extractExplicitDateISO(text, todayISO);
  if (explicitISO.length > 0) {
    c.dateISO = explicitISO;
    c.dateLabel = explicitDateLabel(explicitISO);
  } else if (typeof dto.dateLabel === 'string' && dto.dateLabel.length > 0) {
    const label = dto.dateLabel.trim();
    if (/今天|明日|明天|后天|大后天|周末|(?:周|星期|礼拜)\s*[一二三四五六日天]/.test(label)) {
      const iso = resolveDateISO(label, todayISO);
      c.dateISO = iso;
      c.dateLabel = weekdayCN(iso);
    }
  }

  if (typeof dto.startTime === 'string') {
    const v = parseClockText(dto.startTime);
    if (v >= 0) {
      c.startMin = v;
    }
  }
  if (typeof dto.endTime === 'string') {
    const v = parseClockText(dto.endTime);
    if (v >= 0) {
      c.endMin = v;
    }
  }
  if (typeof dto.budgetPerPerson === 'number' && dto.budgetPerPerson >= 20 && dto.budgetPerPerson <= 5000) {
    c.budgetPerPerson = Math.round(dto.budgetPerPerson);
  }
  if (typeof dto.people === 'number' && dto.people >= 1 && dto.people <= 12) {
    c.people = Math.round(dto.people);
  }
  if (Array.isArray(dto.dietary)) {
    const list: string[] = [];
    for (const item of dto.dietary) {
      if (typeof item === 'string' && item.trim().length > 0 && item.trim().length <= 8) {
        const value = item.trim();
        if (list.indexOf(value) < 0 && list.length < 5) {
          list.push(value);
        }
      }
    }
    c.dietary = list;
  }
  if (typeof dto.needParking === 'boolean') {
    c.needParking = dto.needParking;
  }
  if (Array.isArray(dto.preferences)) {
    const list: string[] = [];
    for (const item of dto.preferences) {
      if (typeof item === 'string' && PREF_OPTIONS.indexOf(item) >= 0 &&
        item !== '不辣' && list.indexOf(item) < 0) {
        list.push(item);
      }
    }
    c.preferences = list;
  }
  if (typeof dto.transport === 'string') {
    if (dto.transport === 'drive') {
      c.transport = TransportMode.DRIVE;
    } else if (dto.transport === 'transit') {
      c.transport = TransportMode.TRANSIT;
    } else {
      c.transport = TransportMode.UNKNOWN;
    }
  }
  normalizeRange(c);
  c.rawText = text;
  return finalizeIntent(c, 'llm', text);
}

/** 约束的紧凑摘要（用于轨迹与调试） */
function describeConstraints(c: TripConstraints): string {
  const transport = c.transport === TransportMode.DRIVE ? '自驾' :
    (c.transport === TransportMode.TRANSIT ? '公共交通' : '未定');
  const parts: string[] = [
    c.destinationName,
    dateDisplay(c.dateISO),
    fmtMin(c.startMin) + '–' + fmtMin(c.endMin),
    '人均 ¥' + c.budgetPerPerson,
    c.people + ' 人',
    transport
  ];
  if (c.dietary.length > 0) {
    parts.push(c.dietary.join('/'));
  }
  if (c.needParking) {
    parts.push('需停车');
  }
  if (c.preferences.length > 0) {
    parts.push(c.preferences.join('/'));
  }
  return parts.join(' · ');
}

function makeTrace(step: string, label: string, detail: string, status: string, ms: number): AgentTrace {
  return { step: step, label: label, detail: detail, status: status, ms: ms };
}

/**
 * Agent 主链路：意图识别 → 约束抽取（含追问判定）→ 工具调用（POI 检索 / 耗时估算 / 时间窗求解）→ 结果呈现。
 */
export class AgentService {
  /** 第一步：理解需求（LLM 优先，失败自动降级到本地规则） */
  static async understand(text: string, todayISO: string, config: LlmConfig,
    place: PlaceSelection = defaultPlaceSelection()): Promise<AgentPlanOutcome> {
    const trace: AgentTrace[] = [];
    const t0: number = Date.now();
    const offline = offlineParse(text, todayISO);

    let intent: IntentResult = offline;
    let usedLlm = false;
    let degradeReason = '';

    if (LlmService.isConfigured(config)) {
      const messages: ChatMessage[] = [
        { role: 'system', content: INTENT_SYSTEM_PROMPT + '\n今天是 ' + todayISO + '。' },
        { role: 'user', content: '用户输入：' + text }
      ];
      try {
        const raw = await LlmService.chat(config, messages, 0.1, { disableThinking: true });
        const dto = JSON.parse(LlmService.extractJson(raw)) as LlmIntentDto;
        intent = mergeLlmIntent(offline, dto, text, todayISO);
        usedLlm = true;
        trace.push(makeTrace('intent', '意图识别', '在线 LLM · ' + config.model, 'done', Date.now() - t0));
      } catch (e) {
        const err = e as Error;
        degradeReason = err.message !== undefined ? err.message : '模型调用失败';
        intent = offline;
        trace.push(makeTrace('intent', '意图识别', '降级：本地规则引擎（' + degradeReason + '）', 'fallback',
          Date.now() - t0));
      }
    } else {
      trace.push(makeTrace('intent', '意图识别', '本地规则引擎（未配置 API Key）', 'local', Date.now() - t0));
    }

    applyPlaceSelection(intent.constraints, place);
    const t1 = Date.now();
    trace.push(makeTrace('extract', '约束抽取', describeConstraints(intent.constraints), 'done', Date.now() - t1));

    const needFollowUp = intent.missing.length > 0;
    return {
      intent: intent,
      plan: null,
      feasibility: { ok: true, conflicts: [], suggestions: [] },
      trace: trace,
      usedLlm: usedLlm,
      degradeReason: degradeReason,
      needFollowUp: needFollowUp
    };
  }

  /** 第二步：基于已确认的约束进行工具调用与求解 */
  static async planWithConstraints(intent: IntentResult, config: LlmConfig, usedLlm: boolean,
    place: PlaceSelection = defaultPlaceSelection()): Promise<AgentPlanOutcome> {
    const trace: AgentTrace[] = [];
    const c = intent.constraints;
    applyPlaceSelection(c, place);
    const dest = getDestination(c.destinationId);

    const t0 = Date.now();
    if (dest === undefined) {
      trace.push(makeTrace('searchPOI', 'searchPOI · 检索点位',
        '未找到目的地「' + c.destinationName + '」', 'failed', 0));
      return {
        intent: intent,
        plan: null,
        feasibility: {
          ok: false,
          conflicts: ['目的地「' + c.destinationName + '」未被离线知识库收录，在线分析也未返回可用点位'],
          suggestions: ['改用已收录的「青溪古镇」或「白鹭湾艺术村」，或检查在线模型配置后重试']
        },
        trace: trace,
        usedLlm: usedLlm,
        degradeReason: '',
        needFollowUp: false
      };
    }
    const pois = getPoisByDestination(c.destinationId);
    trace.push(makeTrace('searchPOI', 'searchPOI · 检索点位',
      '「' + dest.name + '」候选点位 ' + pois.length + ' 个', 'done', Date.now() - t0));

    const t1 = Date.now();
    const outMin = travelMinutes(c, dest);
    const retMin = returnTravelMinutes(c, dest);
    trace.push(makeTrace('estimateRoute', 'estimateRoute · 通勤估算',
      '去程 ' + legKm(c, dest, false) + ' km / ' + outMin + ' 分钟 · 返程 ' + legKm(c, dest, true) +
      ' km / ' + retMin + ' 分钟 · 人均交通 ¥' + travelCostPerPerson(c, dest), 'done', Date.now() - t1));

    const t2 = Date.now();
    const result = buildPlan(c);
    if (result.plan === null) {
      trace.push(makeTrace('solveItinerary', 'solveItinerary · 时间窗求解',
        result.feasibility.conflicts.join('；'), 'failed', Date.now() - t2));
      return {
        intent: intent,
        plan: null,
        feasibility: result.feasibility,
        trace: trace,
        usedLlm: usedLlm,
        degradeReason: '',
        needFollowUp: false
      };
    }
    const plan = result.plan;
    trace.push(makeTrace('solveItinerary', 'solveItinerary · 时间窗求解',
      '校验时间窗 / 预算 / 忌口 / 停车 → 生成 ' + plan.stopList.length + ' 站 · 人均 ¥' + plan.totalCostPerPerson,
      'done', Date.now() - t2));

    // 第三步：可读解读（LLM 优先，失败保留本地模板）
    const t3 = Date.now();
    plan.generatedBy = usedLlm ? 'llm' : 'offline';
    plan.summaryBy = 'local';
    if (LlmService.isConfigured(config)) {
      try {
        const summary = await AgentService.polishSummary(c, plan, config);
        plan.summary = summary;
        plan.summaryBy = 'llm';
        trace.push(makeTrace('narrate', '生成行程解读', '在线 LLM 生成（' + config.model + '）', 'done', Date.now() - t3));
      } catch (e) {
        const err = e as Error;
        const reason = err.message !== undefined ? err.message : '模型不可用';
        // 解读只是锦上添花：行程与预算已由求解器产出，超时只回退本地模板，不影响方案本身
        trace.push(makeTrace('narrate', '生成行程解读',
          '降级：本地模板（' + reason + '；时间轴与预算不受影响）', 'fallback', Date.now() - t3));
      }
    } else {
      trace.push(makeTrace('narrate', '生成行程解读', '本地模板（未配置在线模型）', 'local', Date.now() - t3));
    }

    return {
      intent: intent,
      plan: plan,
      feasibility: result.feasibility,
      trace: trace,
      usedLlm: usedLlm,
      degradeReason: '',
      needFollowUp: false
    };
  }

  /**
   * 一站式入口：理解 + （未收录目的地时在线分析周边景点/饭店）+ 规划。
   * 需要追问时 plan 为 null 且 needFollowUp=true。
   */
  static async run(text: string, todayISO: string, config: LlmConfig,
    place: PlaceSelection = defaultPlaceSelection()): Promise<AgentPlanOutcome> {
    const understood = await AgentService.understand(text, todayISO, config, place);
    let intent: IntentResult = understood.intent;
    if (understood.needFollowUp) {
      const c = intent.constraints;
      const unknownNamed = intent.missing.indexOf('destination') >= 0 &&
        c.destinationName.length > 0 && c.destinationName !== '未指定目的地';
      if (unknownNamed) {
        // 用户明确说了目的地但离线知识库未收录：由 Agent 现场分析该地及周边景点 / 饭店
        const t = Date.now();
        if (LlmService.isConfigured(config)) {
          try {
            const bundle = await PoiDiscovery.discover(c.destinationName, text, config);
            registerDynamicBundle(bundle.dest, bundle.pois);
            c.destinationId = bundle.dest.id;
            c.destinationName = bundle.dest.name;
            c.originName = bundle.dest.originName;
            applyPlaceSelection(c, place);
            intent = finalizeIntent(c, intent.source, text);
            understood.intent = intent;
            let foodCount = 0;
            for (const p of bundle.pois) {
              if (p.type === PoiType.FOOD) {
                foodCount++;
              }
            }
            understood.trace.push(makeTrace('discoverPOI', 'discoverPOI · 分析未收录目的地',
              '在线 LLM 分析「' + bundle.dest.name + '」周边：景点/体验 ' + (bundle.pois.length - foodCount) +
                ' 个 · 饭店 ' + foodCount + ' 个 · 单程 ' + bundle.dest.driveKm + ' km / ' + bundle.dest.driveMin + ' 分钟',
              'done', Date.now() - t));
          } catch (e) {
            const err = e as Error;
            const reason = err.message !== undefined ? err.message : '在线分析失败';
            understood.trace.push(makeTrace('discoverPOI', 'discoverPOI · 分析未收录目的地',
              '在线分析「' + c.destinationName + '」未成功：' + reason, 'failed', Date.now() - t));
            intent.followUp = '「' + c.destinationName + '」未被离线知识库收录，在线分析附近景点与饭店也未成功（' +
              reason + '）。可改去「青溪古镇」「白鹭湾艺术村」，或检查模型配置后重试。';
            intent.missing = ['destination'];
            understood.intent = intent;
          }
        } else {
          intent.followUp = '「' + c.destinationName + '」未被离线知识库收录；配置在线模型后可由 Agent 现场分析附近的景点与饭店。' +
            '也可改去「青溪古镇」「白鹭湾艺术村」。';
          understood.intent = intent;
        }
      }
      if (intent.missing.length > 0) {
        understood.needFollowUp = true;
        return understood;
      }
    }
    const planned = await AgentService.planWithConstraints(intent, config, understood.usedLlm, place);
    planned.trace = understood.trace.concat(planned.trace);
    planned.degradeReason = understood.degradeReason;
    return planned;
  }

  /** LLM 生成行程解读（严格基于给定数据） */
  static async polishSummary(c: TripConstraints, plan: Plan, config: LlmConfig): Promise<string> {
    const stopsText = plan.stopList.map((s: PlanStop) =>
      fmtMin(s.startMin) + '-' + fmtMin(s.endMin) + ' ' + s.name + '（人均¥' + s.costPerPerson + '，' +
      (s.type === PoiType.FOOD ? '用餐' : '游玩') + '，' + s.tags.join('/') + '）'
    ).join('；');
    const userContent: string =
      '用户约束：' + describeConstraints(c) + '。\n' +
      '行程：' + fmtMin(plan.startMin) + ' 从' + plan.originName + '出发，' + fmtMin(plan.returnEndMin) + ' 前返回；' +
      '共 ' + plan.stopList.length + ' 站：' + stopsText + '。\n' +
      '人均总花费 ¥' + plan.totalCostPerPerson + '（预算 ¥' + plan.budgetPerPerson + '，含往返交通 ¥' + plan.travelCostPerPerson + '）。\n' +
      '请写不超过 80 字的解读。';
    const messages: ChatMessage[] = [
      { role: 'system', content: SUMMARY_SYSTEM_PROMPT },
      { role: 'user', content: userContent }
    ];
    // 仅需不超过 80 字解读：限制 max_tokens 并把读超时放宽到 30 秒，减少“模型在思考、请求先超时”
    const raw = await LlmService.chat(config, messages, 0.3, {
      readTimeoutMs: LlmService.SUMMARY_READ_TIMEOUT,
      maxTokens: 120,
      disableThinking: true
    });
    let text = raw.trim().replace(/\n+/g, ' ');
    if (text.length > 120) {
      text = text.substring(0, 120);
    }
    return text;
  }

  /** 异常重规划：规则引擎产出 2 个候选方案（保持约束不变式） */
  static replan(plan: Plan, c: TripConstraints, trigger: DisruptionType): AgentReplanOutcome {
    const trace: AgentTrace[] = [];
    const t0 = Date.now();
    const triggerLabel = trigger === DisruptionType.CROWD ? '主景点排队超过 60 分钟' :
      (trigger === DisruptionType.RAIN ? '突发降雨，户外点位不可用' : '下一站临时闭店');
    trace.push(makeTrace('detect', '异常检测', triggerLabel, 'done', 0));

    const t1 = Date.now();
    const options = buildReplanOptions(plan, c, trigger);
    trace.push(makeTrace('replan', 'replan · 重排求解',
      '保留已完成站点，替换受影响站并校验剩余时间窗 / 预算 → ' + options.length + ' 个方案', 'done',
      Date.now() - t1));
    return { options: options, trace: trace };
  }
}
