import { PlaceSelection, TripConstraints } from '../model/Models';

/** 出发地 / 返程地默认选择：跟随目的地默认出发地与默认返程（家） */
export function defaultPlaceSelection(): PlaceSelection {
  return {
    originMode: 'auto',
    originName: '',
    originLat: 0,
    originLng: 0,
    returnMode: 'auto',
    returnName: '',
    returnLat: 0,
    returnLng: 0
  };
}

/** 只接受约定的三种模式，避免持久化脏数据导致行为异常 */
export function cleanPlaceMode(mode: string): string {
  return mode === 'location' || mode === 'custom' ? mode : 'auto';
}

export function cleanPlaceText(text: string): string {
  return typeof text === 'string' ? text.trim().substring(0, 16) : '';
}

export function validCoord(lat: number, lng: number): boolean {
  return typeof lat === 'number' && typeof lng === 'number' &&
    !isNaN(lat) && !isNaN(lng) && lat !== 0 && lng !== 0;
}

/**
 * 把首页出发地 / 返程地选择写入约束（覆盖解析器 / 未收录目的地分析给的默认值）：
 *  - auto：出发地沿用目的地默认出发地；返程沿用出发地同路返回（显示为「家」）；
 *  - location：使用定位反查地名与坐标，后续按坐标到目的地中心的距离估算车程；
 *  - custom：仅替换地名，没有坐标时按目的地默认往返车程估算；空文本按 auto 处理。
 */
export function applyPlaceSelection(c: TripConstraints, place: PlaceSelection): void {
  // ---- 出发地 ----
  const om = cleanPlaceMode(place.originMode);
  const originName = cleanPlaceText(place.originName);
  if (om === 'location' && validCoord(place.originLat, place.originLng)) {
    c.originName = originName.length > 0 ? originName : '当前位置';
    c.originLat = place.originLat;
    c.originLng = place.originLng;
  } else if (om === 'custom' && originName.length > 0) {
    c.originName = originName;
    c.originLat = 0;
    c.originLng = 0;
  } else {
    // auto（或定位/自定义不可用）：保留目的地默认出发地名称（解析阶段已填充）
    c.originLat = 0;
    c.originLng = 0;
  }

  // ---- 返程地 ----
  const rm = cleanPlaceMode(place.returnMode);
  const returnName = cleanPlaceText(place.returnName);
  if (rm === 'location' && validCoord(place.returnLat, place.returnLng)) {
    c.returnName = returnName.length > 0 ? returnName : '当前位置';
    c.returnLat = place.returnLat;
    c.returnLng = place.returnLng;
  } else if (rm === 'custom' && returnName.length > 0) {
    c.returnName = returnName;
    c.returnLat = 0;
    c.returnLng = 0;
  } else {
    c.returnName = '家';
    // 默认与出发地同路返回：若出发地按定位，沿用其坐标估算回程车程
    const oLat = typeof c.originLat === 'number' ? c.originLat : 0;
    const oLng = typeof c.originLng === 'number' ? c.originLng : 0;
    c.returnLat = validCoord(oLat, oLng) ? oLat : 0;
    c.returnLng = validCoord(oLat, oLng) ? oLng : 0;
  }
}

/** 返程地的展示说法：「家」用到家，其余用抵达 + 地名 */
export function returnPhrase(returnName: string, full: boolean): string {
  const name = typeof returnName === 'string' ? returnName.trim() : '';
  if (name.length === 0 || name === '家') {
    return full ? '到家' : '前到家';
  }
  return full ? '抵达' + name : '前抵达' + name;
}
