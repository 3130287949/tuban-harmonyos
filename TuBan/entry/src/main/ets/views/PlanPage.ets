import { common } from '@kit.AbilityKit';
import { TripStore } from '../store/TripStore';
import {
  AgentTrace,
  DisruptionType,
  Plan,
  PlanStop,
  Poi,
  PoiType,
  PREF_OPTIONS,
  ReplanOption,
  TransportMode,
  TripConstraints
} from '../model/Models';
import { DESTINATIONS, getPoi } from '../data/PoiData';
import { DestinationInfo } from '../model/Models';
import { dateDisplay, fmtDistance, fmtMin } from '../utils/TimeUtil';

const TYPE_FOOD_COLOR = '#B4690E';
const TYPE_FOOD_BG = '#FDF3E3';
const TYPE_SIGHT_COLOR = '#0E7A6B';
const TYPE_SIGHT_BG = '#E1F3EF';
const TYPE_EXP_COLOR = '#7C4DBE';
const TYPE_EXP_BG = '#F1EAFB';

/** 行程页：时间轴 + Agent 轨迹 + 系统能力动作 + 异常重规划 */
@ComponentV2
export struct PlanPage {
  @Consumer('trip') store: TripStore = new TripStore();
  @Local expandedPoiId: string = '';
  @Local showTrace: boolean = true;

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private plan(): Plan | null {
    return this.store.plan;
  }

  private constraints(): TripConstraints | null {
    return this.store.constraints;
  }

  private dateLine(p: Plan): string {
    const transport = p.transport === TransportMode.DRIVE ? '自驾' : '公共交通';
    return dateDisplay(p.dateISO) + ' · ' + transport;
  }

  private modeLabel(p: Plan): string {
    return p.generatedBy === 'llm' ? '在线 LLM 参与' : '离线规则规划';
  }

  private showDegradeNote(): boolean {
    return this.store.degradeReason.length > 0;
  }

  private hasParkingConstraint(): boolean {
    const c = this.constraints();
    return c !== null && c.needParking;
  }

  private chipsOf(p: Plan): string[] {
    const list: string[] = [];
    list.push(fmtMin(p.startMin) + '–' + fmtMin(p.endMin));
    list.push('人均 ¥' + p.budgetPerPerson);
    list.push(p.people + ' 人');
    list.push(p.transport === TransportMode.DRIVE ? '自驾' : '公共交通');
    for (const d of p.dietary) {
      list.push(d);
    }
    for (const pref of p.preferences) {
      if (list.indexOf(pref) < 0) {
        list.push(pref);
      }
    }
    if (this.hasParkingConstraint()) {
      list.push('需停车');
    }
    return list;
  }

  private traceStatusColor(status: string): string {
    if (status === 'done') {
      return '#0E7A6B';
    }
    if (status === 'fallback') {
      return '#E07B33';
    }
    if (status === 'failed') {
      return '#C0392B';
    }
    return '#8B9A97';
  }

  private traceStatusLabel(status: string): string {
    if (status === 'done') {
      return '完成';
    }
    if (status === 'fallback') {
      return '降级';
    }
    if (status === 'failed') {
      return '失败';
    }
    return '本地';
  }

  private typeLabel(type: PoiType): string {
    if (type === PoiType.FOOD) {
      return '用餐';
    }
    if (type === PoiType.EXPERIENCE) {
      return '体验';
    }
    return '景点';
  }

  private typeColor(type: PoiType): string {
    if (type === PoiType.FOOD) {
      return TYPE_FOOD_COLOR;
    }
    if (type === PoiType.EXPERIENCE) {
      return TYPE_EXP_COLOR;
    }
    return TYPE_SIGHT_COLOR;
  }

  private typeBg(type: PoiType): string {
    if (type === PoiType.FOOD) {
      return TYPE_FOOD_BG;
    }
    if (type === PoiType.EXPERIENCE) {
      return TYPE_EXP_BG;
    }
    return TYPE_SIGHT_BG;
  }

  private isNextStop(p: Plan, stop: PlanStop): boolean {
    return this.store.activeTrip && p.activeIndex < p.stopList.length &&
      p.stopList[p.activeIndex].poiId === stop.poiId && !stop.arrived;
  }

  private poiDesc(poiId: string): string {
    const poi: Poi | undefined = getPoi(poiId);
    return poi !== undefined ? poi.desc : '';
  }

  private poiHours(poiId: string): string {
    const poi: Poi | undefined = getPoi(poiId);
    if (poi === undefined) {
      return '';
    }
    return '营业时间 ' + fmtMin(poi.openMin) + '–' + fmtMin(poi.closeMin) + ' · 评分 ' + poi.rating.toFixed(1) +
      (poi.indoor ? ' · 室内' : ' · 户外') + (poi.parking ? ' · 有车位' : ' · 无专属车位');
  }

  private toggleStop(poiId: string): void {
    this.expandedPoiId = this.expandedPoiId === poiId ? '' : poiId;
  }

  private budgetPercent(p: Plan): string {
    if (p.budgetPerPerson <= 0) {
      return '0%';
    }
    const pct = Math.min(100, Math.round(p.totalCostPerPerson * 100 / p.budgetPerPerson));
    return pct + '%';
  }

  private foodCost(p: Plan): number {
    let sum = 0;
    for (const s of p.stopList) {
      if (s.type === PoiType.FOOD) {
        sum += s.costPerPerson;
      }
    }
    return sum;
  }

  private playCost(p: Plan): number {
    let sum = 0;
    for (const s of p.stopList) {
      if (s.type !== PoiType.FOOD) {
        sum += s.costPerPerson;
      }
    }
    return sum;
  }

  private remainingPerPerson(p: Plan): number {
    return p.budgetPerPerson - p.totalCostPerPerson;
  }

  private triggerLabel(trigger: DisruptionType): string {
    if (trigger === DisruptionType.RAIN) {
      return '突发降雨';
    }
    if (trigger === DisruptionType.CROWD) {
      return '主景点排队超过 60 分钟';
    }
    return '下一站临时闭店';
  }

  private deltaSummary(opt: ReplanOption): string {
    const cost = opt.deltaCost === 0 ? '人均不变' :
      (opt.deltaCost > 0 ? '人均 +¥' + opt.deltaCost : '人均 −¥' + (-opt.deltaCost));
    const time = opt.deltaMin === 0 ? '返程时间不变' :
      (opt.deltaMin > 0 ? '返程晚 ' + opt.deltaMin + ' 分钟' : '返程早 ' + (-opt.deltaMin) + ' 分钟');
    return cost + ' · ' + time;
  }

  private deltaColor(opt: ReplanOption): string {
    if (opt.deltaCost > 0 || opt.deltaMin > 15) {
      return '#B4690E';
    }
    return '#0E7A6B';
  }

  private previewChain(plan: Plan): string {
    const names = plan.stopList.map((s: PlanStop) => fmtMin(s.startMin) + ' ' + s.name).join(' → ');
    return names + ' → ' + fmtMin(plan.returnStartMin) + ' 返程';
  }

  private stopTypeText(stop: PlanStop): string {
    return this.typeLabel(stop.type);
  }

  private conflicts(): string[] {
    const f = this.store.feasibility;
    return f !== null ? f.conflicts : [];
  }

  private suggestionsList(): string[] {
    const f = this.store.feasibility;
    return f !== null ? f.suggestions : [];
  }

  private destMissing(): boolean {
    const c = this.constraints();
    return c !== null && c.destinationId === '';
  }

  private narrateFallback(): boolean {
    for (const t of this.store.traceList) {
      if (t.step === 'narrate' && t.status === 'fallback') {
        return true;
      }
    }
    return false;
  }

  private editValueText(kind: string): string {
    if (kind === 'people') {
      return this.store.editPeople + ' 人';
    }
    if (kind === 'budget') {
      return '¥' + this.store.editBudget;
    }
    if (kind === 'start') {
      return fmtMin(this.store.editStartMin);
    }
    return fmtMin(this.store.editEndMin);
  }

  private editRowLabel(kind: string): string {
    if (kind === 'people') {
      return '同行人数';
    }
    if (kind === 'budget') {
      return '人均预算';
    }
    if (kind === 'start') {
      return '出发时间';
    }
    return '返程到家';
  }

  private prefSelected(pref: string): boolean {
    return this.store.editPrefs.indexOf(pref) >= 0;
  }

  // ==================== 头部 ====================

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
      Text('行程方案')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ left: 4 })
      Blank()
      if (this.plan() !== null) {
        Text(this.plan()!.generatedBy === 'llm' ? '在线 LLM' : '离线模式')
          .fontSize(11)
          .fontColor(this.plan()!.generatedBy === 'llm' ? $r('app.color.brand') : $r('app.color.warn'))
          .backgroundColor(this.plan()!.generatedBy === 'llm' ? $r('app.color.brand_soft') : $r('app.color.warn_soft'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(10)
      }
    }
    .width('100%')
    .height(56)
    .padding({ left: 8, right: 16 })
  }

  // ==================== 概览卡片 ====================

  @Builder
  summaryCard(p: Plan) {
    Column() {
      Row() {
        Text(this.dateLine(p))
          .fontSize(12)
          .fontColor($r('app.color.brand'))
          .backgroundColor($r('app.color.brand_soft'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(9)
        Blank()
        Text('v' + p.revision)
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
      }
      .width('100%')

      Text(p.title)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ top: 10 })

      Row({ space: 6 }) {
        Text(this.modeLabel(p))
          .fontSize(11)
          .fontColor(p.generatedBy === 'llm' ? $r('app.color.brand') : $r('app.color.warn'))
          .backgroundColor(p.generatedBy === 'llm' ? $r('app.color.brand_soft') : $r('app.color.warn_soft'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
        if (p.revision > 1) {
          Text('已重排')
            .fontSize(11)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.accent_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
        if (p.calendarSynced) {
          Text('日历已同步')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
        if (p.syncedPeers > 0) {
          Text('已同步同行者')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
      }
      .margin({ top: 8 })

      // Agent 解读
      Column() {
        Row() {
          Row()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor($r('app.color.brand'))
          Text('Agent 解读')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .fontWeight(FontWeight.Medium)
            .margin({ left: 6 })
          Blank()
          Text(p.summaryBy === 'llm' ? 'LLM 生成' : '本地模板')
            .fontSize(10)
            .fontColor($r('app.color.ink_3'))
        }
        .width('100%')

        Text(p.summary)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .lineHeight(22)
          .margin({ top: 8 })
          .width('100%')

        if (p.summaryBy === 'local' && this.narrateFallback()) {
          Text('在线解读未在 30 秒内返回，已自动回退本地模板；时间轴与预算已正常求解，不受影响。')
            .fontSize(11)
            .fontColor($r('app.color.warn'))
            .lineHeight(16)
            .margin({ top: 6 })
            .width('100%')
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor('#F6FAF9')
      .borderRadius(12)
      .margin({ top: 12 })
      .alignItems(HorizontalAlign.Start)

      // 约束回执
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.chipsOf(p), (chip: string) => {
          Text(chip)
            .fontSize(11)
            .fontColor($r('app.color.ink_2'))
            .backgroundColor($r('app.color.page_bg'))
            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
            .borderRadius(9)
            .margin({ right: 6, top: 6 })
        }, (chip: string) => chip)
      }
      .width('100%')
      .margin({ top: 4 })

      if (this.showDegradeNote()) {
        Row() {
          Text('在线模型不可用，已降级为离线规则模式：' + this.store.degradeReason)
            .fontSize(11)
            .fontColor($r('app.color.warn'))
            .lineHeight(16)
            .layoutWeight(1)
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.warn_soft'))
        .borderRadius(10)
        .margin({ top: 10 })
      }

      if (p.warnings.length > 0) {
        Column() {
          ForEach(p.warnings, (w: string) => {
            Row() {
              Text('·')
                .fontSize(12)
                .fontColor($r('app.color.warn'))
                .margin({ right: 6 })
              Text(w)
                .fontSize(12)
                .fontColor($r('app.color.warn'))
                .lineHeight(18)
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 2 })
            .alignItems(VerticalAlign.Top)
          }, (w: string) => w)
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.warn_soft'))
        .borderRadius(12)
        .margin({ top: 10 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(22)
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== Agent 轨迹 ====================

  @Builder
  traceCard() {
    Column() {
      Row() {
        Text('Agent 执行轨迹')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text(this.store.traceList.length + ' 步')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ left: 8 })
        Blank()
        Text(this.showTrace ? '收起' : '展开')
          .fontSize(12)
          .fontColor($r('app.color.brand'))
      }
      .width('100%')
      .onClick(() => {
        this.showTrace = !this.showTrace;
      })

      if (this.showTrace) {
        Column() {
          ForEach(this.store.traceList, (item: AgentTrace, index: number) => {
            Row() {
              Column() {
                Row()
                  .width(9)
                  .height(9)
                  .borderRadius(5)
                  .backgroundColor(this.traceStatusColor(item.status))
                  .margin({ top: 4 })
                if (index < this.store.traceList.length - 1) {
                  Column()
                    .width(1.5)
                    .height(38)
                    .backgroundColor($r('app.color.line'))
                    .margin({ top: 4 })
                }
              }
              .width(16)
              .alignItems(HorizontalAlign.Start)

              Column() {
                Row() {
                  Text(item.label)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                  Text(this.traceStatusLabel(item.status))
                    .fontSize(10)
                    .fontColor(this.traceStatusColor(item.status))
                    .margin({ left: 6 })
                  Blank()
                  if (item.ms > 0) {
                    Text(item.ms + ' ms')
                      .fontSize(10)
                      .fontColor($r('app.color.ink_3'))
                  }
                }
                .width('100%')

                Text(item.detail)
                  .fontSize(11)
                  .fontColor($r('app.color.ink_2'))
                  .lineHeight(17)
                  .margin({ top: 3 })
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 4, bottom: 10 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (item: AgentTrace, index: number) => item.step + '_' + index)
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .margin({ top: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== 时间轴 ====================

  @Builder
  timelineStart(p: Plan) {
    Row() {
      Column() {
        Text(fmtMin(p.startMin))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.brand'))
        Text('出发')
          .fontSize(10)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 2 })
      }
      .width(48)
      .alignItems(HorizontalAlign.Start)

      Column() {
        Row()
          .width(12)
          .height(12)
          .borderRadius(6)
          .backgroundColor($r('app.color.brand'))
        Column()
          .width(1.5)
          .height(52)
          .backgroundColor($r('app.color.line'))
          .margin({ top: 4 })
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)

      Column() {
        Text('从 ' + p.originName + ' 出发')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text((p.transport === TransportMode.DRIVE ? '自驾 ' : '公共交通 ') + p.outboundMin + ' 分钟' +
          (p.transport === TransportMode.DRIVE ? ' · 约 ' + p.outboundKm + ' km' : ' · 含接驳步行'))
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ bottom: 14 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  timelineStop(p: Plan, stop: PlanStop) {
    Row() {
      Column() {
        Text(fmtMin(stop.startMin))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text(fmtMin(stop.endMin))
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 1 })
        Text(stop.durationMin + ' 分钟')
          .fontSize(10)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 2 })
      }
      .width(48)
      .alignItems(HorizontalAlign.Start)

      Column() {
        Row()
          .width(12)
          .height(12)
          .borderRadius(6)
          .backgroundColor(stop.arrived ? $r('app.color.brand') :
            (stop.replaced ? $r('app.color.accent') : $r('app.color.card')))
          .border({ width: 2, color: stop.replaced ? $r('app.color.accent') : $r('app.color.brand') })
        if (p.stopList.indexOf(stop) < p.stopList.length - 1) {
          Column()
            .width(1.5)
            .height(112)
            .backgroundColor($r('app.color.line'))
            .margin({ top: 4 })
        }
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)

      Column() {
        Column() {
          if (stop.transitFrom.length > 0) {
            Text('从 ' + stop.transitFrom + ' 出发 · ' + stop.transitMin + ' 分钟' +
              (stop.transitKm > 1 ? ' · ' + stop.transitKm.toFixed(1) + ' km' : ' · 步行'))
              .fontSize(10)
              .fontColor($r('app.color.ink_3'))
              .margin({ bottom: 6 })
              .width('100%')
          }

          Row() {
            Text(stop.name)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.stopTypeText(stop))
              .fontSize(10)
              .fontColor(this.typeColor(stop.type))
              .backgroundColor(this.typeBg(stop.type))
              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
              .borderRadius(7)
              .margin({ left: 6 })
          }
          .width('100%')

          Row() {
            Text(stop.costPerPerson === 0 ? '人均 免费' : '人均 ¥' + stop.costPerPerson)
              .fontSize(12)
              .fontColor($r('app.color.ink_2'))
            Text(' · ' + stop.tags.join(' / '))
              .fontSize(12)
              .fontColor($r('app.color.ink_3'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 2 })
          }
          .width('100%')
          .margin({ top: 5 })

          if (stop.tip.length > 0) {
            Text(stop.tip)
              .fontSize(11)
              .fontColor($r('app.color.ink_2'))
              .lineHeight(17)
              .margin({ top: 6 })
              .width('100%')
          }

          if (stop.arrived || stop.replaced || this.isNextStop(p, stop)) {
            Row({ space: 6 }) {
              if (stop.arrived) {
                Text('已到达')
                  .fontSize(10)
                  .fontColor($r('app.color.white'))
                  .backgroundColor($r('app.color.brand'))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
              if (stop.replaced) {
                Text('重排替换')
                  .fontSize(10)
                  .fontColor($r('app.color.accent'))
                  .backgroundColor($r('app.color.accent_soft'))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
              if (this.isNextStop(p, stop)) {
                Text('下一站')
                  .fontSize(10)
                  .fontColor($r('app.color.brand'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
            }
            .width('100%')
            .margin({ top: 8 })
          }

          if (this.expandedPoiId === stop.poiId) {
            Column() {
              Text(this.poiDesc(stop.poiId))
                .fontSize(12)
                .fontColor($r('app.color.ink_2'))
                .lineHeight(19)
                .width('100%')
              Text(this.poiHours(stop.poiId))
                .fontSize(11)
                .fontColor($r('app.color.ink_3'))
                .margin({ top: 6 })
                .width('100%')
            }
            .width('100%')
            .padding({ top: 10 })
            .margin({ top: 8 })
            .border({ width: { top: 1 }, color: $r('app.color.line') })
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding(13)
        .backgroundColor(this.isNextStop(p, stop) ? '#F5FBF9' : $r('app.color.card'))
        .borderRadius(16)
        .border({ width: 1, color: this.isNextStop(p, stop) ? $r('app.color.brand') : $r('app.color.line') })
        .margin({ bottom: 12 })
        .alignItems(HorizontalAlign.Start)
        .onClick(() => {
          this.toggleStop(stop.poiId);
        })
      }
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  timelineEnd(p: Plan) {
    Row() {
      Column() {
        Text(fmtMin(p.returnStartMin))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('返程')
          .fontSize(10)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 2 })
      }
      .width(48)
      .alignItems(HorizontalAlign.Start)

      Column() {
        Row()
          .width(12)
          .height(12)
          .borderRadius(6)
          .backgroundColor($r('app.color.accent'))
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)

      Column() {
        Text('返程回家 · ' + fmtMin(p.returnEndMin) + ' 到家')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text('车程 ' + p.outboundMin + ' 分钟 + 驶离停车场缓冲 10 分钟，' + fmtMin(p.endMin) + ' 前抵达')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 3 })
          .lineHeight(16)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ bottom: 6 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  timelineSection(p: Plan) {
    Column() {
      Row() {
        Text('时间轴')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Blank()
        Text(p.stopList.length + ' 站 · ' + fmtMin(p.startMin) + '–' + fmtMin(p.returnEndMin))
          .fontSize(12)
          .fontColor($r('app.color.ink_3'))
      }
      .width('100%')
      .padding({ left: 4, right: 4 })
      .margin({ bottom: 14 })

      this.timelineStart(p)
      ForEach(p.stopList, (stop: PlanStop) => {
        this.timelineStop(p, stop)
      }, (stop: PlanStop) => stop.id)
      this.timelineEnd(p)

      Text('点击站点卡片可查看点位介绍与营业时间')
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .margin({ top: 10 })
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .margin({ top: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== 预算 ====================

  @Builder
  legendItem(label: string, value: number) {
    Column() {
      Text('¥' + value)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .margin({ top: 3 })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  budgetCard(p: Plan) {
    Column() {
      Row() {
        Text('预算')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Blank()
        Text('人均 ¥' + p.totalCostPerPerson + ' / ¥' + p.budgetPerPerson)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(8)
          .borderRadius(4)
          .backgroundColor('#E6EEEB')
        Row()
          .width(this.budgetPercent(p))
          .height(8)
          .borderRadius(4)
          .backgroundColor($r('app.color.brand'))
      }
      .width('100%')
      .margin({ top: 12 })

      Row() {
        this.legendItem('往返交通', p.travelCostPerPerson)
        this.legendItem('餐饮', this.foodCost(p))
        this.legendItem('门票 / 体验', this.playCost(p))
      }
      .width('100%')
      .margin({ top: 14 })

      Text(p.people + ' 人合计约 ¥' + (p.totalCostPerPerson * p.people) + '，人均预算余量 ¥' + this.remainingPerPerson(p) +
        '（自驾按 0.75 元/km 油费过路费同车分摊估算）')
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .margin({ top: 12 })
        .lineHeight(17)
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .margin({ top: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== 操作区 ====================

  @Builder
  actionRow(p: Plan) {
    Column() {
      Row({ space: 8 }) {
        Button(p.calendarSynced ? '已写入' : (this.store.calendarBusy ? '写入中…' : '写入日历'))
          .fontSize(13)
          .fontColor(p.calendarSynced ? $r('app.color.brand') : $r('app.color.white'))
          .backgroundColor(p.calendarSynced ? $r('app.color.brand_soft') : $r('app.color.brand'))
          .height(44)
          .borderRadius(13)
          .layoutWeight(1)
          .enabled(!this.store.calendarBusy && !p.calendarSynced)
          .opacity(p.calendarSynced ? 1 : 1)
          .onClick(() => {
            void this.store.writeCalendar();
          })
        Button(p.reminderSet ? '已提醒' : '出发提醒')
          .fontSize(13)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .height(44)
          .borderRadius(13)
          .layoutWeight(1)
          .onClick(() => {
            void this.store.publishDepartureReminder();
          })
        Button(p.syncedPeers > 0 ? '已同步' : '同步同行者')
          .fontSize(13)
          .fontColor($r('app.color.brand'))
          .backgroundColor($r('app.color.brand_soft'))
          .height(44)
          .borderRadius(13)
          .layoutWeight(1)
          .onClick(() => {
            this.store.openSharePage();
          })
      }
      .width('100%')
      if (p.calendarSynced) {
        Text('已写入系统日历：' + dateDisplay(p.dateISO) + ' 共 ' + p.stopList.length + ' 条日程（每条提前 10 分钟提醒），在系统日历该日期可查看')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .lineHeight(16)
          .margin({ top: 8 })
          .width('100%')
      }

      Row({ space: 8 }) {
        Button('调整方案 · 加人/预算/偏好')
          .fontSize(11)
          .fontColor($r('app.color.brand'))
          .backgroundColor($r('app.color.brand_soft'))
          .height(40)
          .borderRadius(12)
          .layoutWeight(1)
          .onClick(() => {
            this.store.openEditSheet();
          })
        Button('早到 / 晚到 · 现场校准')
          .fontSize(12)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .height(40)
          .borderRadius(12)
          .layoutWeight(1)
          .onClick(() => {
            this.store.openCalibrateSheet();
          })
      }
      .width('100%')
      .margin({ top: 8 })
    }
    .width('100%')
    .margin({ top: 12 })
  }

  @Builder
  syncBanner() {
    if (this.store.syncMessage.length > 0) {
      Row() {
        Row()
          .width(7)
          .height(7)
          .borderRadius(4)
          .backgroundColor($r('app.color.brand'))
        Text(this.store.syncMessage)
          .fontSize(12)
          .fontColor($r('app.color.brand'))
          .lineHeight(18)
          .margin({ left: 8 })
          .layoutWeight(1)
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.brand_soft'))
      .borderRadius(12)
      .margin({ top: 10 })
      .alignItems(VerticalAlign.Top)
    }
  }

  @Builder
  tripCard(p: Plan) {
    Column() {
      if (!this.store.activeTrip) {
        Row() {
          Column() {
            Text('开始行程')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
            Text('开启定位追踪，距下一站 500 米内自动推送到达提醒；结束行程或页面销毁时释放定位回调。')
              .fontSize(12)
              .fontColor($r('app.color.ink_3'))
              .margin({ top: 4 })
              .lineHeight(18)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Button('开始行程 · 开启到达提醒')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.white'))
          .backgroundColor($r('app.color.brand'))
          .height(44)
          .borderRadius(13)
          .width('100%')
          .margin({ top: 12 })
          .onClick(() => {
            void this.store.startTrip();
          })
      } else {
        Row() {
          Row()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor($r('app.color.brand'))
          Text(this.store.progressText)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .margin({ left: 8 })
          Blank()
          Text(this.store.trackingMode === 'gps' ? 'GPS 追踪' :
            (this.store.trackingMode === 'mock' ? '模拟定位' : (this.store.trackingMode === 'denied' ? '定位未授权' : '已暂停')))
            .fontSize(10)
            .fontColor(this.store.trackingMode === 'gps' ? $r('app.color.brand') : $r('app.color.warn'))
            .backgroundColor(this.store.trackingMode === 'gps' ? $r('app.color.brand_soft') : $r('app.color.warn_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
        .width('100%')

        Text(this.store.trackingMessage)
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .margin({ top: 8 })
          .lineHeight(18)
          .width('100%')

        if (this.store.distanceToNextKm >= 0) {
          Row() {
            Text('距下一站')
              .fontSize(12)
              .fontColor($r('app.color.ink_3'))
            Text(fmtDistance(this.store.distanceToNextKm))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.brand'))
              .margin({ left: 8 })
            Blank()
            if (this.store.lastGeo !== null && this.store.lastGeo!.fromMock) {
              Text('模拟坐标')
                .fontSize(10)
                .fontColor($r('app.color.ink_3'))
            }
          }
          .width('100%')
          .margin({ top: 8 })
          .padding(10)
          .backgroundColor('#F6FAF9')
          .borderRadius(10)
        }

        Row({ space: 8 }) {
          Button(this.store.trackingMode === 'denied' ? '手动标记到达' : '模拟抵达下一站')
            .fontSize(13)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.accent_soft'))
            .height(42)
            .borderRadius(12)
            .layoutWeight(1)
            .onClick(() => {
              this.store.simulateArrival();
            })
          Button('结束行程')
            .fontSize(13)
            .fontColor($r('app.color.ink_2'))
            .backgroundColor($r('app.color.page_bg'))
            .height(42)
            .borderRadius(12)
            .layoutWeight(1)
            .onClick(() => {
              this.store.endTrip();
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
    .margin({ top: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  replanCard() {
    Column() {
      Text('遇到突发情况？')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text('告诉途伴哪里出了变化，它会在剩余时间窗与预算内给出 2 个替代方案，并同步更新已写入的日历与同行者端。')
        .fontSize(12)
        .fontColor($r('app.color.ink_3'))
        .margin({ top: 4 })
        .lineHeight(18)
        .width('100%')

      Row({ space: 8 }) {
        Text('主景点排长队')
          .fontSize(13)
          .fontColor($r('app.color.warn'))
          .backgroundColor($r('app.color.warn_soft'))
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .borderRadius(12)
          .onClick(() => {
            this.store.startReplan(DisruptionType.CROWD);
          })
        Text('突然下雨')
          .fontSize(13)
          .fontColor($r('app.color.brand'))
          .backgroundColor($r('app.color.brand_soft'))
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .borderRadius(12)
          .onClick(() => {
            this.store.startReplan(DisruptionType.RAIN);
          })
        Text('下一站闭店')
          .fontSize(13)
          .fontColor($r('app.color.danger'))
          .backgroundColor($r('app.color.danger_soft'))
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .borderRadius(12)
          .onClick(() => {
            this.store.startReplan(DisruptionType.CLOSED);
          })
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.card'))
    .borderRadius(20)
    .margin({ top: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== 重规划弹层 ====================

  @Builder
  optionCard(opt: ReplanOption) {
    Column() {
      Row() {
        Text(opt.badge)
          .fontSize(10)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(7)
        Text('替换「' + opt.replacedName + '」')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ left: 6 })
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.deltaSummary(opt))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.deltaColor(opt))
      }
      .width('100%')

      Text(opt.title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .margin({ top: 8 })

      Text(opt.reason)
        .fontSize(12)
        .fontColor($r('app.color.ink_2'))
        .lineHeight(18)
        .margin({ top: 4 })
        .width('100%')

      Text(this.previewChain(opt.plan))
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .lineHeight(17)
        .margin({ top: 8 })
        .width('100%')

      Button('采用此方案')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.white'))
        .backgroundColor($r('app.color.brand'))
        .height(38)
        .borderRadius(11)
        .width('100%')
        .margin({ top: 10 })
        .onClick(() => {
          void this.store.applyReplan(opt);
        })
    }
    .width('100%')
    .padding(14)
    .backgroundColor('#F8FBFA')
    .borderRadius(16)
    .border({ width: 1, color: $r('app.color.line') })
    .margin({ top: 10 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  replanSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.store.closeReplan();
        })

      Column() {
        Row() {
          Text('Agent 重规划')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Blank()
          Text('暂不调整')
            .fontSize(13)
            .fontColor($r('app.color.ink_3'))
            .onClick(() => {
              this.store.closeReplan();
            })
        }
        .width('100%')

        Text('已触发：' + (this.store.replanOptions.length > 0 ? this.triggerLabel(this.store.replanOptions[0].trigger) : '异常') +
          '。保留已完成站点，只替换受影响的这一站并重排后续，约束保持不变。')
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .lineHeight(18)
          .margin({ top: 8 })
          .width('100%')

        if (this.store.replanTrace.length > 0) {
          Row() {
            Text('replan')
              .fontSize(11)
              .fontColor($r('app.color.brand'))
              .fontWeight(FontWeight.Medium)
            Text(' · ' + this.store.replanTrace[this.store.replanTrace.length - 1].detail)
              .fontSize(11)
              .fontColor($r('app.color.ink_3'))
              .margin({ left: 4 })
              .layoutWeight(1)
          }
          .width('100%')
          .margin({ top: 8 })
          .padding(10)
          .backgroundColor($r('app.color.page_bg'))
          .borderRadius(10)
        }

        Scroll() {
          Column() {
            ForEach(this.store.replanOptions, (opt: ReplanOption) => {
              this.optionCard(opt)
            }, (opt: ReplanOption) => opt.id)
          }
          .width('100%')
          .padding({ bottom: 6 })
        }
        .width('100%')
        .constraintSize({ maxHeight: 460 })
        .scrollBar(BarState.Off)
        .margin({ top: 4 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 18, bottom: 26 })
      .backgroundColor($r('app.color.card'))
      .borderRadius({ topLeft: 24, topRight: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 调整方案弹层 ====================

  @Builder
  stepperRow(kind: string, step: number) {
    Row() {
      Text(this.editRowLabel(kind))
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .width(84)
      Text('−')
        .fontSize(20)
        .fontColor($r('app.color.brand'))
        .backgroundColor($r('app.color.brand_soft'))
        .width(38)
        .height(38)
        .textAlign(TextAlign.Center)
        .lineHeight(36)
        .borderRadius(11)
        .onClick(() => {
          this.store.bumpEdit(kind, -step);
        })
      Text(this.editValueText(kind))
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width(92)
        .textAlign(TextAlign.Center)
      Text('＋')
        .fontSize(19)
        .fontColor($r('app.color.brand'))
        .backgroundColor($r('app.color.brand_soft'))
        .width(38)
        .height(38)
        .textAlign(TextAlign.Center)
        .lineHeight(36)
        .borderRadius(11)
        .onClick(() => {
          this.store.bumpEdit(kind, step);
        })
    }
    .width('100%')
    .height(48)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  editSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.store.closeEditSheet();
        })

      Column() {
        Row() {
          Text('调整方案 · 在原方案上修改')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Blank()
          Text('取消')
            .fontSize(13)
            .fontColor($r('app.color.ink_3'))
            .onClick(() => {
              this.store.closeEditSheet();
            })
        }
        .width('100%')

        Text('保留当前站点与顺序，只按新条件就地重算：加人只重算人均分摊与预算；改时间则保留已到达站点、顺延或压缩后续；勾选同行偏好会把未到达且明显冲突的站点换成更匹配的候选；超预算/超时会从尾部舍去站点。已写入的日历与同行者端会同步更新。')
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .lineHeight(18)
          .margin({ top: 8 })
          .width('100%')

        Column() {
          this.stepperRow('people', 1)
          this.stepperRow('budget', 20)
          this.stepperRow('start', 15)
          this.stepperRow('end', 15)

          Text('同行偏好（可多选）')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_2'))
            .margin({ top: 6, bottom: 2 })
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(PREF_OPTIONS, (pref: string) => {
              Text(this.prefSelected(pref) ? pref + ' ✓' : pref)
                .fontSize(13)
                .fontColor(this.prefSelected(pref) ?
                  (pref === '不辣' ? $r('app.color.accent') : $r('app.color.brand')) : $r('app.color.ink_2'))
                .backgroundColor(this.prefSelected(pref) ?
                  (pref === '不辣' ? $r('app.color.accent_soft') : $r('app.color.brand_soft')) : $r('app.color.page_bg'))
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .borderRadius(11)
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.store.toggleEditPref(pref);
                })
            }, (pref: string) => pref)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 4, bottom: 4 })
        .backgroundColor('#F8FBFA')
        .borderRadius(14)
        .margin({ top: 12 })

        if (this.store.editMessage.length > 0) {
          Text(this.store.editMessage)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .lineHeight(18)
            .backgroundColor($r('app.color.danger_soft'))
            .padding(10)
            .borderRadius(10)
            .margin({ top: 10 })
            .width('100%')
        }

        Row({ space: 8 }) {
          Button('取消')
            .fontSize(14)
            .fontColor($r('app.color.ink_2'))
            .backgroundColor($r('app.color.page_bg'))
            .height(44)
            .borderRadius(13)
            .layoutWeight(1)
            .onClick(() => {
              this.store.closeEditSheet();
            })
          Button('确认调整并同步')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.white'))
            .backgroundColor($r('app.color.brand'))
            .height(44)
            .borderRadius(13)
            .layoutWeight(2)
            .onClick(() => {
              void this.store.applyEdit();
            })
        }
        .width('100%')
        .margin({ top: 14 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 18, bottom: 26 })
      .backgroundColor($r('app.color.card'))
      .borderRadius({ topLeft: 24, topRight: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 现场校准弹层 ====================

  @Builder
  calibrateSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.store.closeCalibrateSheet();
        })

      Column() {
        Row() {
          Text('现场校准 · 早到 / 晚到')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Blank()
          Text('取消')
            .fontSize(13)
            .fontColor($r('app.color.ink_3'))
            .onClick(() => {
              this.store.closeCalibrateSheet();
            })
        }
        .width('100%')

        Text('获取当前定位与时刻：已在下一站范围内会自动标记到达；否则按实际时刻重排剩余站点（已到达站点保留，营业时间与返程时间窗不满足的站点自动舍去）。校准后会同步更新已写入的系统日历、出发提醒与同行者端。')
          .fontSize(12)
          .fontColor($r('app.color.ink_2'))
          .lineHeight(18)
          .margin({ top: 8 })
          .width('100%')

        Button() {
          Row() {
            if (this.store.calibrateBusy) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color($r('app.color.white'))
                .margin({ right: 8 })
            }
            Text(this.store.calibrateBusy ? '正在获取定位并重排…' : '获取定位并校准时间轴')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.white'))
          }
        }
        .width('100%')
        .height(46)
        .borderRadius(14)
        .backgroundColor($r('app.color.brand'))
        .margin({ top: 14 })
        .enabled(!this.store.calibrateBusy)
        .onClick(() => {
          void this.store.calibrate(true, 0);
        })

        Text('定位不可用或演示早晚到？手动指定时刻偏移（会以「当前行程时钟 ± 偏移」重排）')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .lineHeight(17)
          .margin({ top: 14 })
          .width('100%')

        Row({ space: 6 }) {
          Text('早到 15 分')
            .fontSize(12)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(11)
            .onClick(() => {
              void this.store.calibrate(false, -15);
            })
          Text('按计划')
            .fontSize(12)
            .fontColor($r('app.color.ink_2'))
            .backgroundColor($r('app.color.page_bg'))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(11)
            .onClick(() => {
              void this.store.calibrate(false, 0);
            })
          Text('晚到 15 分')
            .fontSize(12)
            .fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.accent_soft'))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(11)
            .onClick(() => {
              void this.store.calibrate(false, 15);
            })
          Text('晚到 30 分')
            .fontSize(12)
            .fontColor($r('app.color.warn'))
            .backgroundColor($r('app.color.warn_soft'))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(11)
            .onClick(() => {
              void this.store.calibrate(false, 30);
            })
        }
        .width('100%')
        .margin({ top: 8 })

        if (this.store.calibrateMessage.length > 0) {
          Text(this.store.calibrateMessage)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .lineHeight(18)
            .backgroundColor($r('app.color.danger_soft'))
            .padding(10)
            .borderRadius(10)
            .margin({ top: 10 })
            .width('100%')
        }

        Text('提示：行程进行中才能校准。若已写入日历，校准后会在原日期重写全部日程，旧时间不会残留。')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .lineHeight(17)
          .margin({ top: 14 })
          .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 18, bottom: 26 })
      .backgroundColor($r('app.color.card'))
      .borderRadius({ topLeft: 24, topRight: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 不可行视图 ====================

  @Builder
  infeasibleView() {
    Column() {
      Text('这个约束组合暂时排不出来')
        .fontSize(21)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      Text('途伴不会输出不可执行的行程。下面是冲突项与最小放宽建议：')
        .fontSize(13)
        .fontColor($r('app.color.ink_2'))
        .margin({ top: 8 })
        .lineHeight(20)

      Column() {
        ForEach(this.conflicts(), (item: string) => {
          Row() {
            Row()
              .width(7)
              .height(7)
              .borderRadius(4)
              .backgroundColor($r('app.color.danger'))
              .margin({ top: 6 })
            Text(item)
              .fontSize(13)
              .fontColor($r('app.color.danger'))
              .lineHeight(20)
              .margin({ left: 8 })
              .layoutWeight(1)
          }
          .width('100%')
          .margin({ top: 8 })
          .alignItems(VerticalAlign.Top)
        }, (item: string) => item)
      }
      .width('100%')
      .padding(14)
      .backgroundColor($r('app.color.danger_soft'))
      .borderRadius(14)
      .margin({ top: 14 })
      .alignItems(HorizontalAlign.Start)

      if (this.suggestionsList().length > 0) {
        Column() {
          Text('放宽建议')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand'))
          ForEach(this.suggestionsList(), (item: string) => {
            Text('· ' + item)
              .fontSize(13)
              .fontColor($r('app.color.ink'))
              .lineHeight(21)
              .margin({ top: 6 })
              .width('100%')
          }, (item: string) => item)
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(14)
        .margin({ top: 10 })
        .alignItems(HorizontalAlign.Start)
      }

      if (this.destMissing()) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(DESTINATIONS, (d: DestinationInfo) => {
            Text('改去「' + d.name + '」')
              .fontSize(13)
              .fontColor($r('app.color.brand'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 13, right: 13, top: 9, bottom: 9 })
              .borderRadius(11)
              .margin({ right: 8, top: 8 })
              .onClick(() => {
                void this.store.resolveFollowUp('destination', d.id);
              })
          }, (d: DestinationInfo) => d.id)
        }
        .width('100%')
        .margin({ top: 10 })
      }

      if (this.constraints() !== null) {
        Text('本次理解的约束：' + this.constraints()!.destinationName + ' · ' + fmtMin(this.constraints()!.startMin) +
          '–' + fmtMin(this.constraints()!.endMin) + ' · 人均 ¥' + this.constraints()!.budgetPerPerson +
          ' · ' + this.constraints()!.people + ' 人')
          .fontSize(11)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 14 })
          .lineHeight(17)
          .width('100%')
      }

      Button('返回修改需求')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.white'))
        .backgroundColor($r('app.color.brand'))
        .height(46)
        .borderRadius(13)
        .width('100%')
        .margin({ top: 18 })
        .onClick(() => {
          this.store.resetFlow();
          this.store.goBack();
        })
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.card'))
    .borderRadius(22)
    .margin({ top: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== 页面骨架 ====================

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          this.topBar()

          Scroll() {
            Column() {
              if (this.plan() !== null) {
                this.summaryCard(this.plan()!)
                this.actionRow(this.plan()!)
                this.syncBanner()
                if (this.store.traceList.length > 0) {
                  this.traceCard()
                }
                this.timelineSection(this.plan()!)
                this.budgetCard(this.plan()!)
                this.tripCard(this.plan()!)
                this.replanCard()
                Text('版本 v' + this.plan()!.revision + ' · 规则引擎本地求解，价格与耗时为离线估算，出行前请以现场为准')
                  .fontSize(11)
                  .fontColor($r('app.color.ink_3'))
                  .margin({ top: 18 })
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .lineHeight(17)
              } else if (this.store.feasibility !== null) {
                this.infeasibleView()
              } else {
                Column() {
                  LoadingProgress()
                    .width(28)
                    .height(28)
                    .color($r('app.color.brand'))
                  Text('正在准备行程…')
                    .fontSize(13)
                    .fontColor($r('app.color.ink_3'))
                    .margin({ top: 10 })
                }
                .width('100%')
                .padding({ top: 80 })
              }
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

        if (this.store.replanVisible) {
          this.replanSheet()
        }
        if (this.store.editVisible) {
          this.editSheet()
        }
        if (this.store.calibrateVisible) {
          this.calibrateSheet()
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
  }
}
