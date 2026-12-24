import { DestinationInfo, Poi, PoiType, PoiZone } from '../model/Models';

/**
 * 本地 POI 知识库（离线兜底与在线规划共用数据源）。
 * 坐标采用杭州城西出发的两条近郊线路，覆盖 1 日 / 周末短途场景。
 */
export const DESTINATIONS: DestinationInfo[] = [
  {
    id: 'qingxi',
    name: '青溪古镇',
    aliases: ['青溪', '古镇', '青溪古镇'],
    tagline: '60 km 外的江南水乡古镇，老街、竹筏、染坊与河畔茶寮',
    centerLat: 30.6300,
    centerLng: 119.7000,
    originName: '杭州·城西',
    originLat: 30.2741,
    originLng: 120.1551,
    driveMin: 70,
    driveKm: 60,
    transitMin: 110,
    transitFare: 26,
    highlights: ['老街', '竹筏', '手作染坊']
  },
  {
    id: 'bailu',
    name: '白鹭湾艺术村',
    aliases: ['白鹭湾', '艺术村', '白鹭'],
    tagline: '73 km 湖畔艺术村，美术馆、陶艺与湿地栈道',
    centerLat: 30.5200,
    centerLng: 119.4500,
    originName: '杭州·城西',
    originLat: 30.2741,
    originLng: 120.1551,
    driveMin: 85,
    driveKm: 78,
    transitMin: 125,
    transitFare: 30,
    highlights: ['美术馆', '陶艺', '湿地栈道']
  }
];

export const POIS: Poi[] = [
  // ===== 青溪古镇 · 核心区 =====
  {
    id: 'qx_oldstreet', destinationId: 'qingxi', name: '青溪老街', type: PoiType.SIGHT, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.6320, lng: 119.7006, durationMin: 90, costPerPerson: 0,
    openMin: 480, closeMin: 1050, indoor: false, parking: true, spicy: false, rating: 4.8, queueRisk: true,
    tags: ['古镇核心', '青石板', '拍照'],
    desc: '1.2 公里明清老街，沿溪而建，两侧是木格窗老铺与手作小店，上午光线最好。'
  },
  {
    id: 'qx_bamboo', destinationId: 'qingxi', name: '青溪竹筏漂流', type: PoiType.EXPERIENCE, zone: PoiZone.CORE,
    nearbyMin: 10, lat: 30.6348, lng: 119.7048, durationMin: 80, costPerPerson: 88,
    openMin: 540, closeMin: 1020, indoor: false, parking: true, spicy: false, rating: 4.6, queueRisk: true,
    tags: ['玩水', '亲子', '网红'],
    desc: '4 公里缓流竹筏，穿过三座石拱桥与芦苇荡，周末午后常需排队 40 分钟以上。'
  },
  {
    id: 'qx_dye', destinationId: 'qingxi', name: '青溪草木染坊', type: PoiType.EXPERIENCE, zone: PoiZone.CORE,
    nearbyMin: 6, lat: 30.6288, lng: 119.6974, durationMin: 75, costPerPerson: 58,
    openMin: 540, closeMin: 1050, indoor: true, parking: false, spicy: false, rating: 4.7, queueRisk: false,
    tags: ['手作', '室内', '雨天友好'],
    desc: '用板蓝根与栀子现场扎染方巾，老师全程带做，成品可当场带走，雨天照常开放。'
  },
  {
    id: 'qx_tea', destinationId: 'qingxi', name: '溪畔茶寮', type: PoiType.FOOD, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.6296, lng: 119.7004, durationMin: 60, costPerPerson: 42,
    openMin: 600, closeMin: 1200, indoor: true, parking: true, spicy: false, rating: 4.5, queueRisk: false,
    tags: ['不辣', '清淡', '临河'],
    desc: '临河而设的茶点铺：定胜糕、青团与一碗笋干面，口味清淡不辣，适合歇脚。'
  },
  {
    id: 'qx_noodle', destinationId: 'qingxi', name: '古巷面馆', type: PoiType.FOOD, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.6306, lng: 119.6990, durationMin: 50, costPerPerson: 32,
    openMin: 630, closeMin: 840, indoor: true, parking: true, spicy: false, rating: 4.6, queueRisk: false,
    tags: ['不辣', '本地', '出餐快'],
    desc: '老街口三十年的鳝丝面与三鲜面，不放辣，出餐快，人均 32 元，适合卡时间的午饭。'
  },
  {
    id: 'qx_private', destinationId: 'qingxi', name: '阿婆私房菜', type: PoiType.FOOD, zone: PoiZone.CORE,
    nearbyMin: 6, lat: 30.6322, lng: 119.7028, durationMin: 75, costPerPerson: 78,
    openMin: 660, closeMin: 840, indoor: true, parking: true, spicy: true, rating: 4.7, queueRisk: true,
    tags: ['本地菜', '偏辣'],
    desc: '本地口碑私房菜，招牌辣子鸡与剁椒鱼头，多数菜品偏辣，忌辣同行者需谨慎。'
  },
  {
    id: 'qx_bridge', destinationId: 'qingxi', name: '廊桥观景台', type: PoiType.SIGHT, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.6328, lng: 119.6996, durationMin: 40, costPerPerson: 0,
    openMin: 480, closeMin: 1230, indoor: false, parking: true, spicy: false, rating: 4.4, queueRisk: false,
    tags: ['免费', '日落', '散步'],
    desc: '横跨青溪的木质廊桥，二层平台可俯瞰整条老街，傍晚日落与灯笼倒影最佳。'
  },
  {
    id: 'qx_coffee', destinationId: 'qingxi', name: '古镇咖啡博物馆', type: PoiType.EXPERIENCE, zone: PoiZone.CORE,
    nearbyMin: 6, lat: 30.6292, lng: 119.7022, durationMin: 60, costPerPerson: 45,
    openMin: 570, closeMin: 1080, indoor: true, parking: false, spicy: false, rating: 4.5, queueRisk: false,
    tags: ['室内', '咖啡', '雨天友好'],
    desc: '老邮局改造的咖啡小馆，一楼展示手冲器具，二楼靠窗能看溪，适合下雨时躲一小时。'
  },
  // ===== 青溪古镇 · 周边 =====
  {
    id: 'qx_teahill', destinationId: 'qingxi', name: '云栖茶山', type: PoiType.SIGHT, zone: PoiZone.NEARBY,
    nearbyMin: 25, lat: 30.7050, lng: 119.6500, durationMin: 100, costPerPerson: 48,
    openMin: 510, closeMin: 1020, indoor: false, parking: true, spicy: false, rating: 4.8, queueRisk: false,
    tags: ['茶园', '徒步', '出片'],
    desc: '海拔 300 米的连片茶山，木栈道环线约 2 公里，可俯瞰整片山谷，晴天视野极佳。'
  },
  {
    id: 'qx_pottery', destinationId: 'qingxi', name: '青溪陶艺工坊', type: PoiType.EXPERIENCE, zone: PoiZone.NEARBY,
    nearbyMin: 15, lat: 30.6420, lng: 119.6880, durationMin: 90, costPerPerson: 68,
    openMin: 570, closeMin: 1080, indoor: true, parking: true, spicy: false, rating: 4.6, queueRisk: false,
    tags: ['室内', '手作', '雨天友好'],
    desc: '拉坯 + 上釉两段体验，作品烧制后寄送，全程室内，是雨天替补的首选。'
  },
  {
    id: 'qx_bamboocraft', destinationId: 'qingxi', name: '竹编非遗馆', type: PoiType.EXPERIENCE, zone: PoiZone.NEARBY,
    nearbyMin: 10, lat: 30.6350, lng: 119.7120, durationMin: 70, costPerPerson: 35,
    openMin: 540, closeMin: 1050, indoor: true, parking: true, spicy: false, rating: 4.5, queueRisk: false,
    tags: ['室内', '非遗', '雨天友好'],
    desc: '非遗传承人驻馆演示，可亲手编一只小竹篮，时间短、价格低，适合压缩预算时替换。'
  },
  {
    id: 'qx_camp', destinationId: 'qingxi', name: '溪谷露营地', type: PoiType.SIGHT, zone: PoiZone.NEARBY,
    nearbyMin: 20, lat: 30.6500, lng: 119.7200, durationMin: 110, costPerPerson: 40,
    openMin: 540, closeMin: 1140, indoor: false, parking: true, spicy: false, rating: 4.4, queueRisk: false,
    tags: ['户外', '露营', '亲子'],
    desc: '溪谷里的草坪营地，天幕与野餐垫可现场租，适合想慢下来的一整个下午。'
  },
  {
    id: 'qx_temple', destinationId: 'qingxi', name: '听松古寺', type: PoiType.SIGHT, zone: PoiZone.NEARBY,
    nearbyMin: 12, lat: 30.6180, lng: 119.7250, durationMin: 60, costPerPerson: 0,
    openMin: 420, closeMin: 1020, indoor: false, parking: true, spicy: false, rating: 4.5, queueRisk: false,
    tags: ['清静', '免费'],
    desc: '山脚下一座安静的宋代小寺，院中两株古松，不收门票，人少清静。'
  },

  // ===== 白鹭湾艺术村 =====
  {
    id: 'bl_gallery', destinationId: 'bailu', name: '白鹭湾美术馆', type: PoiType.SIGHT, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.5210, lng: 119.4520, durationMin: 80, costPerPerson: 0,
    openMin: 540, closeMin: 1020, indoor: true, parking: true, spicy: false, rating: 4.8, queueRisk: false,
    tags: ['美术馆', '室内', '出片'],
    desc: '清水混凝土建筑，常设当代摄影与在地艺术展，免费预约入馆，室内恒温。'
  },
  {
    id: 'bl_pottery', destinationId: 'bailu', name: '陶土工作室', type: PoiType.EXPERIENCE, zone: PoiZone.CORE,
    nearbyMin: 6, lat: 30.5225, lng: 119.4488, durationMin: 90, costPerPerson: 88,
    openMin: 570, closeMin: 1050, indoor: true, parking: true, spicy: false, rating: 4.7, queueRisk: false,
    tags: ['手作', '室内', '雨天友好'],
    desc: '驻场陶艺家带做手捏咖啡杯，两小时可完成素坯，烧成后一周寄出。'
  },
  {
    id: 'bl_bistro', destinationId: 'bailu', name: '白鹭小馆', type: PoiType.FOOD, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.5192, lng: 119.4498, durationMin: 60, costPerPerson: 55,
    openMin: 660, closeMin: 840, indoor: true, parking: true, spicy: false, rating: 4.6, queueRisk: false,
    tags: ['不辣', '简餐', '湖景'],
    desc: '湖景简餐小馆，清蒸白鱼、莼菜豆腐与菌菇饭，全部不辣，窗边能看到芦苇。'
  },
  {
    id: 'bl_bookstore', destinationId: 'bailu', name: '湖畔书店', type: PoiType.EXPERIENCE, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.5188, lng: 119.4535, durationMin: 50, costPerPerson: 38,
    openMin: 600, closeMin: 1140, indoor: true, parking: true, spicy: false, rating: 4.5, queueRisk: false,
    tags: ['室内', '书店', '咖啡'],
    desc: '半悬在湖面上的玻璃书店，点一杯手冲可以坐一下午，文创区适合买伴手礼。'
  },
  {
    id: 'bl_boardwalk', destinationId: 'bailu', name: '湿地栈道', type: PoiType.SIGHT, zone: PoiZone.NEARBY,
    nearbyMin: 15, lat: 30.5100, lng: 119.4400, durationMin: 70, costPerPerson: 0,
    openMin: 480, closeMin: 1080, indoor: false, parking: true, spicy: false, rating: 4.4, queueRisk: false,
    tags: ['免费', '湿地', '观鸟'],
    desc: '3 公里木栈道穿过芦苇湿地，秋冬有成群白鹭，免费开放，风大记得带外套。'
  },
  {
    id: 'bl_market', destinationId: 'bailu', name: '草坪市集', type: PoiType.SIGHT, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.5235, lng: 119.4510, durationMin: 60, costPerPerson: 25,
    openMin: 600, closeMin: 1080, indoor: false, parking: true, spicy: false, rating: 4.5, queueRisk: true,
    tags: ['市集', '周末', '小吃'],
    desc: '周末限定的湖畔草坪市集，手冲、烘焙与手作摊位，午后两点后人气最旺。'
  },
  {
    id: 'bl_farm', destinationId: 'bailu', name: '湖畔农场', type: PoiType.EXPERIENCE, zone: PoiZone.NEARBY,
    nearbyMin: 18, lat: 30.5300, lng: 119.4380, durationMin: 80, costPerPerson: 45,
    openMin: 540, closeMin: 1020, indoor: false, parking: true, spicy: false, rating: 4.3, queueRisk: false,
    tags: ['亲子', '采摘'],
    desc: '亲子农场，按季节可采摘草莓或橘子，带娃同行时体验感高于美术馆。'
  },
  {
    id: 'bl_grill', destinationId: 'bailu', name: '老街炭火烤鱼', type: PoiType.FOOD, zone: PoiZone.CORE,
    nearbyMin: 5, lat: 30.5202, lng: 119.4540, durationMin: 70, costPerPerson: 72,
    openMin: 660, closeMin: 840, indoor: true, parking: true, spicy: true, rating: 4.6, queueRisk: true,
    tags: ['偏辣', '本地菜'],
    desc: '炭火烤鱼与椒麻鸡是招牌，辣度较高，不适合忌辣的同行者。'
  }
];

/** 在线 LLM 现场分析得到的未收录目的地与点位（按目的地打包，便于持久化与同行分享） */
export interface DynamicBundle {
  dest: DestinationInfo;
  pois: Poi[];
}

/** 运行期动态目的地（覆盖离线知识库未收录的城市/景点；由 PoiDiscovery 注册，重启后从首选项恢复） */
const dynamicBundles: DynamicBundle[] = [];

/** 注册（或覆盖）一个动态目的地及其点位 */
export function registerDynamicBundle(dest: DestinationInfo, pois: Poi[]): void {
  const bundle: DynamicBundle = { dest: dest, pois: pois.slice() };
  const idx = dynamicBundles.findIndex((b: DynamicBundle) => b.dest.id === dest.id);
  if (idx >= 0) {
    dynamicBundles[idx] = bundle;
  } else {
    dynamicBundles.push(bundle);
  }
}

/** 按目的地 id 取动态包（非动态目的地返回 null） */
export function getDynamicBundle(destinationId: string): DynamicBundle | null {
  const found = dynamicBundles.find((b: DynamicBundle) => b.dest.id === destinationId);
  return found !== undefined ? found : null;
}

/** 全部动态包（用于持久化） */
export function getAllDynamicBundles(): DynamicBundle[] {
  return dynamicBundles.slice();
}

/** 按 id 取目的地（离线知识库优先，其次动态分析结果） */
export function getDestination(id: string): DestinationInfo | undefined {
  const fixed = DESTINATIONS.find((d: DestinationInfo) => d.id === id);
  if (fixed !== undefined) {
    return fixed;
  }
  const dyn = dynamicBundles.find((b: DynamicBundle) => b.dest.id === id);
  return dyn !== undefined ? dyn.dest : undefined;
}

/** 从一句话中匹配目的地（名称 / 别名） */
export function matchDestination(text: string): DestinationInfo | undefined {
  for (const d of DESTINATIONS) {
    if (text.indexOf(d.name) >= 0) {
      return d;
    }
    for (const alias of d.aliases) {
      if (text.indexOf(alias) >= 0) {
        return d;
      }
    }
  }
  for (const b of dynamicBundles) {
    const d = b.dest;
    if (text.indexOf(d.name) >= 0) {
      return d;
    }
    for (const alias of d.aliases) {
      if (text.indexOf(alias) >= 0) {
        return d;
      }
    }
  }
  return undefined;
}

/** 取某目的地的全部 POI（离线知识库 + 动态分析结果） */
export function getPoisByDestination(destinationId: string): Poi[] {
  const fixed = POIS.filter((p: Poi) => p.destinationId === destinationId);
  const dyn = dynamicBundles.find((b: DynamicBundle) => b.dest.id === destinationId);
  if (dyn !== undefined) {
    return fixed.concat(dyn.pois.filter((p: Poi) => p.destinationId === destinationId));
  }
  return fixed;
}

/** 按 id 取 POI（离线知识库优先，其次动态分析结果） */
export function getPoi(id: string): Poi | undefined {
  const fixed = POIS.find((p: Poi) => p.id === id);
  if (fixed !== undefined) {
    return fixed;
  }
  for (const b of dynamicBundles) {
    const hit = b.pois.find((p: Poi) => p.id === id);
    if (hit !== undefined) {
      return hit;
    }
  }
  return undefined;
}
