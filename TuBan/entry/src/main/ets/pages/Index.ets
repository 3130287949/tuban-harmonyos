import { common } from '@kit.AbilityKit';
import { TripStore } from '../store/TripStore';
import { HomePage } from '../views/HomePage';
import { PlanPage } from '../views/PlanPage';
import { SettingsPage } from '../views/SettingsPage';
import { SharePage } from '../views/SharePage';

@Entry
@ComponentV2
struct Index {
  /** 全局唯一状态仓库，通过 @Provider 注入到所有子页面 */
  @Provider('trip') store: TripStore = new TripStore();
  @Local stack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.store.navStack = this.stack;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store.init(context);
  }

  aboutToDisappear(): void {
    this.store.releaseTracking();
  }

  /** 全局轻提示：任何页面调用 store.toast() 都会走这里 */
  @Monitor('store.noticeSeq')
  onNoticeChange(monitor: IMonitor): void {
    if (this.store.notice.length > 0) {
      this.getUIContext().getPromptAction().showToast({
        message: this.store.notice,
        duration: 2600
      });
    }
  }

  @Builder
  PageMap(name: string) {
    if (name === 'plan') {
      PlanPage()
    } else if (name === 'settings') {
      SettingsPage()
    } else if (name === 'share') {
      SharePage()
    }
  }

  build() {
    Navigation(this.stack) {
      HomePage()
    }
    .navDestination(this.PageMap)
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideToolBar(true)
    .backgroundColor($r('app.color.page_bg'))
  }
}
