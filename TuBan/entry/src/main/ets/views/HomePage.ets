import { common } from '@kit.AbilityKit';
import { TripStore } from '../store/TripStore';
import { DESTINATIONS } from '../data/PoiData';
import { DestinationInfo, TransportMode, TripConstraints } from '../model/Models';
import { fmtMin } from '../utils/TimeUtil';

/** 首页：自然语言意图入口 + Agent 追问 + 最近行程 */
@ComponentV2
export struct HomePage {
  @Consumer('trip') store: TripStore = new TripStore();

  private examples: string[] = [
    '周六去古镇，9 点出发，18 点前回，人均 200，要能停车，阿哲不吃辣',
    '周日 2 人自驾去白鹭湾艺术村，10 点出发，17 点前到家，人均 150，要能停车，朋友不吃辣',
    '周六 3 人自驾去青溪古镇，8 点半出发，20 点前回来，人均 120，不吃辣，要停车',
    '周六去青溪古镇，9 点出发，12 点前回，人均 60，要停车'
  ];
  private exampleLabels: string[] = ['古镇一日 · 需追问', '白鹭湾 · 完整约束', '预算收紧', '时间过短 · 无解'];

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private submit(): void {
    void this.store.generate(this.ctx(), this.store.inputText);
  }

  private followUpText(): string {
    return this.store.intent !== null ? this.store.intent.followUp : '';
  }

  private missingHas(key: string): boolean {
    const intent = this.store.intent;
    if (intent === null) {
      return false;
    }
    return intent.missing.indexOf(key) >= 0;
  }

  private constraintChips(): string[] {
    const c: TripConstraints | null = this.store.constraints;
    if (c === null) {
      return [];
    }
    const list: string[] = [];
    if (c.destinationId !== '') {
      list.push(c.destinationName);
    }
    list.push(fmtMin(c.startMin) + '–' + fmtMin(c.endMin));
    list.push('人均 ¥' + c.budgetPerPerson);
    list.push(c.people + ' 人');
    if (c.transport === TransportMode.DRIVE) {
      list.push('自驾');
    } else if (c.transport === TransportMode.TRANSIT) {
      list.push('公共交通');
    }
    for (const d of c.dietary) {
      list.push(d);
    }
    if (c.needParking) {
      list.push('需停车');
    }
    return list;
  }

  private planTitle(): string {
    const p = this.store.plan;
    return p !== null ? p.title : '';
  }

  private planMeta(): string {
    const p = this.store.plan;
    if (p === null) {
      return '';
    }
    return p.stopList.length + ' 站 · 人均 ¥' + p.totalCostPerPerson + ' / 预算 ¥' + p.budgetPerPerson +
      (p.calendarSynced ? ' · 已写入日历' : '');
  }

  @Builder
  hero() {
    Column() {
      Row() {
        Row() {
          Text('途')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand'))
            .textAlign(TextAlign.Center)
            .lineHeight(34)
            .width(34)
            .height(34)
            .backgroundColor('#F2FFFFFF')
            .borderRadius(11)
          Column() {
            Text('途伴')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.white'))
            Text('TuBan · 短途出行 Agent')
              .fontSize(10)
              .fontColor($r('app.color.hero_text_dim'))
              .margin({ top: 1 })
          }
          .alignItems(HorizontalAlign.Start)
          .margin({ left: 10 })
        }

        Blank()

        Text('设置')
          .fontSize(13)
          .fontColor($r('app.color.white'))
          .padding({ left: 13, right: 13, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor('#26FFFFFF')
          .onClick(() => {
            this.store.openSettings();
          })
      }
      .width('100%')

      Text('一句话，安排好一整个周末。')
        .fontSize(25)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.white'))
        .margin({ top: 22 })
        .lineHeight(34)
      Text('把群里的攻略、反复切换的地图和口头约定，收敛成一条会随现实变化自动更新的时间轴。')
        .fontSize(13)
        .fontColor($r('app.color.hero_text_dim'))
        .margin({ top: 8 })
        .lineHeight(20)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 42 })
    .alignItems(HorizontalAlign.Start)
    .linearGradient({ angle: 160, colors: [[$r('app.color.brand'), 0.0], [$r('app.color.brand_dark'), 1.0]] })
    .borderRadius({ bottomLeft: 28, bottomRight: 28 })
  }

  @Builder
  inputCard() {
    Column() {
      Row() {
        Text('你想怎么过这一天？')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Blank()
        Text(this.store.llm.apiKey.length > 0 ? '在线 LLM 已配置' : '离线规则模式')
          .fontSize(11)
          .fontColor(this.store.llm.apiKey.length > 0 ? $r('app.color.brand') : $r('app.color.ink_3'))
          .backgroundColor(this.store.llm.apiKey.length > 0 ? $r('app.color.brand_soft') : $r('app.color.page_bg'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(10)
      }
      .width('100%')

      TextArea({
        text: this.store.inputText,
        placeholder: '例如：周六去古镇，9 点出发，18 点前回，人均 200，要能停车，阿哲不吃辣'
      })
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.ink_3'))
        .backgroundColor('#F4F8F7')
        .borderRadius(14)
        .height(100)
        .width('100%')
        .margin({ top: 12 })
        .onChange((value: string) => {
          this.store.inputText = value;
        })

      Scroll() {
        Row() {
          ForEach(this.examples, (item: string, index: number) => {
            Text(this.exampleLabels[index])
              .fontSize(12)
              .fontColor($r('app.color.ink_2'))
              .padding({ left: 11, right: 11, top: 7, bottom: 7 })
              .backgroundColor('#F3F7F6')
              .borderRadius(14)
              .margin({ right: 8 })
              .onClick(() => {
                this.store.inputText = item;
              })
          })
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ top: 10 })
      .align(Alignment.Start)

      Button() {
        Row() {
          if (this.store.phase === 'working') {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.white'))
              .margin({ right: 8 })
          }
          Text(this.store.phase === 'working' ? 'Agent 正在规划…' : '生成行程 · Agent 规划')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.white'))
        }
      }
      .width('100%')
      .height(50)
      .borderRadius(16)
      .backgroundColor($r('app.color.brand'))
      .margin({ top: 14 })
      .enabled(this.store.phase !== 'working')
      .onClick(() => {
        this.submit();
      })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(22)
    .shadow({ radius: 20, color: '#160A5F54', offsetX: 0, offsetY: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  followUpCard() {
    Column() {
      Row() {
        Text('Agent 追问')
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(9)
        Text('补上这一项就能开始规划')
          .fontSize(12)
          .fontColor($r('app.color.ink_3'))
          .margin({ left: 8 })
      }

      Text(this.followUpText())
        .fontSize(15)
        .fontColor($r('app.color.ink'))
        .margin({ top: 10 })
        .lineHeight(23)

      if (this.constraintChips().length > 0) {
        Text('已理解：' + this.constraintChips().join(' · '))
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .margin({ top: 10 })
          .lineHeight(18)
      }

      if (this.missingHas('destination')) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(DESTINATIONS, (d: DestinationInfo) => {
            Text('去「' + d.name + '」')
              .fontSize(14)
              .fontColor($r('app.color.brand'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(12)
              .margin({ right: 8, top: 10 })
              .onClick(() => {
                void this.store.resolveFollowUp('destination', d.id);
              })
          }, (d: DestinationInfo) => d.id)
        }
        .width('100%')
      }

      if (this.missingHas('transport')) {
        Row() {
          Text('自驾')
            .fontSize(14)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 18, right: 18, top: 10, bottom: 10 })
            .borderRadius(12)
            .margin({ right: 8 })
            .onClick(() => {
              void this.store.resolveFollowUp('transport', 'drive');
            })
          Text('公共交通')
            .fontSize(14)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 18, right: 18, top: 10, bottom: 10 })
            .borderRadius(12)
            .onClick(() => {
              void this.store.resolveFollowUp('transport', 'transit');
            })
          Blank()
          Text('重新输入')
            .fontSize(13)
            .fontColor($r('app.color.ink_3'))
            .onClick(() => {
              this.store.resetFlow();
            })
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .border({ width: { left: 3 }, color: $r('app.color.accent') })
    .margin({ top: 14 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  workingCard() {
    Row() {
      LoadingProgress()
        .width(22)
        .height(22)
        .color($r('app.color.brand'))
      Column() {
        Text('Agent 正在规划行程')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text(this.store.llm.apiKey.length > 0
          ? '意图识别 → 约束抽取 → 工具调用 → 时间窗求解'
          : '离线规则引擎：识别约束 → 检索点位 → 时间窗求解')
          .fontSize(12)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 4 })
          .lineHeight(18)
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12 })
      .layoutWeight(1)
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(18)
    .margin({ top: 14 })
  }

  @Builder
  continueCard() {
    Row() {
      Column() {
        Text(this.store.restoredFromDisk ? '上次的行程已恢复' : '上次的行程')
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(9)
        Text(this.planTitle())
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .margin({ top: 8 })
        Text(this.planMeta())
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .margin({ top: 4 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('查看 ›')
        .fontSize(14)
        .fontColor($r('app.color.brand'))
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(18)
    .margin({ top: 14 })
    .onClick(() => {
      this.store.continueSavedPlan();
    })
  }

  @Builder
  featureCard(title: string, sub: string, tint: ResourceColor) {
    Column() {
      Row()
        .width(10)
        .height(10)
        .borderRadius(5)
        .backgroundColor(tint)
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .margin({ top: 9 })
      Text(sub)
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .margin({ top: 4 })
        .lineHeight(16)
    }
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .backgroundColor($r('app.color.card'))
    .borderRadius(16)
    .layoutWeight(1)
    .height(104)
  }

  build() {
    Scroll() {
      Column() {
        this.hero()

        Column() {
          this.inputCard()

          Row() {
            Column() {
              Text('已收到同行者的分享口令？')
                .fontSize(12)
                .fontColor($r('app.color.ink_2'))
              Text('粘贴口令即可导入同一份行程时间轴')
                .fontSize(11)
                .fontColor($r('app.color.ink_3'))
                .margin({ top: 3 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('导入同行行程 ›')
              .fontSize(13)
              .fontColor($r('app.color.brand'))
              .fontWeight(FontWeight.Medium)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 11, bottom: 11 })
          .backgroundColor($r('app.color.card'))
          .borderRadius(14)
          .margin({ top: 10 })
          .onClick(() => {
            this.store.openSharePage();
          })

          if (this.store.phase === 'clarifying') {
            this.followUpCard()
          }
          if (this.store.phase === 'working') {
            this.workingCard()
          }
          if (this.store.plan !== null && this.store.phase !== 'working' && this.store.phase !== 'clarifying'
            && this.store.phase !== 'infeasible') {
            this.continueCard()
          }

          Row({ space: 8 }) {
            this.featureCard('离线可规划', '断网时自动降级为本地规则与 POI 缓存', $r('app.color.brand'))
            this.featureCard('到点提醒', '定位 + 地理提醒，靠近下一站自动通知', $r('app.color.accent'))
            this.featureCard('异常重排', '排队、降雨、闭店一键给出替代方案', $r('app.color.warn'))
          }
          .width('100%')
          .margin({ top: 18 })

          Text('POI 知识库与求解引擎全程离线可用 · 行程与 API Key 仅保存在本机')
            .fontSize(11)
            .fontColor($r('app.color.ink_3'))
            .margin({ top: 18 })
            .textAlign(TextAlign.Center)
            .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .margin({ top: -26 })
      }
      .width('100%')
      .padding({ bottom: 30 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.page_bg'))
    .align(Alignment.Top)
  }
}
