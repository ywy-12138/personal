# 插件整页（AddOn Pages）接口

宿主侧统一插件接口：一个 UIAddOns 插件可以把一整页立到桌面上，和内置的
设置、应用源同等对待——自己的桌面图标、从图标放大打开全屏、多任务卡片、
保活。宿主管图标、打开、卡片和保活；插件管页面本身。

这是通用接口，不为任何单个插件留专用分支。第一个使用它的插件是红果
（短剧整页），后面其他插件走同一套注册。

接口定义在 `LiveContainerSwiftUI/Utilities/LCUITweakHelper.h`，与既有的
设置页注册（`registerSettingsPage:`）并列。整页接口版本为 1
（`+addOnPageAPIVersion`）。

## 包形式与安装

- 插件是 `.dylib` 或 `.framework`，放在本容器的 `Tweaks/UIAddOns`，
  启动时加载进宿主进程本身（不是 guest 进程）。页面 VC 就活在宿主进程里，
  后台挂起、内存压力都跟随宿主，不走 guest 的后台机制。
- 安装/更新：在「设置 > 插件（Add-Ons）」导入；同名导入即覆盖更新。
  也可以从「文件」直接放进 `UIAddOns`。
- 开关：每个插件一个开关（文件加 `.disabled` 后缀即关），另有插件总开关。
  两者任一关，整页图标、卡片、保活页面立即撤下（见生命周期）；插件代码
  本身要到宿主重启才真正卸载/加载，这是 UIAddOns 的既有行为，整页不例外。
- 插件不链接宿主。所有注册都运行时按类名查找 `LCUITweakHelper`，
  旧宿主没有这个接口时安静跳过即可（见能力查询）。

## 注册

在插件 constructor 里注册一次。注册本身不建页面：图标先立起来，
页面第一次打开时才由 builder 构建。

```objc
// MyPage.m —— 插件自己的代码，不链接宿主
#import <UIKit/UIKit.h>

static UIViewController *MyPageMakeRoot(void) {
    return [[UINavigationController alloc]
        initWithRootViewController:[MyRootViewController new]];
}

__attribute__((constructor))
static void MyPageRegister(void) {
    Class helper = NSClassFromString(@"LCUITweakHelper");
    SEL sel = NSSelectorFromString(
        @"registerAddOnPageWithID:title:iconData:builder:");
    if (![helper respondsToSelector:sel]) {
        return; // 旧宿主没有整页接口：不立图标，其余功能照常
    }
    // 需要区分宿主行为时再查版本（旧宿主连这个方法都没有，
    // 所以先 respondsToSelector: 再调用）：
    // NSInteger v = [helper addOnPageAPIVersion]; // 当前为 1

    NSData *icon = UIImagePNGRepresentation(
        [UIImage imageNamed:@"MyPageIcon" inBundle:MyBundle()
      compatibleWithTraitCollection:nil]);
    // 直接从插件自己的代码调用，不要经别的 dylib 转手：
    // 宿主用 dladdr 从 builder / 调用者所在的镜像认归属，
    // 认错镜像，开关就撤不下这个图标。
    [helper registerAddOnPageWithID:@"com.example.mypage"
                              title:@"我的页面"
                           iconData:icon          // 可为 nil
                            builder:^UIViewController *{
                                return MyPageMakeRoot();
                            }];
}
```

Swift 插件同理，用一个小的 ObjC constructor 垫片调用 Swift 注册函数，
注册时按协议运行时查找：

```swift
@objc protocol LCUIAddOnPageRegistering {
    static func registerAddOnPage(withID id: String, title: String,
                                  iconData: Data?,
                                  builder: @escaping () -> UIViewController)
    static func addOnPageAPIVersion() -> Int
}

@_cdecl("MyPageRegister")   // 由 ObjC constructor 垫片调用
func myPageRegister() {
    guard let helper = NSClassFromString("LCUITweakHelper")
            as? LCUIAddOnPageRegistering.Type else { return }
    // helper.addOnPageAPIVersion() >= 1
    helper.registerAddOnPage(withID: "com.example.mypage",
                             title: "我的页面",
                             iconData: iconPNGData) {   // 可为 nil
        UINavigationController(rootViewController: MyRootViewController())
    }
}
```

一个插件可以注册多个整页（id 各不相同），也可以一个都不注册。

## id / 标题 / 图标约定

- **id**：插件自选、跨版本不变。图标在桌面的位置（页、文件夹、Dock）
  按 id 保存，改 id 等于新图标、旧位置作废。用自己名下的反向域名
  （`com.example.mypage`），避免两个插件撞 id。同 id 首个注册胜出，
  后来者被拒绝并打日志（`[LCUIAddOnPage] page id ... already registered`），
  谁也抢不走别人的图标和位置。空 id、空标题、空 builder 直接拒绝。
- **标题**：图标下和卡片上的名字，注册时定死。想跟随系统语言，
  注册前自己本地化好；语言中途切换要等宿主重启重新注册才更新。
- **图标**：PNG 数据，正方形，至少 180×180（桌面、文件夹小图、
  自定义预览、卡片都用它，太小会糊）。传 `nil` 或数据解不出图时，
  宿主立通用拼图块图标，卡片只显示页面画面。非正方形会被裁切填充。
  图标在注册时定死，运行中不换；深色/着色图标样式由宿主统一处理，
  插件只给一张原图。

## 整页 builder 生命周期

- **构建**：第一次打开时调用 builder 一次，返回的 VC 就是这一页，
  可以是 `UINavigationController`。页面全屏、贴边，安全区就是宿主
  窗口的安全区，自己处理刘海/底部横条。
- **保活（iPhone）**：回桌面后 VC 整个保活——导航栈、滚动位置、
  播放状态都在，再打开还是离开时的样子，和设置/应用源一致。
  宿主不替插件存滚动位置，页面自己的状态自己管。
- **iPad**：没有多任务卡片，也就不保活，和设置/应用源一样，
  每次打开 builder 现建、关闭即释放。builder 不能假设只调一次。
- **划卡回收**：多任务里把这页的卡片上划掉，保活 VC 连同导航栈
  一起丢弃，下次打开 builder 重新构建、回到第一层。这是用户
  「重新开始」的手势，插件不要在别处留一份页面状态绕过它。
- **禁用回收**：插件开关、总开关任一关闭，或插件被删除——图标、
  卡片、保活页面立即撤下；正开着的页面直接关闭。重新打开开关，
  图标回它离开时的位置（位置会被记住），页面下次打开重新构建。
  注意代码仍在进程里（重启才卸载），所以禁用后插件自己的定时器、
  播放等要靠页面 VC 释放来停，不要指望进程退出。
- **builder 缺失兜底**：页面已无注册（例如开关刚关、桌面还没来得及
  撤图标时点开）时打开被拒绝；builder 返回 `nil` 时宿主立一张只有
  标题的占位页，边缘回桌面照常可用，不会崩桌面。但 builder 正常
  路径必须返回非空 VC，占位页是兜底不是接口的一部分。
- **没有注销接口**：注册了就是这一进程生命周期内的事；撤下靠开关。
  标题/图标/builder 中途变更同样要等重启重新注册。

## 方向政策声明

方向由插件页面 VC 自己声明，宿主容器 VC 原样转发三件事：
`supportedInterfaceOrientations`、`preferredInterfaceOrientationForPresentation`、
`shouldAutorotate`。宿主不另加政策：`Info.plist` 已允许竖屏 + 左右横屏
（iPad 含倒置竖屏），宿主也没有 app-delegate 方向锁。

- 只竖屏的页面：VC 返回 `.portrait` 即可，横拿设备页面不转。
- 要横屏（如视频页）：VC 返回含横屏的 mask；子页面/模态页
  （如全屏播放器 present 出来）按 UIKit 常规由最上层 VC 说了算。
- 运行时改政策（进全屏才横）：改完调用
  `setNeedsUpdateOfSupportedInterfaceOrientations()`（iOS 16+），
  需要主动转屏时对 windowScene 发 `requestGeometryUpdate`。
  容器转发的是页面 VC 当下的回答，动态变更能传上去。
- builder 返回导航控制器时，方向回答来自导航控制器：
  需要按子页面区分方向的，自己子类化或在根 VC 上声明并让
  导航控制器转发。

## 后台音频 / PiP 等宿主能力

页面活在宿主进程里，能用的就是宿主进程已声明的能力，插件不能
给宿主加 entitlement 或后台模式：

- **后台音频**：宿主 `Info.plist` 的 `UIBackgroundModes` 已含 `audio`。
  插件自己配 `AVAudioSession`（`.playback`）、Now Playing 信息和
  远程控制命令；回桌面/锁屏后声音不断，靠的是这套，不是保活。
  不播声音时宿主进后台会被系统挂起，页面里的定时器、网络长连接
  都不能假设后台继续跑。
- **PiP**：用 `AVPictureInPictureController`，宿主已有后台音频模式，
  `canStartPictureInPictureAutomaticallyFromInline` 等按系统常规配；
  PiP 窗口归系统，页面被划卡回收时插件要自己收尾 PiP 会话。
- **其余**：通知、定位等权限是宿主 app 的权限，插件申请到的也是
  宿主的名义；用之前想清楚用户看到的是宿主在请求。

## 设置页与整页共存

两个注册互相独立，同一个插件可以在 constructor 里两个都调：

- `registerSettingsPage:`（既有）：一个插件一份，入口在
  「设置 > 插件」该插件行点进去。重复注册后者覆盖前者。
- `registerAddOnPageWithID:...`（本接口）：一个插件可多份，
  入口是桌面图标。

典型分工：整页放功能本体，设置页放开关/账号/缓存清理。
两者 builder 各自构建、互不共享 VC；要共享状态走插件自己的单例/存储。

## 与现有插件的兼容

- 设置页注册、tab 页注册（`registerTabBarItem:...`）、URL handler
  全部原样保留，签名和语义未动。只用设置页的现有插件（如旧版
  LCPet）不需要改任何代码，在新宿主上行为不变：设置页入口照常，
  桌面无多余图标，自己的悬浮层/定时器照常跑。唯一与旧宿主不同
  的是它收不到下面两件新能力（它也没问），所以在插件管理里关掉
  它要等宿主重启才真正停——这是旧插件的既有语义，不是回归。
- 整页注册表是新增的独立注册表；不注册整页的插件桌面上什么都不多。
- 归属识别与设置页同一套 dladdr 规则（`external.<文件名>` /
  `external.<framework 名>`），开关撤图标靠它，所以注册调用必须
  直接来自插件自己的镜像（见注册一节）。
- 旧宿主上新插件：`respondsToSelector:` 查不到就跳过整页注册，
  设置页等其余功能照常——插件可以一份包同时兼容新旧宿主。

## 悬浮层与生命周期（通用能力）

整页之外，接口补了两件所有插件都用得上的通用能力，给自建悬浮层
（自己的 `UIWindow`，公开 UIKit 即可，宿主不代管窗口）的插件用；
不写任何单个插件的专用分支。两者都按 `respondsToSelector:` 探测，
旧宿主没有时插件回退自己原有做法，一份包兼容新旧宿主。

- **自己的启停**：`+isCurrentAddOnEnabled` 回答调用插件当前是否
  启用（总开关开，且自己在 `UIAddOns` 的文件在且无 `.disabled`
  后缀；被删也算关）。归属按调用镜像 dladdr 认，与注册同一套
  规则，所以必须从插件自己的代码直接调用。开关/总开关/删除/
  图标显隐变化时宿主在主线程发
  `LCUIAddOnEnabledStateDidChangeNotification`（object 为 nil，
  收到后重新查询，不要记上次的值；宿主回前台也会发，覆盖在
  「文件」里改名这类宿主没经手的变化）。插件被关后代码仍在进程
  里到重启为止，悬浮层、定时器、播放靠这条通知在同一口气撤下，
  重新打开再恢复。认不出归属的调用者一律回答启用，宿主不静默
  它叫不出名字的代码。
- **宿主当前界面**：`+hostSurface` 回答宿主自己盖在桌面上的是
  什么——`LCUIHostSurfaceHome`（桌面）、`Settings`、`Sources`、
  `AddOnPage`（任一插件整页）、`AppSettings`，桌面还没立起来时
  `Unknown`；变化时发 `LCUIHostSurfaceDidChangeNotification`
  （object 为新状态的 NSNumber）。悬浮层据此在非桌面页上站开，
  不必扫宿主私有类名猜——整页插件的 VC 类名任意，本来也猜不出。
  它只报宿主自己呈现的页：guest app 窗口盖住桌面不是宿主界面，
  不在此报告内，跟随 guest 的插件仍按窗口层级判断。

LCPet 是这两件的第一个使用者：设置页注册不变、不注册整页；
悬浮层被关时即时撤下、打开整页/设置页时仅桌面模式即时隐藏，
旧宿主上自动回退它原有的类名启发式。guest 跟随（global 版 +
心跳 + 多任务小窗扫描）不在接口覆盖内，维持原样。

## 设置里管理插件页面

「设置 > 插件」点进某个插件的详情页（注册了整页或设置页的
插件行才有详情页）：详情页顶部是宿主的卡片，它注册的每页
一行，图标、标题和一个只管桌面图标的「显示图标」开关，
插件关着时整行变淡；插件自己的设置页在卡片下面。没注册
整页的插件详情页没有这张卡片，设置页全屏站着。

- 关图标：图标、卡片、保活页面立即撤下，走与关插件开关同一条
  布局 reconcile，图标位置被记住；再打开回原槽位（页/文件夹/
  Dock）。插件本身保持启用，设置页照常。
- 图标显隐是用户自己的答案，宿主侧按 page id 存
  （`NCAddOnPageHiddenIDs`），与插件开关、总开关互相独立：
  插件关着时也能预先设好，插件重新打开时按这个答案立图标。
- 开关变更与插件开关走同一条即时生效路径
  （`LCUIAddOnEnabledStateDidChangeNotification` →
  `refreshAddOnPages`），桌面在设置后面同步，不等重启。

## 旧插件兼容与迁移路径

- **旧插件在新宿主**：只用 `registerSettingsPage:`（及 tab 页、
  URL handler）的插件零改动可用，行为与旧宿主一致（见上）。
  桌面不会多出图标；插件管理里它的开关、设置页入口照常。
- **新插件在旧宿主**：所有新入口先 `respondsToSelector:` 探测，
  查不到就跳过整页注册与新能力，其余功能照常。一份包双兼容。
- **迁移**（可选，按需）：想立桌面整页的加
  `registerAddOnPageWithID:...`，设置页可保留共存；有悬浮层/
  定时器的接启停查询+通知，被关即时撤下；靠扫宿主类名判断
  当前页的换 `hostSurface`。id 一旦发布不要改（图标位置按 id 存）。

## 官方 tab 插件的桌面呈现

为官方 LiveContainer 写的插件不必改代码就能在本容器用。官方的
tab 注册（`registerTabBarItem:tag:tabBarText:tabBarSystemImage:`，
签名与语义原样保留）在本桌面没有 tab 栏可站，宿主把它映射成
整页：

- **图标**：桌面多一个图标，id 为 `tab.<tag>`（命名空间与整页
  注册 id 分开），标题用 tab 的 `tabBarText`（空则用 tag），
  图标用 tab 的 SF Symbol（`tabBarSystemImage`）立在通用底块上，
  无符号名时是通用拼图块。打开、zoom、多任务卡片、保活、
  边缘回桌面与整页完全一致；builder 第一次打开才调用。
- **去重**：同一插件既注册 tab 又注册整页时只立一个图标，
  整页胜出，不论注册先后——整页是插件用本桌面语言说的话，
  图标标题都是它自选的。`tab.<tag>` 已被别的页占着、或认不出
  注册归属时不映射，tab 本身照常登记。
- **管理**：映射页出现在「设置 > 插件」该插件的详情页里，
  「显示图标」开关同样生效；关插件、关总开关、删除插件，
  图标卡片保活立即回收，与整页一致。官方 tab 管理的显隐/
  排序对应桌面的图标显隐与拖动排序；官方的启动 tab 在桌面
  形态无对应物。
- **badge**：官方 `setBadge:forTab:` 的文字画在映射图标的
  右上角红徽标上（整页胜出时无映射图标，badge 不呈现）；
  传 `nil` 清除。注册过的 tab 都可设 badge，图标藏着也行，
  与官方一致。
- **selectTab**：官方 `selectTab:` 在本桌面呈现 tab 所指的页：
  `apps` 回桌面、`settings` 开设置、`tweaks` 开设置的模块页、
  `sources` 开应用源、插件 tab 开它的映射页（或胜出的整页）。
  选不站着的 tab（未注册、插件关、图标藏）返回 `NO`，与官方
  选隐藏 tab 一致；`selectedTab` 回答最近一次选中的 tag，
  未选过时 `apps`。选中通知照常发，object 为 tag。
- **保留 tag**：`apps`/`tweaks`/`settings` 照官方拒绝注册；
  `sources` 在官方是内置源管理插件注册的 tag，本容器应用源
  是宿主的一部分，同样拒绝外部注册，`selectTab:@"sources"`
  开应用源。官方源管理插件的 URL host `source` 同样保留：
  `livecontainer://source?url=<percent-encoded URL>` 由宿主
  路由处理（打开应用源并确认后添加，官方是直接添加、本容器
  先确认），不落到插件 handler；应用源开关关时确认会先重新
  开启，总开关关时只提示。

官方其余注册面在本容器的呈现：设置页注册进插件详情页
（点插件行进入，与官方一致）；URL handler 按 host 分发，
宿主自己的路由（启动/安装/证书）先行、其余落到 handler，
与官方分发顺序一致；应用列表 API（`apps`/`hiddenApps`/
`arm32EmuApps`/`addApp`/`removeApp`/`updateVisibility`）与
`LCUIAppListDidChangeNotification` 原样可用。包形式、放置
目录（`Tweaks/UIAddOns` 的 `.dylib`/`.framework`）、启停
语义（`.disabled` 后缀 + 总开关、重启才真正加载/卸载）与
官方一致；本容器多出的导入按钮、zip 导入、导入时自动
签名（设置 > 高级，一个开关，只在导入插件/模块时触发
一次整树签名，启动和后台不扫描，关掉即纯官方签名行为）
是宿主层便利，不改变插件的注册与加载形状。

## 真机验收清单

装上第一个整页插件（如红果）后逐项过；每项都应和设置/应用源的
同等行为一致：

- [ ] 冷启动后桌面出现图标（标题、图标正确；`iconData=nil` 时是
      通用拼图块），位置可拖动、可进文件夹、可进 Dock，长按菜单
      有打开和编辑主屏幕、没有移除。
- [ ] 点图标从图标放大打开全屏；边缘手势回桌面，图标不重影、
      不延迟出现。
- [ ] 页面内 push 到二级页、滚一段，回桌面再打开：还在二级页、
      滚动位置不变（iPhone）；iPad 上重开是新构建的第一层。
- [ ] 多任务卡片显示页面当时的画面、标题和图标；点卡片回页面；
      上划划掉卡片，再打开是 builder 新建的第一层。
- [ ] 竖屏页横拿不转；声明横屏的页（或全屏播放）能转横、退出回竖；
      横屏状态下回桌面，桌面方向正常。
- [ ] 播声音/视频时回桌面、锁屏：声音不断，控制中心能暂停/续播；
      PiP 能开、能回页面。
- [ ] 「设置 > 插件」关掉该插件：图标、卡片立即消失，正开着的
      页面被关；重新打开开关，图标回原位、页面重新构建。
- [ ] 关插件总开关：所有整页图标一起消失；打开后各自回原位。
- [ ] 同一插件同时有设置页时：「设置 > 插件」点进去是详情页
      （顶部宿主卡片、下面设置页），桌面图标打开是整页，
      两边状态互通（如设置里改的开关整页生效）。
- [ ] 只用设置页的旧插件（如旧版 LCPet）照常：设置页能开，桌面无多余图标。
- [ ] 插件详情页顶部卡片列出它注册的整页（图标/标题/「显示
      图标」开关，插件关着时变淡）；关「显示图标」图标与卡片
      立即消失、插件仍启用，再打开图标回原槽位；没注册整页
      的插件详情页没有这张卡片。
- [ ] LCPet（新版）：设置页能开、三形象切换正常；桌面悬浮正常；
      打开整页/设置页时仅桌面模式宠物隐藏、回桌面恢复；插件
      管理里关掉 LCPet 宠物立即消失，重新打开恢复；guest 跟随
      与多任务小窗坐边照常。
- [ ] 两个插件注册同一 id：先注册的图标在，后注册的被拒，日志有
      `[LCUIAddOnPage] page id ... already registered`。
- [ ] 重启宿主：图标位置保持；插件更新（同名导入）后重启，
      新版页面正常打开。
- [ ] 官方 tab 插件（只注册 tab）：桌面出图标（标题与 SF Symbol
      正确），zoom 打开、卡片、边缘回桌面与整页一致；详情页关
      「显示图标」图标消失、再开回原位；关插件图标立即回收。
- [ ] 同一插件 tab + 整页都注册：桌面只有一个图标，是整页的。
- [ ] tab 插件设 badge：图标右上角红徽标显示文字，清除即消失；
      `selectTab:` 开它的页，图标藏着时返回 NO。
