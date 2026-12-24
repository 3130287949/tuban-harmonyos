import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
import { notificationManager } from '@kit.NotificationKit';
import { calendarManager } from '@kit.CalendarKit';
import { preferences } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { GeoPoint, Plan, PlanStop } from '../model/Models';
import { toTimestamp } from '../utils/TimeUtil';

const DOMAIN = 0x0000;
const TAG = 'TuBanSys';
const PREFS_NAME = 'tuban_prefs';

export const KEY_LLM_BASE_URL = 'llm_base_url';
export const KEY_LLM_API_KEY = 'llm_api_key';
export const KEY_LLM_MODEL = 'llm_model';
export const KEY_LAST_PLAN = 'last_plan_json';
export const KEY_LAST_CONSTRAINTS = 'last_constraints_json';
export const KEY_LAST_SHARE_CODE = 'last_share_code';
export const KEY_DYNAMIC_BUNDLE = 'dynamic_poi_bundles_json';
export const KEY_PLACE_PREFS = 'place_prefs_json';
export const KEY_DEFAULT_BASE_URL = 'https://cn-beijing.maas.qianwenaiapi.com/compatible-mode/v1';
export const KEY_DEFAULT_MODEL = 'qwen3.7-plus';

/** 日历事件写入结果 */
export interface CalendarWriteResult {
  ok: boolean;
  eventIds: number[];
  message: string;
}

/** 清理「途伴」日历事件结果 */
export interface CalendarClearResult {
  ok: boolean;
  removed: number;
  message: string;
}

/**
 * 系统能力封装：权限、定位、通知、日历、首选项持久化。
 * 所有能力按"用前申请、用完释放"的原则封装，失败返回可读信息而不抛出。
 */
export class SystemServices {
  private static locationCallback: ((loc: geoLocationManager.Location) => void) | null = null;
  private static prefs: preferences.Preferences | null = null;

  // ---------------- 权限 ----------------

  /** 申请单个/一组权限，返回是否全部授予 */
  static async requestPermissions(context: common.UIAbilityContext, permissions: Permissions[]): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(context, permissions);
      if (result.authResults.length === 0) {
        return false;
      }
      for (const state of result.authResults) {
        if (state !== 0) {
          return false;
        }
      }
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'requestPermissions failed: %{public}s', err.message);
      return false;
    }
  }

  /** 申请定位权限（模糊 + 精确） */
  static async requestLocationPermission(context: common.UIAbilityContext): Promise<boolean> {
    const perms: Permissions[] = ['ohos.permission.APPROXIMATELY_LOCATION', 'ohos.permission.LOCATION'];
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(context, perms);
      // 近似定位（0）或精确（1）授予均可工作，两者皆拒绝才视为失败
      return result.authResults.length > 0 && (result.authResults[0] === 0 || result.authResults[1] === 0);
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'requestLocationPermission failed: %{public}s', err.message);
      return false;
    }
  }

  /** 申请日历读写权限 */
  static async requestCalendarPermission(context: common.UIAbilityContext): Promise<boolean> {
    return await SystemServices.requestPermissions(context,
      ['ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR']);
  }

  // ---------------- 定位 ----------------

  /** 获取一次当前位置；失败返回 null（调用方降级到模拟位置） */
  static async getCurrentLocation(): Promise<GeoPoint | null> {
    try {
      const request: geoLocationManager.CurrentLocationRequest = {
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        scenario: geoLocationManager.LocationRequestScenario.DAILY_LIFE_SERVICE,
        maxAccuracy: 200,
        timeoutMs: 6000
      };
      const loc = await geoLocationManager.getCurrentLocation(request);
      return { lat: loc.latitude, lng: loc.longitude, accuracy: loc.accuracy, fromMock: false };
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'getCurrentLocation failed: %{public}s', err.message);
      return null;
    }
  }

  /**
   * 把经纬度反查成可读地名（用于「出发地 / 返程地按定位」）。
   * 依赖系统地理编码服务，失败或无结果时返回空串，由调用方回退为「当前位置」。
   */
  static async reverseGeocode(point: GeoPoint): Promise<string> {
    try {
      const request: geoLocationManager.ReverseGeoCodeRequest = {
        latitude: point.lat,
        longitude: point.lng,
        maxItems: 1,
        locale: 'zh'
      };
      const list = await Promise.race([
        geoLocationManager.getAddressesFromLocation(request),
        new Promise<geoLocationManager.GeoAddress[]>((resolve: (value: geoLocationManager.GeoAddress[]) => void) => {
          setTimeout(() => {
            resolve([]);
          }, 3000);
        })
      ]);
      if (!Array.isArray(list) || list.length === 0) {
        return '';
      }
      const a = list[0];
      const parts: string[] = [];
      const candidates: (string | undefined)[] = [a.locality, a.administrativeArea, a.subLocality, a.roadName];
      for (const item of candidates) {
        if (typeof item === 'string' && item.length > 0 && parts.indexOf(item) < 0) {
          parts.push(item);
        }
      }
      if (parts.length > 0) {
        return parts.join('·').substring(0, 24);
      }
      if (typeof a.placeName === 'string' && a.placeName.length > 0) {
        return a.placeName.substring(0, 24);
      }
      return '';
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'reverseGeocode failed: %{public}s', err.message);
      return '';
    }
  }

  /** 开始连续定位（每 5 秒或移动 10 米回调一次） */
  static startLocationWatch(onChange: (point: GeoPoint) => void): boolean {
    try {
      if (SystemServices.locationCallback !== null) {
        SystemServices.stopLocationWatch();
      }
      const request: geoLocationManager.LocationRequest = {
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        scenario: geoLocationManager.LocationRequestScenario.DAILY_LIFE_SERVICE,
        timeInterval: 5,
        distanceInterval: 10,
        maxAccuracy: 100
      };
      const callback = (loc: geoLocationManager.Location): void => {
        const point: GeoPoint = { lat: loc.latitude, lng: loc.longitude, accuracy: loc.accuracy, fromMock: false };
        onChange(point);
      };
      SystemServices.locationCallback = callback;
      geoLocationManager.on('locationChange', request, callback);
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'startLocationWatch failed: %{public}s', err.message);
      return false;
    }
  }

  /** 停止连续定位并释放回调（务必在退出行程 / 页面销毁时调用） */
  static stopLocationWatch(): void {
    if (SystemServices.locationCallback !== null) {
      try {
        geoLocationManager.off('locationChange');
      } catch (e) {
        const err = e as Error;
        hilog.warn(DOMAIN, TAG, 'stopLocationWatch failed: %{public}s', err.message);
      }
      SystemServices.locationCallback = null;
    }
  }

  // ---------------- 通知 ----------------

  /** 申请通知授权 */
  static async requestNotification(context: common.UIAbilityContext): Promise<boolean> {
    try {
      await notificationManager.requestEnableNotification(context);
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification failed: %{public}s', err.message);
      return false;
    }
  }

  /** 发布本地通知 */
  static async publishNotification(id: number, title: string, text: string): Promise<boolean> {
    try {
      const request: notificationManager.NotificationRequest = {
        id: id,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text
          }
        }
      };
      await notificationManager.publish(request);
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'publishNotification failed: %{public}s', err.message);
      return false;
    }
  }

  // ---------------- 日历 ----------------

  /** 把行程逐站写入系统日历（需已授予日历权限） */
  static async writePlanToCalendar(context: common.UIAbilityContext, plan: Plan): Promise<CalendarWriteResult> {
    const ids: number[] = [];
    try {
      const manager = calendarManager.getCalendarManager(context);
      const calendar = await manager.getCalendar();
      for (const stop of plan.stopList) {
        const event: calendarManager.Event = {
          type: calendarManager.EventType.NORMAL,
          title: '途伴 · ' + stop.name,
          startTime: toTimestamp(plan.dateISO, stop.startMin),
          endTime: toTimestamp(plan.dateISO, stop.endMin),
          description: '人均 ¥' + stop.costPerPerson + ' · ' + stop.tags.join(' / ') + ' · ' + stop.tip,
          location: {
            location: stop.name,
            latitude: stop.lat,
            longitude: stop.lng
          },
          reminderTime: [10]
        };
        const id = await calendar.addEvent(event);
        ids.push(id);
      }
      return { ok: true, eventIds: ids, message: '已写入 ' + ids.length + ' 条日程' };
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'writePlanToCalendar failed: %{public}s', err.message);
      // 写入中途失败时回滚已创建的事件，避免留下半截日程
      if (ids.length > 0) {
        await SystemServices.removeCalendarEvents(context, ids);
      }
      return { ok: false, eventIds: [], message: '写入日历失败：' + err.message };
    }
  }

  /** 清理行程对应的旧日历事件（重规划/重新生成后避免留下过期条目） */
  static async removeCalendarEvents(context: common.UIAbilityContext, ids: number[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    try {
      const manager = calendarManager.getCalendarManager(context);
      const calendar = await manager.getCalendar();
      for (const id of ids) {
        await calendar.deleteEvent(id);
      }
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'removeCalendarEvents failed: %{public}s', err.message);
    }
  }

  /** 清除本应用写入系统日历的全部日程（用于清理历史残留与演示前复位） */
  static async clearAppCalendarEvents(context: common.UIAbilityContext): Promise<CalendarClearResult> {
    try {
      const manager = calendarManager.getCalendarManager(context);
      const calendar = await manager.getCalendar();
      const events = await calendar.getEvents();
      const ids: number[] = [];
      for (const ev of events) {
        if (ev.id !== undefined && ev.title !== undefined && ev.title.startsWith('途伴 · ')) {
          ids.push(ev.id);
        }
      }
      if (ids.length > 0) {
        await calendar.deleteEvents(ids);
      }
      return { ok: true, removed: ids.length, message: '已清除 ' + ids.length + ' 条「途伴」创建的系统日历日程' };
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'clearAppCalendarEvents failed: %{public}s', err.message);
      return { ok: false, removed: 0, message: '清理日历失败：' + err.message };
    }
  }

  // ---------------- 剪贴板（分享口令收发） ----------------

  /** 把文本写入系统剪贴板（不申请读取权限，只写无需授权） */
  static copyText(text: string): boolean {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      const board = pasteboard.getSystemPasteboard();
      board.setDataSync(data);
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'copyText failed: %{public}s', err.message);
      return false;
    }
  }

  /**
   * 尝试读取系统剪贴板文本。
   * 系统对读取剪贴板有安全限制（READ_PASTEBOARD 为系统级权限），未授权时返回空串，
   * 由调用方提示用户长按输入框手动粘贴。
   */
  static async readClipboardText(): Promise<string> {
    try {
      const board = pasteboard.getSystemPasteboard();
      const data = await board.getData();
      if (data === null || data === undefined || data.getRecordCount() === 0) {
        return '';
      }
      const text = data.getPrimaryText();
      return typeof text === 'string' ? text : '';
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'readClipboardText blocked: %{public}s', err.message);
      return '';
    }
  }

  // ---------------- 首选项持久化 ----------------

  private static async getPrefs(context: common.UIAbilityContext): Promise<preferences.Preferences | null> {
    if (SystemServices.prefs !== null) {
      return SystemServices.prefs;
    }
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      SystemServices.prefs = await preferences.getPreferences(context, options);
      return SystemServices.prefs;
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'getPreferences failed: %{public}s', err.message);
      return null;
    }
  }

  static async getString(context: common.UIAbilityContext, key: string, defValue: string): Promise<string> {
    const store = await SystemServices.getPrefs(context);
    if (store === null) {
      return defValue;
    }
    try {
      const value = await store.get(key, defValue);
      return typeof value === 'string' ? value : defValue;
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'getString failed: %{public}s', err.message);
      return defValue;
    }
  }

  static async putString(context: common.UIAbilityContext, key: string, value: string): Promise<void> {
    const store = await SystemServices.getPrefs(context);
    if (store === null) {
      return;
    }
    try {
      await store.put(key, value);
      await store.flush();
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'putString failed: %{public}s', err.message);
    }
  }

  static async removeKey(context: common.UIAbilityContext, key: string): Promise<void> {
    const store = await SystemServices.getPrefs(context);
    if (store === null) {
      return;
    }
    try {
      await store.delete(key);
      await store.flush();
    } catch (e) {
      const err = e as Error;
      hilog.warn(DOMAIN, TAG, 'removeKey failed: %{public}s', err.message);
    }
  }
}
