import { TripStore } from '../store/TripStore';
import { Plan, PlanStop } from '../model/Models';
import { dateDisplay, fmtMin } from '../utils/TimeUtil';

/** 同行共享页：分享口令导出 + 同行者行程导入（不依赖账号与服务器） */
@ComponentV2
export struct SharePage {
  @Consumer('trip') store: TripStore = new TripStore();

  aboutToAppear(): void {
    this.store.refreshShareCode();
  }

  private plan(): Plan | null {
    return this.store.plan;
  }

  private chain(p: Plan): string {
    return p.stopList.map((s: PlanStop) => fmtMin(s.startMin) + ' ' + s.name).join(' → ');
  }

  private importMessageColor(): ResourceColor {
    if (this.store.importMessage.startsWith('导入成功')) {
      return $r('app.color.brand');
    }
    return $r('app.color.danger');
  }

  private importMessageBg(): ResourceColor {
    if (this.store.importMessage.startsWith('导入成功')) {
      return $r('app.color.brand_soft');
    }
    return $r('app.color.danger_soft');
  }

  @Builder
  topBar() {
    Row() {
      Text('‹')
        .fontSize(32)
        .fontColor($r('app.color.ink'))
        .width(40)
        .height(40)
        .textAlign(TextAlign.Center)
        .lineHeight(36)
        .onClick(() => {
          this.store.goBack();
        })
      Text('同行共享')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ left: 4 })
      Blank()
      Text('本地口令 · 不经过服务器')
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
    }
    .width('100%')
    .height(56)
    .padding({ left: 8, right: 16 })
  }

  @Builder
  exportCard() {
    Column() {
      Row() {
        Text('分享给同行者')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Blank()
        if (this.plan() !== null) {
          Text('v' + this.plan()!.revision + ' · ' + this.plan()!.stopList.length + ' 站')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
      }
      .width('100%')

      if (this.plan() === null) {
        Text('还没有可分享的行程。先回首页用一句话生成方案，再回来复制口令。')
          .fontSize(13)
          .fontColor($r('app.color.ink_2'))
          .lineHeight(20)
          .margin({ top: 10 })
          .width('100%')
        Button('回首页生成行程')
          .fontSize(14)
          .fontColor($r('app.color.white'))
          .backgroundColor($r('app.color.brand'))
          .height(42)
          .borderRadius(12)
          .width('100%')
          .margin({ top: 12 })
          .onClick(() => {
            this.store.goBack();
          })
      } else {
        Text(this.plan()!.title + ' · ' + dateDisplay(this.plan()!.dateISO))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .margin({ top: 10 })
          .width('100%')
        Text(fmtMin(this.plan()!.startMin) + ' 出发 · ' + this.chain(this.plan()!) + ' · ' +
          fmtMin(this.plan()!.returnEndMin) + ' 到家 · 人均 ¥' + this.plan()!.totalCostPerPerson +
          ' / 预算 ¥' + this.plan()!.budgetPerPerson + ' · ' + this.plan()!.people + ' 人')
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .lineHeight(18)
          .margin({ top: 5 })
          .width('100%')

        Text('把下面这串口令发给同行者（微信 / 短信均可）：对方打开途伴 → 首页「导入同行口令」→ 粘贴，就能看到同一份时间轴，也能直接写入自己的日历。')
          .fontSize(12)
          .fontColor($r('app.color.ink_3'))
          .lineHeight(18)
          .margin({ top: 10 })
          .width('100%')

        Scroll() {
          Text(this.store.shareCode)
            .fontSize(10)
            .fontColor($r('app.color.ink_2'))
            .lineHeight(15)
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .constraintSize({ maxHeight: 128 })
        .padding(10)
        .backgroundColor('#F4F8F7')
        .borderRadius(12)
        .margin({ top: 10 })
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)

        Row({ space: 8 }) {
          Button('复制分享口令')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.white'))
            .backgroundColor($r('app.color.brand'))
            .height(44)
            .borderRadius(13)
            .layoutWeight(2)
            .onClick(() => {
              void this.store.copyShareCode();
            })
          Button('刷新口令')
            .fontSize(13)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .height(44)
            .borderRadius(13)
            .layoutWeight(1)
            .onClick(() => {
              this.store.refreshShareCode();
              this.store.toast('已按当前方案刷新分享口令');
            })
        }
        .width('100%')
        .margin({ top: 12 })

        Text('口令只包含目的地、约束与时间轴，不含 API Key、账号或你的实时位置。完成后若调整/重规划了方案，口令会变化，重新复制发给同行者即可。')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .lineHeight(17)
          .margin({ top: 10 })
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  importCard() {
    Column() {
      Text('导入同行者的行程')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text('粘贴同行者发来的 TUBAN1. 开头口令，途伴会在本机还原同一份时间轴与约束；导入后可以写入日历、调整方案或现场校准。')
        .fontSize(12)
        .fontColor($r('app.color.ink_2'))
        .lineHeight(18)
        .margin({ top: 6 })
        .width('100%')

      TextArea({ text: this.store.importText, placeholder: '在这里粘贴同行者的分享口令（TUBAN1. 开头）' })
        .fontSize(12)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.ink_3'))
        .backgroundColor('#F4F8F7')
        .borderRadius(12)
        .height(96)
        .width('100%')
        .margin({ top: 12 })
        .onChange((value: string) => {
          this.store.importText = value;
        })

      Row({ space: 8 }) {
        Button('粘贴剪贴板并导入')
          .fontSize(13)
          .fontColor($r('app.color.brand'))
          .backgroundColor($r('app.color.brand_soft'))
          .height(42)
          .borderRadius(12)
          .layoutWeight(1)
          .onClick(() => {
            void this.store.importFromClipboard();
          })
        Button('导入输入框口令')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.white'))
          .backgroundColor($r('app.color.brand'))
          .height(42)
          .borderRadius(12)
          .layoutWeight(1)
          .onClick(() => {
            void this.store.importShareText(this.store.importText);
          })
      }
      .width('100%')
      .margin({ top: 10 })

      Button('用本机刚复制的口令导入（同设备演示）')
        .fontSize(12)
        .fontColor($r('app.color.ink_2'))
        .backgroundColor($r('app.color.page_bg'))
        .height(40)
        .borderRadius(12)
        .width('100%')
        .margin({ top: 8 })
        .onClick(() => {
          void this.store.useLastShareCode();
        })

      if (this.store.importMessage.length > 0) {
        Text(this.store.importMessage)
          .fontSize(12)
          .fontColor(this.importMessageColor())
          .backgroundColor(this.importMessageBg())
          .lineHeight(18)
          .padding(10)
          .borderRadius(10)
          .margin({ top: 10 })
          .width('100%')
      }

      Text('说明：系统对读取剪贴板有安全限制；若「粘贴剪贴板并导入」提示受限，请长按上方输入框手动粘贴口令。同一设备可用「刚复制的口令」快速演示导入流程。')
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .lineHeight(17)
        .margin({ top: 12 })
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .margin({ top: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    NavDestination() {
      Column() {
        this.topBar()
        Scroll() {
          Column() {
            this.exportCard()
            this.importCard()
            Text('同行共享基于本地分享口令，不采集通讯录、不经过服务器；写入日历、定位与提醒都只在本机进行。')
              .fontSize(11)
              .fontColor($r('app.color.ink_3'))
              .lineHeight(17)
              .margin({ top: 16 })
              .width('100%')
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 40 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_bg'))
    }
    .hideTitleBar(true)
  }
}
