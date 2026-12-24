import { DestinationInfo, IntentResult, TransportMode, TripConstraints } from '../model/Models';
import { getDestination, matchDestination } from '../data/PoiData';
import { explicitDateLabel, extractExplicitDateISO, resolveDateISO, weekdayCN } from '../utils/TimeUtil';

const CN_DIGITS: string = '零一二三四五六七八九';

/** 中文数字（含"两""十""半"）转数值，无法识别返回 -1 */
export function cnToNumber(raw: string): number {
  const s = raw.trim();
  if (s.length === 0) {
    return -1;
  }
  if (/^\d+$/.test(s)) {
    return parseInt(s);
  }
  if (s === '半') {
    return 30;
  }
  let total = 0;
  let current = 0;
  let seenTen = false;
  for (let i = 0; i < s.length; i++) {
    const ch = s.charAt(i);
    if (ch === '十') {
      if (current === 0) {
        current = 1;
      }
      total += current * 10;
      current = 0;
      seenTen = true;
      continue;
    }
    if (ch === '两') {
      current = 2;
      continue;
    }
    const idx = CN_DIGITS.indexOf(ch);
    if (idx < 0) {
      return -1;
    }
    current = idx;
  }
  total += current;
  if (total === 0 && !seenTen && current === 0) {
    return -1;
  }
  return total;
}

/** 从匹配位置向前看 4 个字判断时段（下午/晚上需 +12 小时） */
function applyPeriod(text: string, index: number, hour: number): number {
  if (hour >= 12) {
    return hour;
  }
  const prefix = text.substring(Math.max(0, index - 4), index);
  if (prefix.indexOf('下午') >= 0 || prefix.indexOf('傍晚') >= 0 || prefix.indexOf('晚上') >= 0 || prefix.indexOf('夜里') >= 0) {
    return hour + 12;
  }
  return hour;
}

/** 解析 "HH:mm" 风格时间，失败返回 -1 */
function parseClock(hourText: string, minuteText: string): number {
  const h = cnToNumber(hourText);
  if (h < 0 || h > 23) {
    return -1;
  }
  let m = 0;
  if (minuteText.length > 0) {
    m = cnToNumber(minuteText);
    if (m < 0 || m > 59) {
      return -1;
    }
  }
  return h * 60 + m;
}

/** 抽取出发时间（分钟），未提及返回 -1 */
export function extractStartMin(text: string): number {
  const re = /(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[点:：时]\s*(半|\d{1,2})?\s*分?\s*(?:出发|动身|出门|启程)/;
  const m = text.match(re);
  if (m === null) {
    return -1;
  }
  const clock = parseClock(m[1], m[2] !== undefined ? m[2] : '');
  if (clock < 0) {
    return -1;
  }
  return applyPeriod(text, m.index !== undefined ? m.index : 0, clock);
}

/** 抽取返程时间（分钟），未提及返回 -1 */
export function extractEndMin(text: string): number {
  const re1 = /(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[点:：时]\s*(半|\d{1,2})?\s*分?\s*(?:之?前|以前)\s*(?:要|得|必须)?\s*(?:回到|回|返程|返回|到家|结束)/;
  let m = text.match(re1);
  if (m === null) {
    const re2 = /(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[点:：时]\s*(半|\d{1,2})?\s*分?\s*(?:要|得|必须)?\s*(?:回到|回|返程|返回|到家|结束)/;
    m = text.match(re2);
  }
  if (m === null) {
    return -1;
  }
  const clock = parseClock(m[1], m[2] !== undefined ? m[2] : '');
  if (clock < 0) {
    return -1;
  }
  return applyPeriod(text, m.index !== undefined ? m.index : 0, clock);
}

/** 抽取人均预算 */
export function extractBudget(text: string): number {
  const re1 = /(?:人均|每人|一个人|一个人的|预算)\s*(?:大概|约|控制在|不超过)?\s*(\d{2,4})\s*(?:元|块|左右)?/;
  let m = text.match(re1);
  if (m === null) {
    const re2 = /(\d{2,4})\s*(?:元|块)?\s*(?:每人|\/人|人均)/;
    m = text.match(re2);
  }
  if (m === null) {
    return 200;
  }
  const v = parseInt(m[1]);
  return v >= 20 && v <= 5000 ? v : 200;
}

/** 抽取同行人数 */
export function extractPeople(text: string): number {
  const re = /(\d+|[一两二三四五六七八九十])\s*(?:个|位|名)?\s*人\s*(?:同行|一起|出行|自驾|去|出游|玩|，|,|。|；|;|\s|$)/;
  const m = text.match(re);
  if (m !== null) {
    const n = cnToNumber(m[1]);
    if (n >= 1 && n <= 12) {
      return n;
    }
  }
  if (text.indexOf('我们') >= 0 || text.indexOf('我和') >= 0 || text.indexOf('带着') >= 0) {
    return 2;
  }
  return 2;
}

/** 抽取忌口 */
export function extractDietary(text: string): string[] {
  const list: string[] = [];
  if (/不吃辣|忌辣|不能吃辣|不要辣|别太辣/.test(text)) {
    list.push('不辣');
  }
  if (/素食|吃素|全素/.test(text)) {
    list.push('素食');
  }
  if (/不吃海鲜|海鲜过敏/.test(text)) {
    list.push('不吃海鲜');
  }
  if (/不吃香菜/.test(text)) {
    list.push('不吃香菜');
  }
  return list;
}

/** 抽取同行偏好（与 PREF_OPTIONS 对齐；不辣由 extractDietary 处理） */
export function extractPreferences(text: string): string[] {
  const list: string[] = [];
  if (/少走|不想走|走路少|轻松|不累|休闲/.test(text)) {
    list.push('少走路');
  }
  if (/亲子|小孩|孩子|带娃|儿童/.test(text)) {
    list.push('亲子友好');
  }
  if (/室内|怕晒|怕热|避暑|下雨|雨天/.test(text)) {
    list.push('室内优先');
  }
  if (/拍照|出片|打卡/.test(text)) {
    list.push('拍照出片');
  }
  if (/不排队|少排队|错峰|别排队/.test(text)) {
    list.push('少排队');
  }
  if (/省钱|便宜|性价比|低预算/.test(text)) {
    list.push('省钱优先');
  }
  if (/慢节奏|悠闲|慢慢逛|不赶/.test(text)) {
    list.push('慢节奏');
  }
  return list;
}

/** 抽取出行方式 */
export function extractTransport(text: string): TransportMode {
  if (/自驾|开车|驾车|自己开车|驱车/.test(text)) {
    return TransportMode.DRIVE;
  }
  if (/公交|地铁|大巴|班车|高铁|动车|火车|打车|网约车|公共交通|坐车/.test(text)) {
    return TransportMode.TRANSIT;
  }
  return TransportMode.UNKNOWN;
}

/** 抽取相对日期标签（具体月日由 extractExplicitDateISO 负责） */
export function extractDateLabel(text: string): string {
  const patterns: RegExp[] = [
    /大后天/, /后天/, /明天|明日/, /今天|今日/,
    /下\s*(?:周|星期|礼拜)\s*(?:末|[一二三四五六日天])/,
    /本\s*(?:周|星期|礼拜)\s*(?:末|[一二三四五六日天])/,
    /这\s*(?:周|星期|礼拜)\s*(?:末|[一二三四五六日天])/,
    /周末|礼拜末/,
    /(?:周|星期|礼拜)\s*[一二三四五六日天]/
  ];
  for (const p of patterns) {
    const m = text.match(p);
    if (m !== null) {
      return m[0];
    }
  }
  return '';
}

/** 抽取目的地名称（优先匹配知识库，其次按"去/到/前往"后面的词兜底） */
function extractDestinationName(text: string): string {
  const dest = matchDestination(text);
  if (dest !== undefined) {
    return dest.name;
  }
  const m = text.match(/(?:去|到|前往|想去|逛逛|游玩)\s*([\u4e00-\u9fa5A-Za-z]{2,10})/);
  if (m !== null) {
    return m[1];
  }
  return '';
}

/** 本地规则意图解析（离线兜底 / LLM 结果的补充校验） */
export function offlineParse(text: string, todayISO: string): IntentResult {
  const dest: DestinationInfo | undefined = matchDestination(text);
  const destName = extractDestinationName(text);
  const explicitISO = extractExplicitDateISO(text, todayISO);
  const dateISO = explicitISO.length > 0 ? explicitISO : resolveDateISO(extractDateLabel(text), todayISO);

  const startMin = extractStartMin(text) >= 0 ? extractStartMin(text) : 540;
  const endRaw = extractEndMin(text);
  const endMin = endRaw >= 0 ? endRaw : Math.min(startMin + 540, 21 * 60);

  const constraints: TripConstraints = {
    destinationId: dest !== undefined ? dest.id : '',
    destinationName: dest !== undefined ? dest.name : (destName.length > 0 ? destName : '未指定目的地'),
    dateISO: dateISO,
    dateLabel: explicitISO.length > 0 ? explicitDateLabel(explicitISO) : weekdayCN(dateISO),
    startMin: startMin,
    endMin: endMin,
    budgetPerPerson: extractBudget(text),
    people: extractPeople(text),
    dietary: extractDietary(text),
    needParking: /停车|车位|泊车/.test(text),
    preferences: extractPreferences(text),
    transport: extractTransport(text),
    originName: dest !== undefined ? dest.originName : '杭州·城西',
    returnName: dest !== undefined ? dest.originName : '家',
    rawText: text
  };

  return finalizeIntent(constraints, 'offline', text);
}

/** 根据约束补全缺失项与追问话术 */
export function finalizeIntent(c: TripConstraints, source: string, rawText: string): IntentResult {
  const missing: string[] = [];
  const lines: string[] = [];
  if (c.destinationId === '') {
    missing.push('destination');
    const named = c.destinationName.length > 0 && c.destinationName !== '未指定目的地';
    if (named) {
      lines.push('「' + c.destinationName + '」未被离线知识库收录：配置在线模型后可由 Agent 现场分析附近的景点与饭店；' +
        '也可改去已收录的「青溪古镇」「白鹭湾艺术村」。');
    } else {
      lines.push('你想去哪里？目前离线知识库收录「青溪古镇」「白鹭湾艺术村」，配置在线模型后也可分析其他目的地。');
    }
  }
  if (c.transport === TransportMode.UNKNOWN) {
    missing.push('transport');
    const dest = getDestination(c.destinationId);
    if (dest !== undefined) {
      lines.push('从' + c.originName + '过去约 ' + dest.driveMin + ' 分钟车程（' + dest.driveKm +
        ' km），打算自驾还是公共交通？');
    } else {
      lines.push('打算自驾还是公共交通？');
    }
  }
  let followUp = '';
  if (lines.length > 0) {
    followUp = lines.join(' ');
  }
  return {
    constraints: c,
    missing: missing,
    followUp: followUp,
    source: source,
    rawText: rawText
  };
}
