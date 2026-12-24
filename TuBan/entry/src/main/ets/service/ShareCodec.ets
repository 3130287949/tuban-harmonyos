import { util } from '@kit.ArkTS';
import { DestinationInfo, Plan, Poi, TripConstraints } from '../model/Models';
import { getDynamicBundle, registerDynamicBundle } from '../data/PoiData';
import { PlanCodec } from './PlanCodec';

/** 分享口令前缀，便于识别与版本升级 */
const SHARE_PREFIX = 'TUBAN1.';

/** 分享载荷（口令内只放约束与行程，不含 API Key 与任何账号信息） */
interface SharePayload {
  v: number;
  c: string;
  p: string;
  /** 动态目的地包（在线分析得到的未收录目的地与点位），静态目的地为空串 */
  b: string;
}

interface SharePayloadDTO {
  v?: number;
  c?: string;
  p?: string;
  b?: string;
}

interface ShareBundleDto {
  dest?: DestinationInfo;
  pois?: Poi[];
}

export interface ShareImport {
  plan: Plan;
  constraints: TripConstraints;
}

/**
 * 同行共享口令编解码。
 * 采用「前缀 + Base64(UTF-8 JSON)」，可经微信 / 短信任意文本通道发送；
 * 同行者粘贴口令即可还原同一份时间轴与约束，不依赖服务器与账号体系。
 */
export class ShareCodec {
  /** 将当前行程与约束编码成分享口令（剥离本机日历 / 定位等本地状态） */
  static encode(plan: Plan, constraints: TripConstraints): string {
    const clean: Plan = Plan.from(plan);
    clean.calendarSynced = false;
    clean.calendarEventIds = [];
    clean.reminderSet = false;
    clean.active = false;
    clean.activeIndex = 0;
    clean.syncedPeers = 0;
    for (const s of clean.stopList) {
      s.arrived = false;
    }
    const dyn = getDynamicBundle(clean.destinationId);
    // 分享口令剥离定位坐标（仅保留出发地 / 返程地名称），避免泄露实时位置
    const shareConstraints: TripConstraints = {
      destinationId: constraints.destinationId,
      destinationName: constraints.destinationName,
      dateISO: constraints.dateISO,
      dateLabel: constraints.dateLabel,
      startMin: constraints.startMin,
      endMin: constraints.endMin,
      budgetPerPerson: constraints.budgetPerPerson,
      people: constraints.people,
      dietary: constraints.dietary,
      needParking: constraints.needParking,
      preferences: constraints.preferences,
      transport: constraints.transport,
      originName: constraints.originName,
      returnName: constraints.returnName,
      originLat: 0,
      originLng: 0,
      returnLat: 0,
      returnLng: 0,
      rawText: constraints.rawText
    };
    const payload: SharePayload = {
      v: 1,
      c: PlanCodec.encodeConstraints(shareConstraints),
      p: PlanCodec.encode(clean),
      b: dyn !== null ? JSON.stringify(dyn) : ''
    };
    const encoder = util.TextEncoder.create('utf-8');
    const bytes = encoder.encodeInto(JSON.stringify(payload));
    const helper = new util.Base64Helper();
    return SHARE_PREFIX + helper.encodeToStringSync(bytes, util.Type.BASIC);
  }

  /** 解析分享口令；格式不合法或内容缺失返回 null */
  static decode(raw: string): ShareImport | null {
    if (raw === null || raw === undefined) {
      return null;
    }
    // 聊天软件可能插入换行或空格，先全部去掉
    const compact = raw.trim().replace(/\s+/g, '');
    if (!compact.startsWith(SHARE_PREFIX)) {
      return null;
    }
    try {
      const helper = new util.Base64Helper();
      const bytes = helper.decodeSync(compact.substring(SHARE_PREFIX.length).length > 0
        ? compact.substring(SHARE_PREFIX.length) : '', util.Type.BASIC);
      if (bytes.length === 0) {
        return null;
      }
      const decoder = util.TextDecoder.create('utf-8');
      const json = decoder.decodeToString(bytes);
      const dto = JSON.parse(json) as SharePayloadDTO;
      if (typeof dto.c !== 'string' || typeof dto.p !== 'string') {
        return null;
      }
      const constraints = PlanCodec.decodeConstraints(dto.c);
      const plan = PlanCodec.decode(dto.p);
      if (constraints === null || plan === null) {
        return null;
      }
      if (plan.destinationId.length === 0 || plan.stopList.length === 0) {
        return null;
      }
      // 对方设备收到动态目的地行程时，把目的地与点位一并还原，才能继续调整 / 重规划 / 查看介绍
      if (typeof dto.b === 'string' && dto.b.length > 0) {
        try {
          const raw = JSON.parse(dto.b) as ShareBundleDto;
          if (raw.dest !== undefined && raw.dest.id === plan.destinationId && Array.isArray(raw.pois)) {
            registerDynamicBundle(raw.dest, raw.pois);
          }
        } catch (e) {
          // 动态包损坏时仍可查看时间轴，仅无法继续在线调整
        }
      }
      return { plan: plan, constraints: constraints };
    } catch (e) {
      return null;
    }
  }
}
