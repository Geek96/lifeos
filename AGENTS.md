# LifeOS 协作约定

适用于人和 AI 编程助手。架构与界面体系沿用 CourseOS（[Geek96/courseos](https://github.com/Geek96/courseos)）。

## 定位

LifeOS 是“高级日历”：学习之外的生活琐事放在时间上，课表和课业由 CourseOS **单向只读**叠加。
不做 checklist、完成率、逾期催促、每日反馈或反思。

## 架构

- 业务逻辑在 `LifeOSCore` 本地包（零 AI、可测试）；App target 只负责界面与系统集成。
- 工程由 `project.yml`（XcodeGen）生成，改了跑 `./Scripts/bootstrap.sh`。
- Swift 6 严格并发；新增代码注释用中文。
- App 里没有“交给 agent”“在 Obsidian 中打开”之类的按钮（用户 2026-10-22 要求去掉：自己会在会话里叫 agent）。
- **写入边界**：App 只写 LifeOS vault（事项文件的时间/状态字段、新建事项、收件箱一行、`lifeos.json`；
  健康插件开着时，在 `健康/饮食/当天.md` 的表末尾追加一行还没估算的记录；
  出行插件勾“要带”清单；物品插件快速记一件东西（新建只有名称和位置的卡）、往 `物品/想买.md` 加一行；远景插件勾项目步骤；分享的长图和 .ics 存到用户的“下载”）。
  事项正文（准备信息）由 agent 写。**永远不写 CourseOS 学期目录里的任何文件。**
- vault 格式与 agent 规则：vault 里的 `.lifeos/RULES.md`；agent skill：[Geek96/life-manager](https://github.com/Geek96/life-manager)。
- **定时提醒 `remind`**（v0.4.0）：事项 frontmatter 可选 `remind: 1d, 15m`（也认 `[1d, 15m]`；m / h / d / w，`0` 准点，`none` 明确不提醒），
  解析在 `LifeOSCore/Reminders.swift` 的 `RemindSpec` → `LifeItem.reminders`（nil = 没写，空 = 不提醒）。`ReminderPlanner.triggers` 算 `now` 之后 60 天内所有要响的提醒：
  相对每一次的开始（deadline 是截止时间；只有日期的按 09:00），套用 `exceptions`，跳过 `done`、已过去的，按时间排好截到 60 个（iOS 待发上限 64，留位给专注的后备通知）；
  展开区间从昨天 0 点起（只有日期的事项在区间判断里按 0 点结束，从 now 起算会漏掉今天 09:00 那次）、终点加上事项最大的提前量，按“响的时刻在 60 天内”筛；
  整天 / 整周的提前量用 `calendar.date(byAdding: .day)` 推（跨夏令时仍是前一天同一时刻）；
  没写 `remind` 的带时刻约定按手机设置“没写提醒的约定”（`ReminderPlanner.defaultEventChoices`，UserDefaults `remindDefaultEventMinutes`，默认 0 = 关）。测试 `ReminderTests.swift`。
  手机 `LifeOSPhone/ReminderScheduler.swift`：`PhoneModel.reload`（启动、回到前台、下拉 / 重新读取）和改设置后整个重排，只清 identifier 以 `lifeos.remind.` 开头的旧通知；
  第一次真有提醒要排时才请求通知权限；排完回写 `PhoneModel.reminderStatus`（排了几个 / 权限被关，设置页据此显示）；这次读到零件事项而上次有时跳过重排（防同步中途清空）。
  前台也弹横幅（`UNUserNotificationCenterDelegate` 只对提醒）。**通知中心的 delegate 只能由 `ReminderScheduler` 设置，别的地方不要再设。** 电脑不发通知，检查器只显示“提醒：提前 …”。
- **专注分类 `focus`**（v0.4.0）：事项 frontmatter 可选 `focus: 科研 › agentic judge › 读论文`（`LifeItem.focus`，`focusLabel()` 用 `FocusCategories.normalizedLabel` 规整）。
  `focus` 里用 `>` 分隔也认。手机专注选择器“今天的事项”由 `FocusItemChoice.build` 生成（按（标题，记成的文字）去重）：有 `focus` 的显示标题、下面小字是分类
  （分类表里没有这条路径时照样记，小字标“分类表里没有”，`FocusCategories.contains(path:)`），选中后“做什么”写分类路径；没有的照旧写标题。电脑检查器显示“专注分类：…”。
  `FocusCategories.classify` 在旧名字对照之后，多认和第一层同名的单段文字（没孩子的第一层，如“杂事”）。
- **重复事项的单独一次**：事项 frontmatter 的 `exceptions` 块状列表（`Frontmatter.list` / `editList` 读写，只动改到的那条；格式、取舍、边界见 `docs/重复事项-单独一次.md`，
  其他字段仍是单行 `key: value`；`Frontmatter.update` 删改块状字段时连缩进行一起处理）。每条 `date` = 原本那一次的日期，
  `skip: true` 取消；`start` / `end` 挪时间（可跨天；只写 `start` 按原时长平移，`start` 只写日期沿用原时刻）；`title` / `location` / `note` 只改这次。
  `LifeItem.exceptions`（`RecurrenceException`）→ `Recurrence.occurrences` 展开时套用：挪进区间的那次即使原日期在区间外也出现；
  `Occurrence.seriesStart` 是原本的开始、`adjusted` 标记改过、`note` 是这次的备注、`adjustedSummary` 给界面用的文字；
  id 仍按原日期（`路径@YYYY-MM-DD`），挪了也能保持选中。没有 `exceptions` 的文件行为不变，不重复的事项忽略它。
  电脑版编辑（按钮、双击）、删除、拖动重复事项都先问“只这一次 / 整个系列”（`AppModel.scopeRequest` → `RepeatScopeDialog`）；已调整过的那一次拖动只改它自己、不问。
  “只这一次”经 `VaultStore.setException`，“整个系列”经 `updateSeries` / `moveSeries`（例外的 date 跟着系列挪，对不上的留着并提示）。
  检查器“单独改过的 N 次”（`SeriesAdjustmentList`）能逐条恢复，取消了的也在里面。界面用 `Occurrence.adjustedSystemImage` 图标 + 文字标出（不只靠颜色）。
  只差 `exceptions` 的 Syncthing 冲突副本在 `loadItems` 里并进正本；每条都并完的，写的时候移到废纸篓，没并完的留着并提示（`LifeItem.unmergedCopies`）。撤销都走 `VaultUndo`。编辑表单保存用 `ItemDraft.changes`，只写改过的字段。手机版只显示。
- `templates/vault/` 是新 vault 的模板（RULES.md 第 18 版：比 vault 第 17 版多了事项的 `remind`、`focus`，模板去掉了个人内容；入口文件、收件箱、lifeos.json 示例）。

## 插件

`lifeos.json` 的 `plugins` 开关（设置 → 插件）。数据格式写在 vault 的 `.lifeos/RULES.md`“插件”一节。
- **健康**（`plugins.health`）：`LifeOSCore/Health.swift` 解析 `健康/目标.md`、`健康/饮食/*.md`、`健康/复测/*.md`，
  训练是带 `plugin: health` 的普通事项。界面在 `LifeOS/UI/HealthViews.swift`：今天视图的健康卡片（圆环 + 今天练什么 + 记一顿）、
  左栏“插件”里直接分三页，都能按 日 / 周 / 月 看（`HealthPeriod` + `HealthPeriodBar`，`LifeOS/UI/HealthPeriodViews.swift` 里还有月历热力格 `MonthHeatGrid`、按天柱状图 `DailyBarChart`）：
  营养（`NutritionViews.swift`：日 = 圆环、记一顿 / 补记、微量营养；周月 = `nutritionSummary` 平均、按天的图、热力格）、
  健身与锻炼（`FitnessViews.swift` 的 `FitnessView`：分页 记录（日 / 周 / 月，`fitnessSummary`，计划和实际对照，“记一笔”放进收件箱）/ 长期趋势 / 计划与动作）、
  时间管理（`SleepViews.swift` 的 `RestView`，`AppModel.Page.rest`；分页 `AppModel.timeTab`：专注 = `FocusViews.swift` 的 `FocusDayPage` / `FocusRangePage`，只读手机写的 `健康/专注/`；休息与放松 = 记一晚、`sleepSummary` 平均几点睡几点起、睡眠时段图）；三页共用 `HealthPageScaffold`，`AppModel.Page.isHealth` 判断是不是这三页。
  营养页最下面是体重（`WeightSection`；`LifeOSCore/Weight.swift` 读写 `健康/体重.md`，目标范围来自 `目标.md` 的 `weight_gain_min/max`）；
  休息与放松分页的周 / 月有 `SleepContextSection`：训练（训练记录）和考试（`AppModel.examDays`，不受图层开关影响）标在时间轴上，`SleepComparison` 分开平均。
  营养页分页 记录 / 食谱 / 购物清单 / 备餐（`RecipeViews.swift`；`LifeOSCore/Recipes.swift`：`Recipe` 读 `健康/食谱/`，
  `ShoppingList` 按食谱和份数合并材料、读写 `购物清单.md`，`MealPrep` 读写 `备餐.md`；“吃了一个”用 `appendMeal(nutrition:)` 按表头填营养）。
  新加 UI 文件后要重新跑 `xcodegen generate`（`.xcodeproj` 不进 git）。
  每天的目标按 `HealthSnapshot.targets(on:)` 取（`健康/目标历史/` + `目标.md` 的 `since`）；平均只用 `completeDays`（饮食文件 `complete`，没写时过去算记全、今天不算）。
  睡眠：`LifeOSCore/Sleep.swift` 解析 `健康/睡眠/YYYY-MM.md`（表 `| 日期 | 入睡 | 起床 | 时长 |`，日期是起床那天，没写时长就按入睡、起床算，跨午夜照算）；
  界面在 `LifeOS/UI/SleepViews.swift`（`RestView`）：“记一晚”表单（`HealthStore.recordSleep`，同一天替换、按日期插入、可撤销）+ 统计和记录；今天卡片上有“昨晚睡了”。

- **消费**（`plugins.finance`）：`LifeOS/UI/FinanceViews.swift` 的 `FinanceView` 分 概览（类别圆环 `CategoryDonut`、本月累计对照上月 `CumulativeSpendingChart`、预算进度 `BudgetProgress`）/ 流水 / 账户 / 订阅；
  `LifeOSCore/Finance.swift` 解析 `财务/流水/*.md`、`账户.md`、`订阅.md`、`预算.md`（预留），订阅扣款日上日历（期限）。
- **物品**（`plugins.things`）：`ThingsView` / `ThingsPanel`：`LifeOSCore/Things.swift` 解析 `物品/*.md`（`type: thing`），算下次补货、保养（`Interval`），
  并生成日历上的出现（退货、保修 = 期限；补货、保养 = 提前 7 天的时间窗）。界面在 `LifeOS/UI/ThingsViews.swift`：
  找东西 / 资产 / 补货与保养 / 售后 / 搬家，加上每件东西的详情页（`maintenance: detailed` 的有规格、保养计划、保养记录）。
  分页用自己画的 `TabStrip`：五个分页的原生分段控件在窄栏里会触发 AppKit 约束死循环（NSGenericException）。

- **出行**（`plugins.travel`）：`LifeOSCore/Travel.swift` 解析 `出行/*.md`（`type: trip`，按天的时间线、交通、住宿、期限、预算、要带清单）和 `出行/想去.md`；
  `TravelCalendar` 把整趟行程（跨天）、带时间的安排、期限、免费取消截止放上日历。界面 `LifeOS/UI/TravelViews.swift`：近期 / 全部 / 想去，
  详情页按天浏览（当天时间线、当天交通、当晚住宿）。App 只会改“要带”清单的勾（`TravelStore.togglePacking`，核对那一行内容才改）。
  分享：`LifeOSCore/TripShare.swift` 生成微信文字、.ics、网页（带隐私选项）；`LifeOS/UI/TripShareViews.swift` 是分享面板和长图（ImageRenderer）。
  App 只做文字、长图、.ics；分享链接（`share_url`）由用户在会话里叫 agent 发布，App 里只显示和复制已有链接。
  没写 start 的出行是“想法”（`Trip.dated == false`，start 记成 .distantFuture）：能打开详情页，不上日历，列表里放在“还没定日期”。
- **远景**（`plugins.vision`）：`LifeOSCore/Vision.swift` 解析 `远景/愿景/`（`type: vision`，`shape: timeline` 时间甬道 + checkpoint 表，
  `shape: list` 平铺清单 + 标签）、`远景/项目/`（`type: project`，步骤、进度、进展记录）、`远景/奇思妙想/`（`type: idea`，分类）。
  `FuzzyTime` 把“2026-12 中旬”“2027 夏”这类模糊时间解析成一段区间。`VisionCalendar` 只把项目里带日期的步骤放上日历
  （checkpoint 常和已有事项重合，不上日历）。界面 `LifeOS/UI/VisionViews.swift`：愿景 / 项目 / 奇思妙想，时间甬道 `VisionCorridor`。
  清单型愿景的每个地方按“行程”列（或名字）对应一个出行，点开跳到出行详情页，返回回到愿景（`tripReturnVisionID`）。
  内容都由 agent 写；App 只会改项目步骤的勾（`VisionStore.toggleStep`，核对那一行内容才改）。
- **收藏**（`plugins.cards`）：`LifeOSCore/Cards.swift`：`CardsStore` 读 `收藏/卡池/*/卡池.json`、`收藏/积分.md`（只加不减的账本，按“编号”去重）、
  `收藏/抽卡记录.md`；`CardPoints.awards` 从健康、专注、远景、出行算出该得的积分（`AppModel.loadCards` 每次 reload 补上没记的）；
  `CardDrawer.draw` 抽卡（概率、十连保底史诗、9 连普通保底、新卡优先、重复退分）。电脑版 `CardsView.swift`：积分、抽卡（`DrawStage` 卡包抖动 → 光 → 卡背发光、点开翻面，有声音）、
  陈列馆（按小套装，空槽显示编号）、`CardDetail`（鼠标倾斜、翻面、名画看原图）。卡面 `LifeOS/UI/Shared/CardFace.swift` 两端共用
  （稀有度边框：铜 / 银扫光 / 金扫光 + 光晕 / 镭射彩虹边框 + 彩虹膜 + 星点）。手机 `PhoneCardsView.swift` 只看：今天页底部进入，细看时陀螺仪倾斜、翻面有声音和震动。
  卡池素材（奇观图用 mflux + Z-Image-Turbo 本地画，名画是公有领域原图）不在仓库里。
- **听**（`plugins.podcast`）：播放器只在手机版（底栏第四个“听”），电脑版只有“讲稿”页看讲稿。播放手机上另选的一个音频文件夹
  （比如 Möbius Sync 同步过来的 `SharedDocs/讲书/`），和 vault 是两个 bookmark（`PodcastModel.bookmarkKey`）。
  `LifeOSCore/Podcast.swift`：`PodcastLibrary.scan` 把每个子文件夹当一个节目（选的文件夹本身有音频也算一个），`.` / `_` 开头的跳过；
  同名 `.md` 是讲稿；节目文件夹或选的文件夹里的 `podcast.xml` 提供标题（去掉“节目名 · ”前缀）、简介、时长，按 enclosure 的 `节目/文件名` 对应。
  `LifeOSPhone/PodcastModel.swift`：AVPlayer、后台播放（`UIBackgroundModes: audio`）、锁屏 / 控制中心 / 耳机（`MPRemoteCommandCenter`）、
  倍速、后退 15 / 快进 30、定时关闭、放完以后按播放模式接（`PodcastModel.PlayMode`：放完就停 / 顺序播放 / 列表循环 / 单集循环，存在 UserDefaults；
  `skipPlayed` 打开时自动接跳过听完的）；播放器上一集 / 下一集（`nextEpisode` / `previousEpisode`，紧挨着的那集，听完的也放、从头放；
  上一集在这集放了 5 秒以上时先回开头），耳机和锁屏的“上一首 / 下一首”也是换集；离结尾不到 20 秒算听完。
  章节：m4a 里的 QuickTime 章节轨（讲书的 `synth.py` 按讲稿 `## ` 小标题写），`PodcastModel.chapters(of:)` 用 AVFoundation 读；
  播放页显示当前章节、章节列表、上一章 / 下一章（换集按钮下面单独一排；`PodcastChapter.previousStart`：本章放了 3 秒以上先回本章开头）。没有章节的音频照常放。
  讲稿：`PodcastNotes.parse` 去掉 frontmatter、按空行切段，一段一段显示；每集看到第几段存在 UserDefaults（`podcastNotesPosition`），
  下次打开滚回去；和章节同名的小标题能点，点了从那一章开始放。
  讲稿“跟随”（2026-12-05 加）：讲稿页左上角开关（UserDefaults `podcastNotesFollow`，所有集通用），这集正在放时把正在念的那段标出来（左侧竖条 + 浅底色）、自动滚到屏幕 30% 处；
  手动拖动后先不跟，底部出“回到正在念的”。每段开始时间来自音频旁边的同名 `.timing.json`（`synth.py` 合成时写，旧音频用 `_工具/timing_from_log.py` 从合成日志补算），
  `PodcastTiming` 读、`PodcastNotes.cues` 按顺序对上念出来的段（`isSpoken`：普通段落、不算停顿行），段数一样且九成以上核对文字（`timingKey`，和 `synth.py` 同规则取前 20 个字）一致才用；
  否则 `PodcastNotes.estimate` 按章节开头（准）+ 字数估算，顶部写一句“位置按字数估算”。`PodcastNotes.block(at:in:)` 找当前那段（提前 0.2 秒）。
  防来回跳（2026-12-06）：当前段由 `PodcastFollower`（`Podcast.swift`）定——往后进了下一段（提前 0.2 秒）就换，往回只有退到当前段开头前 1 秒以上才换，cue 先整理成不往回走；`PodcastModel` 用 `PodcastSeekFilter` 挡掉 seek 完成前周期回调读到的旧时间。界面只在段真的换了时滚一次（两次至少隔 0.45 秒、只滚到最后那段），播放位置只在 `PodcastPositionWatcher` 小视图里读（整页不每 0.5 秒重算），段落是 `PodcastNotesRow`（Equatable，markdown 预先解析）；不用 `scrollPosition(id:)`（会和 `scrollTo` 抢位置），阅读位置用只读的 `onScrollTargetVisibilityChange` 记；高亮只画背景和竖条、不改排版；用 VStack 不用 LazyVStack。
  进度、倍速、播放模式存在手机 UserDefaults（`podcastProgress` 等），**不写任何同步文件夹里的文件**。界面在 `LifeOSPhone/PhonePodcastView.swift`。
  电脑版只看讲稿（2026-11-08 加）：左栏“插件”里的“讲稿”（`AppModel.Page.podcast`，`LifeOS/UI/PodcastNotesView.swift`），左边节目和每一集（`PodcastLibrary.scan`），
  右边按 `PodcastNotes.parse` 一段一段显示，“目录”跳到 `## ` 小标题，字号可调，“播放音频”交给默认 App 打开。自测 / 快问快答（小标题带这两个词的那节）的答案先藏起来，停顿行“（停 N 秒）”的位置是“看答案”按钮，顶部可勾“显示全部答案”（`PodcastNotes.quizAnswers`）。文件夹默认 `~/Desktop/SharedDocs/讲书`，
  “换文件夹…”存在 UserDefaults `podcastFolderPath`；上次看的那集、每集看到第几段也存在本机 UserDefaults，不写文件。调试：`-debugPage podcast`。

## 读取 CourseOS 的什么

`_exports/期末总进度.md`（只有手机专注选择器读；旧位置学期根目录也认）、`courseos.json`（课程是否追踪 + 手填档案）、`.courseos/profiles/*.json`（上课时间/地点）、
`_exports/planvault-time-sensitive.md`（截止、考试、预估工作量、status）、`.courseos/projects/*.json`（追踪中的子任务）。

`lifeos.json` 的 `courseos.semester` 支持相对路径（`LifeConfig.CourseOSLink.resolvedSemesterURL(vault:)`，
以 `/` 开头按绝对路径，否则相对 vault 文件夹解析），同一个 Obsidian 目录下的两个兄弟 vault 换电脑、换用户名不用改配置；
设置里的文件夹选择器（`SettingsView.chooseSemester`）用 `LifeConfig.CourseOSLink.relativePath(from:to:)` 自动存成相对路径。

## 手机版（`LifeOSPhone/`）

- **手机只写五样**（专注、训练、睡眠是 2026-11-05 用户同意的，第五样是 2026-12-05 同意的）：勾购物清单、专注、训练、睡眠、专注结束时勾上联动的远景步骤；其他内容由电脑决定。
  另外是派活（2026-12-07 第一期，见下）和看板的决策回复（2026-12-17，见下）。
- **执行 Tab / 派活**（2026-12-07 第一期，用户定直接做；这是“App 里没有 agent 按钮”的例外，只限这一处，见 vault `派活/资料/甘特图提案/合并稿.md` 第五节）：底栏“专注”改名“执行”（`PhoneExecuteView`），导航栏中间分段 专注 / 派活
  （`ExecuteSegmentPicker`，存在 UserDefaults `executeSegment`；专注段就是原来的 `PhoneFocusView`，功能不变）。
  格式以 vault 的 `派活/资料/甘特图提案/第一期规格.md` 为准（Mac mini 上的 runner 也照它读写，**改格式两边一起改**），RULES 第 17 版“插件 · 派活”有摘要。
  `LifeOSCore/Dispatch.swift`：`DispatchStore.load` 读 `派活/*.md`（`type: agent-task`）+ `派活/报告/` 同名报告，跳过 `.sync-conflict-` 副本；
  `DispatchTask.status` 按规格算（`state: 取消` → 已取消 > `已收` > 报告 `status` > 待接），`DispatchStatus.group` 分组（卡住了 / 失败归“有报告”）；
  报告“需要你批”取正文里最后一个以“需要你批”开头的标题下的列表项。写入只碰活文件（`isTaskFile`，报告一律拒绝），都经 `SafeFileWrite.update`：
  `create`（`YYYY-MM-DD HHmm 标题.md`，标题取指令第一行前 24 字，重名加 ` 2`）、`reply`（`## 回复` 追加 `- MM-dd HH:mm 原话`）、
  `approve`（`## 批准` 追加 `- [x] 原文`，已勾过不重复）、`setState`、`setKeep`（“留着”，`keep: true` / 删掉这一行）。
  界面 `LifeOSPhone/PhoneDispatchView.swift`：列表分组（已收 / 已取消折叠）、新建 sheet（项目 → 一句话 → 紧急 → 预算 → 派）、详情（指令、回复、需要你批的批准按钮、
  报告用 `MarkdownBlocks` 渲染、照这个继续 / 回复… / 分享全文 / 留着 / 已收 / 取消）。没有未读红点、逾期红字。归档由 runner 做，文件没了列表里自然消失。
  调试：`-debugTab 4 -executeSegment 看板`（看板的调试参数见“看板 v2”），再点底部“旧派活与报告”（`-debugDispatch` 只在旧派活列表自己是根视图时有用，现在推进来后不再生效）。
- **看板 v2**（2026-12-26，0.5.0；下面 12-17 到 12-20 的几条讲的解析照旧，界面以这条为准）：两端都是 首页 / 推进图 / 阅读 / 数据 四页，**数据格式和脚本见 `docs/board-v2-格式.md`**。
  - 页面全在 `LifeOS/UI/Shared/Board*.swift`，两端共用，只拿 `BoardData`（两端 Model 的 `boardData`），不依赖 AppModel / PhoneModel；点了去哪用环境里的 `openBoard`（`BoardDestination`）。手机 `PhoneBoardView` 只管导航栈，电脑 `BoardViews.swift` 只管外框、返回、截图。
  - 解析和计算在 LifeOSCore：`BoardHome.swift`（待办〔标记〕、进展、首页怎么分）、`BoardFlow.swift`（推进图解析、`FlowAnalysis` 算能不能开工 / 关键路径 / 可选 / 圈，`FlowLayout` 排版）、`BoardReading.swift`（草案 + 长文、几分钟、“读过”、本地图片）、`BoardUsage.swift`（用量.json、本周对上周）。测试 `BoardV2Tests.swift`。
  - 首页的规矩：待办一条都不丢（放不下的进“其余”）；没标记过时限时不说“没有”；坏的推进图只提示不崩、写得不对的步骤不算“能开工”；没数据写“没记”，不画 0；每张图写数据到什么时候。
  - **时区**：看板的日期都按 `派活/看板.json` 的时区（`LifeOSCore/BoardClock.swift`，没有就用设备的），不按设备。看板页面里写日期一律用 `BoardFmt.…(…, calendar)`（`BoardData.calendar` 或环境里的 `boardCalendar`），**不要用 `Fmt` 的日期函数**（它按设备时区）；用量相关的用 `BoardUsage.calendar`。日历、提醒照旧按设备时区。
  - “读过”只存本机 UserDefaults `boardReadingMarks`（id → 内容指纹），不写 vault。看板别的都只读。
  - 决策卡并进“等你一句话”，版本卡进项目详情（`AppVersionCard.project(in:)`），按愿景分组在“所有项目”里。
  - **推进图是总览—详情**（2026-12-29）：四页里的“推进图”先是总览 `BoardFlowOverview`（一张图一张卡），点进去是 `BoardFlowPage`。摘要、排序（轮到你 → 有在做的 → 别的，同组更新晚的在前）、折叠（做完的、不是“在用”的）、前后张在 `LifeOSCore/BoardFlowOverview.swift`，测试 `BoardFlowOverviewTests.swift`；读不了的图不折。
    电脑：`AppModel.boardFlowFocus` 是唯一的“正在看哪张”（nil = 总览），宽的时候左边常驻名单；这一页名单和图各滚各的，外面不套 ScrollView（`boardShowsFlow`）。快捷键：总览里方向键 + 回车，图里 ⌥⌘↑ / ⌥⌘↓ 换图、Esc 返回。手机：推进导航栈，右上角上下箭头换图（不压新的一层）。
    进度条两端、三处（总览、名单、图头）共用 `FlowSegmentBar`，颜色和图里圆点一致：绿 = 做完，橙 = 你，蓝 = 后台，斜纹 = 在做，空心 = 在等。上次看的那张记在本机 `boardFlowName`，总览里标出来。
  - 图形颜色用 `BoardColor`（橙 = 你、蓝 = 后台、绿 = 做完 / 去过），改色先跑 dataviz 的 `validate_palette.js`；文字用 `Theme` 里深一档的，次要小字用 `Theme.quiet`（≥ 4.5:1），不用系统 `.secondary`。状态都另有图标或文字，不靠颜色单独表意。
  - 调试：`-debugBoardTab 首页|推进图|阅读|数据`、`-boardFlowMode time`、`-debugBoardExpand 1`（展开“其余”），手机 `-debugBoardScroll <点数>`，电脑 `-debugBoardSnapshot <目录>`（加 `-debugBoardDark 1`、`-debugBoardWidth`；单张推进图按 `-debugBoardHeight` 那么高画，默认 900），`-debugBoardOpen` 的写法见 `BoardDestination.init(debugArgument:)`。
- **看板**（2026-12-17，替代执行 Tab 的“派活”段；`ExecuteSegment.board`，分段 专注 / 看板）：界面 `LifeOSPhone/PhoneBoardView.swift`，
  上面“要你决定”（`state: 等你` 的决策卡，按 effort ⚡ → ✍️ → 🧠、再按 created 排，标题旁数量）、下面“项目”（按 等你 / 卡住 / 进行中 / 暂停 / 完成，
  同状态按 `order` 再按标题；完成折叠成“已完成 N 个”）、“草案”、“版本”（见下）、底部小链接“旧派活与报告”推进原来的 `PhoneDispatchView(embedded: true)`。下拉刷新和每次出现都重读。
  解析与写入在 `LifeOSCore/Board.swift`（`BoardStore`，测试 `BoardTests.swift`），跳过 `.sync-conflict-` 副本，文件夹不存在 = 空。
  - `派活/项目/*.md`：frontmatter `type: project-board`、`title`、`status`（等你 / 卡住 / 进行中 / 暂停 / 完成，认不出当进行中）、`summary`、`next`、`owner`、
    `updated`（原样显示）、`order`（可选整数，小的在前）；正文 `## 进展记录` 下按时间写的列表，手机原样渲染。手机只读。
  - `派活/决策/*.md`：frontmatter `type: decision`、`title`、`project`、`effort`（⚡ / ✍️ / 🧠）、`state`（等你 / 已定）、`created`、`report`（可选，vault 相对路径，存在才给“看报告”）；
    正文 `## 背景`、`## 总管建议`、`## 你的决定`。**12-17 起手机只读**（用户定：批复都在对话里告诉总管，只有总管写看板文件，避免 Syncthing 冲突）；
    `BoardStore.answer`（在 `## 你的决定` 下追加一行）还留在 LifeOSCore 里、有测试，但界面不再调用。
    这一节有 `- ` 行就显示“已回复，等总管处理”。
  - **草案**（2026-12-19）：`派活/草案/*.md`，要用户看、改、拍板的规格 / 方案 / 调研报告，总管写。`LifeOSCore/BoardDrafts.swift`：`BoardStore.loadDrafts`（一层 .md，跳过隐藏文件、软链接和冲突副本），
    `BoardDraft` 标题取 frontmatter `title`、没有用文件名，`status` 显示成小标签，按文件修改时间新的在前（同时间按标题）。点开用 `DraftReaderContent`（`MarkdownBlocks(largeHeadings: true)`）读全文。
    **引用草案的写法约定**：总管在项目卡、决策卡（和草案之间）引用草案时，一律写标准 Markdown 链接 `[标题](派活/草案/文件名.md)`；
    文件名有空格时写成 `[标题](<派活/草案/文件名.md>)`。App 只认这种链接（`.md` 可省、中文 / 括号 / 百分号编码都行），**不在自由文本里猜路径、不认 `[[…]]`**（2026-12-19 定，三轮审查后放弃自动识别）。
    `DraftLinks`：`draftName(fromTarget:)` 把链接目标解析成草案名（不在 `派活/草案/` 下或在子文件夹里的不算）；`linkTargets` 找 `](…)` 的目标（圆括号按平衡配对、`<…>` 到 `>` 为止，只在同一行、线性），
    成对 ``` 代码块和行内代码里的不算（`MarkdownScan`，和 MarkdownBlocks 共用）。正文原样存、原样交给 `MarkdownBlocks`；MarkdownBlocks 入口用 `rewriteTargets` 只把草案链接的**目标**换成 `lifeos-draft://open?name=…`
    （中文、空格、括号的相对路径交给 AttributedString 点不了），链接文字和其他内容不动。看板在 NavigationStack（手机）/ BoardView（电脑）上挂 `openURL` 拦下，推进草案页；
    草案不存在时显示“没找到这份草案”；其他链接交给系统。项目卡详情另列“提到的草案”（`referenced`，只列存在的）。测试 `BoardDraftTests.swift`。
  - **资料**（2026-12-20）：`派活/资料/`（会议记录、调研笔记、`甘特图提案/` 等参考资料，可以有子文件夹），总管写，不单独成栏。标准链接 `[标题](派活/资料/子文件夹/x.md)` 也在 App 里打开：
    `DraftLinks.referencePath(fromTarget:)` / `url(forReference:)`（`lifeos-draft://open?path=…`）/ `referencePath(from:)`，`isSafeReferencePath` 要求每段不空、不以 `.` 开头（没有 `..`、隐藏文件夹）；
    `BoardStore.loadReference` 解开软链接后还得在 `派活/资料/` 里、是普通 .md 才读。电脑 `BoardOpen.reference`、手机 `BoardRoute.reference`，不在显示“没找到这份资料”。测试 `BoardReferenceLinkTests`。
  - **版本**（2026-12-19）：`派活/版本/{App名}.md`（`type: app-version`），每个自家 App 一张卡，总管写。`LifeOSCore/BoardVersions.swift`：`BoardStore.loadVersions`（按 `order` 再按标题，跳过冲突副本），
    `AppVersionCard`：frontmatter `title`（没有用文件名）、`version`、`updated`、可选 `repo` / `platforms` / `installed_mac` / `installed_phone` / `summary` / `order`；
    正文 `## 版本记录` 下每版 `### v0.6.3 · 2026-12-19`（`AppVersionEntry.parseHeading`，也认 ` - 日期`、`（日期）`、只写版本号），下面的顶层 `- ` 是这版的更新。
    `VersionNumber` 要符合 `^\d+(\.\d+)*(-.+)?$`（ASCII 数字，前面可带 v），按 SemVer 比：数字逐段（0.10.0 > 0.9.9，1.2 == 1.2.0），预发布比正式版小（1.0.0-rc.1 < 1.0.0）；
    认不出的版本（如“未定版本”）原样显示、不加 v、不比新旧（`versionLabel`）。只写日期的 `### 2026-12-17` 当一版、版本号留空；标题里 `：` 也当分隔。卡片（`VersionCardSummary`）显示名字、版本、日期、最新那版（和 `version` 对上的那条，对不上取最上面）前 3 条；
    `installed_*` 比 `version` 旧时标“装的不是最新（装的 x）”，没写或认不出不显示。点开 `VersionDetailContent` 看整份记录。测试 `BoardVersionTests.swift`。
  - 看板两端共用的小视图在 `LifeOS/UI/Shared/BoardShared.swift`（状态点、草案行、草案阅读、版本卡），只拿数据、不依赖 AppModel / PhoneModel。**看板（含草案、版本）两端都只读，不写任何文件。**
  - **电脑版看板**（2026-12-19）：左栏“随手 → 看板”（`AppModel.Page.board`，`LifeOS/UI/BoardViews.swift`），要你决定（已定的折叠）、项目（完成的折叠；详情 summary / next / 提到的草案 / 进展记录）、草案、版本；
    详情页顶上返回回到来路（`AppModel.boardOpen` / `boardHistory`）。没选中事项时收起右栏（`Page.hidesEmptyInspector`）。数据在 `AppModel.reload` 里读，vault 有变化自动刷新。
    调试：`-debugPage board`、`-debugBoardOpen draft:<文件名>|project:<标题>|decision:<标题>|version:<App 名>`、`-debugBoardSnapshot <目录>`（离屏画总览和各详情页 PNG 后退出，目录在 vault 里面就拒绝；ImageRenderer 画不出按钮，返回按钮那里是黄色占位）。
  - **看板 ↔ 愿景**（2026-12-20）：项目只住 `派活/项目/`，卡片可选 frontmatter `vision: "[[读 PhD]]"`（`BoardProject.vision`，规整同 `VisionProject.link`）；`远景/项目/` 已空（代码还认）。
    电脑版看板“项目”按愿景分组（`BoardProject.groupedByVision`：远景页愿景顺序 → 写了但没有那个愿景文件的 → “未归类”最后）；远景页愿景详情“相关项目”和卡片上的“N 个项目”也算这些看板卡，点了跳到看板那张卡（`AppModel.showBoardProject`）。手机看板不看 `vision`。
  专注、训练、睡眠的读写在 `LifeOSCore/PhoneRecords.swift`，都经 `SafeFileWrite.update`（NSFileCoordinator 里从磁盘重读 → 改 → 写到 App 临时目录再 rename）：
  - 专注：`FocusStore.append` 往 `健康/专注/当天.md` 追加一行（只有手机写这个文件夹）。界面 `PhoneFocusView.swift`（底栏“专注”），
    状态 `FocusModel.swift`：时长 = 预设 25/45/60/90 分钟 + 拨盘（`MinuteDial`，5–180 分钟、每格 5 分钟，一圈 180；沿圆环拖或点 − / +）或正计时；
    “做什么”可以自己写，或从选择器选（`LifeOSPhone/FocusPicker.swift` 的 `FocusPickerSheet`，2026-12-05 专注升级第一期）：分组、可搜索，来源是今天的事项、最近用过的、
    期末总进度的块（`LifeOSCore/FocusSources.swift` 的 `FinalsProgress`：只读学期目录 `_exports/期末总进度.md`（没有再读根目录下的），每个 `## ` 小节里第一列是 ☐ / ◐ / ☑ 的表，☑ 排最后；`PhoneModel.finals`）、
    远景项目没勾的步骤（`VisionSnapshot.openSteps`）。选了期末 / 远景的，`FocusModel.link`（`FocusLink`）记着来源，自己把“做什么”改成别的就清掉；
    结束页多一个“这块怎么样了”（没动 / 做了一部分 / 做完了，可以不选）。来源和状态写进专注记录那一行“备注”格末尾的标记 `〔期末：课 › 块：做完了〕`
    （`FocusLink.marker` / `split`，读的时候从备注里拆出来，旧行照常读；格式见 RULES 第 14 版）。**期末总进度 App 永远不写**，由 agent 之后据此更新；
    **远景步骤**（第五样）：结束时选了“做完了”，`PhoneModel.saveFocus` 先写专注记录，再调 `VisionStore.completeStep`（`FocusSources.swift`）：
    按项目标题找到 `远景/项目/` 里唯一的那个文件，经 `SafeFileWrite.update` 从磁盘重读，用 `ProjectStepTick.tick`（`Vision.swift`）按步骤原文（去掉行尾日期、按标记规整）+ 没勾
    在 `## 步骤` 一节里找那一行，只把勾选框那个字符换成 `x`（`StepCheckbox.set`，电脑版 `VisionStore.toggleStep` 也用它）；
    远景插件没开就不碰（也不提示）；找不到、已经勾了、同名步骤不止一步（规整后撞名也算，哪怕只剩一步没勾）或项目同名就不写，底部提示一句，专注记录和标记照常；“没动”“做了一部分”“不说”不碰项目文件（RULES 第 15 版）。
    手机开始写 `远景/项目/*.md` 后，电脑刚改过、还没同步时可能出 Syncthing 冲突副本（`.sync-conflict-*`，会被当成同名项目），由 agent 合并。
    切到别的 App 超过 15 秒记一次离开，
    锁屏不算（`LifeOSCore/FocusAway.swift`：锁屏 / 解锁通知 + 活着时每秒看 `isProtectedDataAvailable`，锁着的时间扣掉；后台期间 App 被挂起过就不记这次离开；
    `AudioCue` 在音频被打断、设备变了、音频服务重置后重新放静音；调试记录 `FocusLog` 存 UserDefaults，专注页最下面“离开判定记录”能看）；到点语音 + 本地通知（后备）；结束写一句、可“记下，休息”。电脑版今天卡片显示专注了多久（`AppModel.focus`）。
    **休息**（2026-12-05 专注升级第二期）：专注页顶部分段 专注 / 休息（`FocusModel.mode`），休息不用先专注；时长 5/10/15/30 + 拨盘（`MinuteDial(range: FocusModel.restDialRange)`，5–60、一圈 60），
    做什么可不选（`RestActivityPicker`：讲书 / 音乐课 / 开发 / 走一走 / 其他自己写，休息中也能改）；专注结束页的“记下，休息”走同一个 `FocusModel.startRest`（第一期的“结束后休息”Stepper 已去掉）。
    休息时切出去、锁屏都不记离开；到点说“休息结束。接着专注「…」吗？”+ 后备通知，专注页顶部出 `FocusAskNext`，“接着专注”用上次的做什么 / 联动 / 时长直接开始（App 被杀超过 30 分钟才回来就不问）。
    休息记在同一个 `健康/专注/当天.md` 表里：“做什么”格以 `〔休息〕` 开头（`FocusStore.restMarker`，`FocusSession.kind == .rest`；不到 1 分钟不记；专注的做什么以标记开头时写成 `[`），RULES 第 16 版。
    `FocusStore.load` **只返回专注**（电脑版、积分、“最近用过”都用它，不会算进休息），`loadRests` / `loadAll` 拿休息；`FocusSummary.minutes` / `byLabel` 也跳过休息，`restMinutes` 算休息。
    休息结束后先放进 `FocusModel.unsavedRests`（存档里），经 `attach`（启动时接上 `PhoneModel.saveRest`）写文件，写不上回到前台再试。专注页“今天”列出休息行、表头写“休息 N 分钟”；电脑版暂不显示休息（第三期做统计）。
  - **专注分类**（2026-12-20）：`健康/专注分类.md`（`type: focus-categories`，总管和用户维护，App 只读；`LifeOSCore/FocusCategories.swift`，测试 `FocusCategoryTests`）：
    `## 分类` 嵌套列表最多三层，`## 旧名字对照` 表 `| 旧写法包含 | 归到 |`（包含匹配、第一条命中）。手机选择器“最近用过”“今天的事项”下面多一节“分类”，一层层点（`FocusCategoryList`），
    第三层自动多“没细分”（停在第二层），没孩子的项直接选；写进“做什么”的是 `科研 › agentic judge › 读论文`（每段按 `FocusLink.sanitize` 洗过，`FocusCategories.label`）；搜索时列出整条路径。文件没有 = 这一节不出现。
    电脑版专注周 / 月“按分类分”（`FocusBreakdown.build`，`FocusCategoryBreakdown`）：有 ` › ` 按它切，否则旧名字对照，否则“未分类”；休息不算；可展开到二、三层，右边和上周 / 上个月比（还没过完时和同期比：`FocusBreakdown.comparison`）；训练记录那支 id 带前缀、`minutes(at:fromWorkouts:)` 分开查，专注里写“锻炼 › …”也不撞。
    **锻炼**来自 `健康/训练记录/` 的 `duration`（`HealthStore.minutes`：`20:29` 分:秒、`1:05:00`），第二层按 kind（跑步 / 力量 / 其他），标“来自训练记录”，**不算进专注时长**（今天卡片、收藏积分不变）。调试 `-debugFocusExpand 1` 截图时全部展开。
  - 训练：今天页“今天练什么”（`PhoneWorkoutView.swift` 的 `PhoneTrainingSection`，按 `训练计划.md` 今天那行 + `动作/` 的目标和 `Exercise.suggestedWeight`）→ 全屏训练页；
    `WorkoutModel.swift`：做完一组 → 组间休息（`Exercise.defaultRest`，±15 秒记在 UserDefaults `workoutRestSeconds`，没做满 +30 秒），
    剩 10 秒和到点用语音说下一组；练完 `HealthStore.writeSession` 新建 `训练记录/YYYY-MM-DD 标题.md`（`source: phone`，不覆盖，重名加 ` 2`）。
    动作“记录”表由 agent 之后补，手机不改 `动作/`。
  - 睡眠：`PhoneUsage.swift` 记“在用手机”的时刻（LifeOS 进出前台、App 活着时的锁屏 / 解锁、快捷指令自动化调用的 `RecordPhoneUseIntent`“记一下用了手机”），
    `SleepInference.lastNight` 在早上 5 点后推算昨晚（最长的半夜空档 ≥ 3 小时，并上中间看一眼手机不超过 20 分钟的空档），
    `HealthStore.addInferredSleep` 只补那天还没有的一行，不替换。iOS 不让 App 在后台知道锁屏 / 解锁，所以要用户自己设快捷指令自动化（设置页有说明）。
  - 声音：`AudioCue.swift`。计时期间放静音保活（`UIBackgroundModes: audio`，和别的 App 混着放），提醒用中文语音（静音键会关掉系统提示音），
    说话时压低别的 App（duckOthers），LifeOS 自己在放听书时改成临时调低听书音量；
    听书“意图在放”（`PodcastModel.isActive`，状态机是 `LifeOSCore/AudioSessionRules.swift` 的 `PodcastIntent`：按播放的一刻置位；暂停、停止、被打断、耳机断开（`routeChange .oldDeviceUnavailable`）、放完停下、定时关闭清掉；
    播放器停着且离上次按播放超过 2 秒宽限期也不算）时 AudioCue 绝不把会话改成混音（`AudioSessionRules.cuePlan`）；意图一停、还在计时就 `AudioCue.ownAudioStopped` 回到混音。
    打断结束只把打断前在放的接着放。`resume()` 在 `playImmediately` 之前走 `AudioCue.useLongFormSession(allowRestart: true)`（静音引擎在跑时改不动就先停引擎、停用会话再改）；
    播放回调里发现会话被改成混音就不停引擎地改回、刷新“正在播放”，改不动按 5 秒 → 30 秒 → 2 分钟退避，每段播放只记一次 `FocusLog`；本地通知只在 App 被杀时兜底（晚 3 秒，App 活着时先取消）。
    免费 Apple ID 用不了 Screen Time（Family Controls），所以专注不锁别的 App。
- **购物清单**：vault 通过 Möbius Sync（iPhone 上的 Syncthing 客户端）同步到手机，
  文件夹在 Möbius 里设成“发送和接收”（Send & Receive），手机写的才能同步回电脑。
  勾购物清单是 `PhoneModel.toggleShopping` → `ShoppingList.toggle`（`LifeOSCore/Recipes.swift`，电脑版 `AppModel.toggleShopping` 也用它）：
  写前在 `NSFileCoordinator` 里从磁盘重读，按 段 + 文字 + 同段重名序号（`ShoppingItem.occurrence`）+ 当前勾选状态找那一行，
  只把勾选框里那一个字节在空格和 `x` 之间换（`X` 取消时也变空格），其他字节原样；找不到 / 对不上（电脑上改过）就不写，重新读并提示一句。
  新内容先写到 App 自己的 tmp 目录，再 `rename(2)` 换掉原文件（同卷原子，不往 vault 里放临时文件）。
  手机不删除、不改名任何 vault 文件，不往购物清单加项、不清掉买好的（这些在电脑上做）。日历、营养记录、食谱仍然只读。
- 共用 `LifeOSCore`，以及 `LifeOS/UI/Shared/` 里的 `Theme.swift`、`Fmt.swift`（这两个文件不能依赖 `AppModel` 或 AppKit）。
  `PhoneModel` 的日历算法要和 `AppModel` 保持一致（`occurrences` / `loads` / `upcoming`）。
- 第一次打开在“文件”里选同步过来的文件夹：选 vault 本身或它的上级（往下找三层有 `lifeos.json` 或 `.lifeos/` 的文件夹）。
  `lifeos.json` 里的 CourseOS 是相对路径（`../GT-semseters/2026Fall`），所以要读课程就得选 vault 的上级，
  Möbius 里也要同步学期目录的 `courseos.json`、`_exports/`、`.courseos/`（专注选择器的“期末”读的 `期末总进度.md` 就放在 `_exports/` 里，不用另加）。选的文件夹存成 bookmark。
- 没有文件监听（`VaultWatcher` 只有 macOS 有），回到前台和下拉时重新读。
- 现在五页：今天（多了“今天练什么”）、日历（月历 + 这天 / 这周）、专注、营养（健康插件）、听（听插件）。营养页顶部分段 记录 / 食谱 / 购物清单（和电脑版营养页的分页对应，备餐只在电脑上）：
  记录 = 某天对目标 + 吃了什么 + 7 天热量柱；食谱（`PhoneRecipeViews.swift`）按顿分组，点进去看每份营养、材料和在哪买、做法、备注；
  购物清单按在哪买分组，点一下勾 / 取消。放进营养页的分段而不是单独一个 tab：和电脑版的结构一致，底栏保持三个。
- 调试：启动参数 `-debugVaultPath <路径>` 跳过文件选择（只在 Debug），`-debugTab 0|1|2|3` 直接打开某一页，
  `-debugPodcastPath <路径>` 跳过音频文件夹选择，`-debugPodcastShow <节目>` 打开某个节目，再加 `-debugPodcastPlay 1` 放第一集并打开播放器（再加 `-debugPodcastNotes 1` 接着打开讲稿），
  `-debugTab 4` 是专注，`-debugFocus run|done|sheet` 开始一段专注（`done` 接着打开“专注结束”；`sheet` 不开始、直接打开“专注结束”，不弹通知授权；有期末总进度时联动第一块），
  `-debugFocus restSetup|rest|next` 打开休息设置 / 开始一段 10 分钟休息（讲书）/ 直接显示“接着专注吗”，`-debugFocusPicker 1` 打开“做什么”选择器，`-debugFocusQuery <文字>` 选择器里先搜这个，`-debugWorkout 1|rest` 开始一次训练（`rest` 再做完一组进入休息），
  `-debugNutritionPage 1|2` 打开营养页的 食谱 / 购物清单，`-debugRecipe <名字>` 打开某个食谱，
  `-debugToggleShopping <那一项的文字>` 启动时勾 / 取消一次（只对 `-debugVaultPath` 指的副本，测勾选写回用）。
  模拟器读 `~/Desktop` 会卡在系统授权上，先把 vault 复制到别处再指过去。

## 版本号

2026-12-19 起按语义化版本（Semantic Versioning）：`project.yml` 里两个 target 的 `MARKETING_VERSION` 一起改——加功能升中间一位（0.1.0 → 0.2.0）、只修 bug 升最后一位；
`CURRENT_PROJECT_VERSION` 每次发版 +1。commit message 末尾写 `(v0.2.0)`。

## 签名

`project.yml` 用用户免费 Apple ID 的 Personal Team（`DEVELOPMENT_TEAM: 9DHJNL5JTU`）做 Apple Development 签名，
designated requirement 绑定证书，重新编译后不变，macOS 不会反复询问“桌面”文件夹权限（vault 在桌面上）。
用 ad-hoc 签名时每次编译都会被当成新 App，授权前读不到 vault，界面全空。编译命令加 `-allowProvisioningUpdates`。

## 验证

1. `swift test --package-path LifeOSCore`
2. `xcodebuild -project LifeOS.xcodeproj -scheme LifeOS -configuration Debug -derivedDataPath build.noindex build`
   手机版：`xcodebuild -project LifeOS.xcodeproj -scheme LifeOSPhone -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build.noindex build`
3. 改了 UI 就打开 App 肉眼确认（今天 / 周 / 月 / 收件箱 / 检查器）。
   电脑版调试参数（只在 Debug）：`-vaultPath <副本>` 换 vault，`-debugPage rest` 直接打开时间管理页，
   `-debugSnapshot <目录>` 把专注的 日 / 周 / 月 和卡面离屏画成 PNG 后退出（没有截屏权限时用）。
   手机版 `-debugCards 1` 启动时直接打开收藏。
