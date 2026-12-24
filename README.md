# 途伴 TuBan · 短途出行智能行程 Agent

> HarmonyOS NEXT 期末综合大作业《从需求到上架——基于 HarmonyOS NEXT 的 Agentic 应用全流程实战》交付仓库。

一句话：把「周六 2 人自驾去 60 km 外的古镇，9 点出发 18 点前回，人均 200，一人不吃辣、要停车」这类口头约定，交给一个能追问、能规划、能执行、能应变、能兜底的行程 Agent。

## 交付物导航

| # | 交付物 | 位置 |
|---|---|---|
| 1 | 需求文档 | [需求文档.md](./需求文档.md) |
| 2 | 选题论证 | [选题论证.md](./选题论证.md) |
| 3 | 可运行工程源码 | [TuBan/](./TuBan)（ArkTS Stage 模型，API 26）· 提交记录即开发过程（`git log`） |
| 4 | 技术实现说明（1 页） | [docs/技术实现说明.md](./docs/技术实现说明.md) |
| 5 | 测试与验证 | [docs/测试与验证.md](./docs/测试与验证.md) · 截图 [docs/screenshots/](./docs/screenshots) |
| 6 | 发布准备产物 | [docs/发布准备.md](./docs/发布准备.md) · 图标 [docs/icon/](./docs/icon) |
| 7 | 现场答辩演示 | [docs/答辩演示脚本.md](./docs/答辩演示脚本.md) |

## 快速运行

环境：DevEco Studio 26.0.1+，HarmonyOS SDK API 26（`compatibleSdkVersion 26.0.0`），模拟器或真机。

```bash
# 方式一：DevEco Studio 打开 TuBan/，选择模拟器直接 Run
# 方式二：命令行构建（以本机安装路径为准）
export DEVECO_SDK_HOME=".../DevEco Studio/sdk"
export PATH=".../DevEco Studio/tools/node:$PATH"
cd TuBan
hvigorw --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
# 产物：entry/build/default/outputs/default/entry-default-unsigned.hap
```

- 未配置 API Key 时全程离线规则模式即可完整演示（意图解析、追问、求解、重规划、降级、系统能力）。
- 配置在线大模型：首页右上角「设置」→ 填任意 OpenAI 兼容接口（DeepSeek / 通义 / Moonshot 等）的 Base URL、模型名、API Key → 保存。密钥仅写入本机首选项，不上传任何服务器。
- 演示输入可直接点首页「示例 chips」：`古镇一日 · 需追问` / `白鹭湾 · 完整约束` / `预算收紧` / `时间过短 · 无解`。

## Agentic 能力一览

1. **意图识别**：输入一句话 → 规则解析（时间窗、人数、预算、忌口、停车、出行方式、目的地、相对日期）；配置 LLM 时由 LLM 输出结构化 JSON 意图并与规则结果融合，失败自动降级。
2. **追问**：目的地或出行方式缺失时只问关键一项，不盲目规划。
3. **Agent 规划 / 工具调用**：6 步执行轨迹可视化（intent → extract → searchPOI → estimateRoute → solveItinerary → narrate），离线求解器在时间窗 / 预算 / 忌口 / 停车 / 营业时间约束下贪心+回溯排程。
4. **结果呈现**：概览、约束回执、时间轴、预算分解、Agent 解读、执行轨迹。
5. **异常重规划**：排队 / 降雨 / 闭店三类扰动 → 保留已完成站点、只替换受影响站并重排后续 → 给出 1–2 个可对比方案（人均变化、返程变化）→ 采纳后原地刷新并同步日历与同行者。
6. **降级兜底**：无 Key / 超时 / 401 / 断网 → 本地规则引擎接管，界面明确标注「离线规则规划」并展示降级原因。
7. **系统能力**：定位（权限申请 → 监听 → 到达判定 → 通知 → 释放）、日历（读写权限 → 批量写入/更新/删除日程）、通知（出发提醒、行程更新、到达提醒）、首选项持久化（行程与 LLM 配置重启恢复）。

## AI 辅助说明（对应红线要求）

本项目代码在 AI 编程助手（WorkBuddy）辅助下完成，**所有 LLM 生成/改写代码的范围均在各次 git 提交说明中标注**：

- 工程脚手架、资源与主题：以 DevEco 空模板为基础，配置与资源由 AI 辅助编写；
- 领域模型、POI 数据、时间轴求解器、离线解析器、LLM 调用与 Agent 编排、状态仓库、页面 UI、系统能力封装：AI 生成初版，人工通过模拟器逐项验证并修复缺陷（如 V2 `@Builder` 传参不刷新、跳过站点未真正移除、不可行态残留旧方案等，详见提交记录）；
- 文档与发布物料：AI 辅助撰写，事实与截图均来自本机真实运行结果。

答辩时可对照 `TuBan/entry/src/main/ets/` 各文件逐行解释，核心模块不超过 1 个文件即可讲清一条链路。
