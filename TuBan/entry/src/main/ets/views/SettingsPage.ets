import { common } from '@kit.AbilityKit';
import { TripStore } from '../store/TripStore';
import { LlmConfig } from '../model/Models';
import { KEY_DEFAULT_BASE_URL, KEY_DEFAULT_MODEL } from '../service/SystemServices';

/** 设置页：在线 LLM 配置（可选）+ 模式说明 + 隐私说明 */
@ComponentV2
export struct SettingsPage {
  @Consumer('trip') store: TripStore = new TripStore();
  @Local baseUrl: string = KEY_DEFAULT_BASE_URL;
  @Local apiKey: string = '';
  @Local model: string = KEY_DEFAULT_MODEL;
  @Local synced: boolean = false;

  aboutToAppear(): void {
    this.loadFromStore();
  }

  @Monitor('store.llmLoaded')
  onLlmLoaded(): void {
    if (!this.synced) {
      this.loadFromStore();
    }
  }

  private loadFromStore(): void {
    if (this.store.llmLoaded) {
      this.baseUrl = this.store.llm.baseUrl;
      this.apiKey = this.store.llm.apiKey;
      this.model = this.store.llm.model;
      this.synced = true;
    }
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private currentCfg(): LlmConfig {
    return { baseUrl: this.baseUrl, apiKey: this.apiKey, model: this.model };
  }

  private onSave(): void {
    void this.store.saveLlm(this.ctx(), this.baseUrl, this.apiKey, this.model);
    this.synced = true;
  }

  private onTest(): void {
    void this.store.testLlm(this.currentCfg());
  }

  private onClear(): void {
    this.baseUrl = KEY_DEFAULT_BASE_URL;
    this.apiKey = '';
    this.model = KEY_DEFAULT_MODEL;
    void this.store.saveLlm(this.ctx(), this.baseUrl, this.apiKey, this.model);
  }

  @Builder
  fieldLabel(text: string, hint: string) {
    Row() {
      Text(text)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_2'))
      Text(hint)
        .fontSize(11)
        .fontColor($r('app.color.ink_3'))
        .margin({ left: 6 })
    }
    .width('100%')
    .margin({ top: 12 })
  }

  build() {
    NavDestination() {
      Column() {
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
          Text('设置')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .margin({ left: 4 })
          Blank()
          Text(this.store.llm.apiKey.length > 0 ? '在线模式' : '离线模式')
            .fontSize(11)
            .fontColor(this.store.llm.apiKey.length > 0 ? $r('app.color.brand') : $r('app.color.ink_3'))
            .backgroundColor(this.store.llm.apiKey.length > 0 ? $r('app.color.brand_soft') : $r('app.color.page_bg'))
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .borderRadius(10)
        }
        .width('100%')
        .height(56)
        .padding({ left: 8, right: 16 })

        Scroll() {
          Column() {
            // ---- 在线模型配置 ----
            Column() {
              Text('在线大模型（可选）')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('填写任意 OpenAI 兼容接口的 Base URL / 模型名 / API Key，用于意图识别、约束抽取与行程解读。留空则全程使用离线规则引擎，所有功能仍可正常演示（除在线解读外）。')
                .fontSize(12)
                .fontColor($r('app.color.ink_3'))
                .margin({ top: 6 })
                .lineHeight(19)

              this.fieldLabel('Base URL', '例如 https://api.deepseek.com/v1')
              TextInput({ text: this.baseUrl, placeholder: KEY_DEFAULT_BASE_URL })
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.ink_3'))
                .backgroundColor('#F4F8F7')
                .borderRadius(12)
                .height(46)
                .width('100%')
                .margin({ top: 6 })
                .onChange((value: string) => {
                  this.baseUrl = value;
                })

              this.fieldLabel('模型名', '例如 deepseek-chat / qwen-plus')
              TextInput({ text: this.model, placeholder: KEY_DEFAULT_MODEL })
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.ink_3'))
                .backgroundColor('#F4F8F7')
                .borderRadius(12)
                .height(46)
                .width('100%')
                .margin({ top: 6 })
                .onChange((value: string) => {
                  this.model = value;
                })

              this.fieldLabel('API Key', '仅保存在本机首选项')
              TextInput({ text: this.apiKey, placeholder: 'sk-…' })
                .type(InputType.Password)
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.ink_3'))
                .backgroundColor('#F4F8F7')
                .borderRadius(12)
                .height(46)
                .width('100%')
                .margin({ top: 6 })
                .onChange((value: string) => {
                  this.apiKey = value;
                })

              Row() {
                Button(this.store.llmTesting ? '测试中…' : '测试连接')
                  .fontSize(14)
                  .fontColor($r('app.color.brand'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .borderRadius(12)
                  .height(44)
                  .layoutWeight(1)
                  .enabled(!this.store.llmTesting)
                  .onClick(() => {
                    this.onTest();
                  })
                Button('保存配置')
                  .fontSize(14)
                  .fontColor($r('app.color.white'))
                  .backgroundColor($r('app.color.brand'))
                  .borderRadius(12)
                  .height(44)
                  .layoutWeight(1)
                  .margin({ left: 10 })
                  .onClick(() => {
                    this.onSave();
                  })
              }
              .width('100%')
              .margin({ top: 16 })

              if (this.store.llmTestMessage.length > 0) {
                Text(this.store.llmTestMessage)
                  .fontSize(12)
                  .fontColor(this.store.llmTestOk ? $r('app.color.brand') : $r('app.color.danger'))
                  .margin({ top: 10 })
                  .lineHeight(18)
                  .width('100%')
              }

              Row() {
                Text('清空配置并回到离线模式')
                  .fontSize(13)
                  .fontColor($r('app.color.ink_3'))
                  .onClick(() => {
                    this.onClear();
                  })
                Blank()
                Text('支持 DeepSeek / 通义 / Moonshot 等')
                  .fontSize(11)
                  .fontColor($r('app.color.ink_3'))
              }
              .width('100%')
              .margin({ top: 14 })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.card'))
            .borderRadius(20)
            .alignItems(HorizontalAlign.Start)

            // ---- 降级策略 ----
            Column() {
              Text('降级与兜底策略')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Column() {
                this.tipLine('网络不可用 / 模型超时（默认 20 秒，解读 30 秒）', '自动切换到本地规则引擎，界面标注「离线规划模式」')
                this.tipLine('未配置 API Key', '直接使用离线规则引擎，不发起任何网络请求')
                this.tipLine('拒绝定位权限', '到达提醒停用并明示，行程查看与重规划不受影响')
                this.tipLine('拒绝日历权限', '不写入系统日程，其余功能正常，可稍后在系统设置中开启')
              }
              .width('100%')
              .margin({ top: 6 })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.card'))
            .borderRadius(20)
            .margin({ top: 14 })
            .alignItems(HorizontalAlign.Start)

            // ---- 隐私 ----
            Column() {
              Text('数据与隐私')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('· POI 知识库与求解引擎内置于安装包，离线可用\n· API Key 与最近一次行程仅保存在本机首选项，不上传\n· 仅在你填写 Key 并生成行程时，才向所配置的模型服务发送自然语言需求')
                .fontSize(12)
                .fontColor($r('app.color.ink_2'))
                .margin({ top: 8 })
                .lineHeight(20)
              Text('清除「途伴」写入的系统日历日程')
                .fontSize(13)
                .fontColor($r('app.color.brand'))
                .margin({ top: 12 })
                .onClick(() => {
                  void this.store.clearCalendar();
                })
              Text('用于清理历史残留或演示前复位，清理后可在行程页重新写入')
                .fontSize(11)
                .fontColor($r('app.color.ink_3'))
                .margin({ top: 2 })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.card'))
            .borderRadius(20)
            .margin({ top: 14 })
            .alignItems(HorizontalAlign.Start)

            // ---- 关于 ----
            Column() {
              Text('关于途伴')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('版本 1.0.0 · HarmonyOS NEXT 期末综合大作业\n离线知识库覆盖 2 个近郊目的地、21 个 POI 点位\nAgent 链路：意图识别 → 约束抽取 → 工具调用 → 时间窗求解 → 解读呈现')
                .fontSize(12)
                .fontColor($r('app.color.ink_2'))
                .margin({ top: 8 })
                .lineHeight(20)
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.card'))
            .borderRadius(20)
            .margin({ top: 14 })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 30 })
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

  @Builder
  tipLine(title: string, detail: string) {
    Row() {
      Text('·')
        .fontSize(12)
        .fontColor($r('app.color.brand'))
        .margin({ right: 6 })
      Column() {
        Text(title)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
        Text(detail)
          .fontSize(12)
          .fontColor($r('app.color.ink_3'))
          .margin({ top: 2 })
          .lineHeight(17)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .margin({ top: 10 })
    .alignItems(VerticalAlign.Top)
  }
}
