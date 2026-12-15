# HybridWebViewKit

[![CI](https://github.com/luckyhong/HybridWebViewKit/actions/workflows/ci.yml/badge.svg)](https://github.com/luckyhong/HybridWebViewKit/actions/workflows/ci.yml)
[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fluckyhong%2FHybridWebViewKit%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/luckyhong/HybridWebViewKit)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fluckyhong%2FHybridWebViewKit%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/luckyhong/HybridWebViewKit)
[![SwiftPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen.svg)](https://swift.org/package-manager/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/luckyhong/HybridWebViewKit)](https://github.com/luckyhong/HybridWebViewKit/releases)

[English](README.md) | **简体中文**

安全、可组合的 iOS `WKWebView` 容器：普通网页浏览、App 自有的本地文档，以及通过「有类型、按权限校验」的
JavaScript 桥与原生通信的可信 Hybrid 页面。

<p align="center">
  <img src=".github/assets/readme/hero-bridge.gif" width="300" alt="示例 App 中的 Hybrid 页面调用 ui.alert：App 弹出原生提示框，结果回到页面控制台，随后页面设置原生标题并添加两个导航栏按钮。">
</p>
<p align="center"><sub>Hybrid 页面请 App 弹出原生提示框并拿回结果，随后设置标题和导航栏按钮。</sub></p>

> **状态：0.x。** 组件已在线上 App 中使用，但 1.0 之前公开 API 仍可能调整，破坏性变更记录在
> [CHANGELOG](CHANGELOG.md)。

## 目录

- [为什么用 HybridWebViewKit](#为什么用-hybridwebviewkit)
- [看看效果](#看看效果)
- [环境要求](#环境要求)
- [安装](#安装)
- [快速开始](#快速开始)
- [会话模式](#会话模式)
- [JS 桥](#js-桥)
- [内置插件](#内置插件)
- [导航策略](#导航策略)
- [嵌入使用](#嵌入使用)
- [架构](#架构)
- [文档](#文档)
- [示例 App](#示例-app)
- [开发](#开发)
- [安全](#安全)
- [参与贡献](#参与贡献)
- [许可证](#许可证)

## 为什么用 HybridWebViewKit

很多 App 都有一个 `BaseWebViewController`：导航规则、登录 Cookie、JS 桥和界面全部揉在一个类里，所有页面拿到的
桥权限都一样大。HybridWebViewKit 把这些职责拆开，并让「信任」变成显式配置。

### 安全模型

页面能做什么由配置决定，从不默认放行。

- **三种显式模式。** `browser`（没有桥）、`localDocument`（App 自有 HTML，默认关闭页面脚本）、`hybrid`
  （只对可信 origin 开放桥）。会话的模式在创建时确定，之后不会被隐式升级。
- **默认安全。** 默认只允许 HTTPS；自定义 scheme 需白名单放行；`javascript:`、顶层 `data:`、游离的 `file:`
  一律拦截；桥调用按 **origin、frame、method** 三个维度鉴权，origin 取自 WebKit，绝不信任消息体自报。

### 桥的设计

原生能力只通过有类型的插件暴露，也只对你允许的页面开放。

- **健壮的桥。** 带版本的线协议、握手、消息大小与嵌套深度限制、限流、超时；页面切换时取消所有未完成调用。
  每个调用恰好应答一次，内部错误不向页面泄露细节。
- **照顾网页一侧。** TypeScript 类型声明覆盖每个内置方法和事件；浏览器 mock 在 App 之外应答调用，
  页面可以直接在桌面浏览器里开发和测试。

### 登录与会话

登录流程需要的能力都有，而且不破坏安全模型。

- **认证挑战与公钥固定。** 用自己的处理器应答 HTTP 认证和客户端证书挑战，并可固定服务器公钥；固定校验失败无法被推翻。
- **Cookie。** 读取、写入和删除会话数据存储中的 Cookie，并可把指定域名的 Cookie 与 App 的 `HTTPCookieStorage` 双向同步。
- **弹出窗口。** `window.open` 和 `target="_blank"` 可打开以 sheet 形式展示的子会话，适合把结果回传给打开方的登录窗口；
  弹出窗口始终没有桥，并遵循打开方的导航规则。
- **外部登录。** 用 `HybridWebExternalAuthenticator`（`HybridWebCapabilities`）把不允许在嵌入式 WebView 中登录的身份提供方
  页面（例如 Google）转交给系统的 `ASWebAuthenticationSession`。

### 界面

可以直接用现成的页面，也可以拆开组合。

- **可组合的 UI。** 可嵌入的 `HybridWebView`（铺满或自适应高度）、开箱即用的 `HybridWebViewController`，
  以及进度条、工具栏、导航项协调器、页面状态视图等可复用部件。
- **SwiftUI 容器。** `HybridWebContainer` 把宿主持有的会话显示在 SwiftUI 中，带标题、返回与关闭按钮；
  `HybridWebSessionObject` 与 `HybridWebSessionModel`（iOS 17）发布会话状态。

### 工程质量

小而严格、测试充分，可以长期放在你的 App 里。

- **只提供机制，不含业务。** 导航策略链、Header / Cookie Provider、弹窗、下载、路由钩子，登录、路由、支付等
  业务规则由宿主 App 接入。
- **现代 Swift。** Swift 6 语言模式 + 完整并发检查，无 `@unchecked Sendable`、无单例，**零三方依赖**
  （只用 Apple 系统框架）。
- **测试充分。** 450+ 个 XCTest 在 iOS 模拟器上无宿主运行，包含基于本地 HTTP 服务的真实 `WKWebView` 加载。
  JS SDK 有自己的测试，并与 Swift 测试共享同一份协议样例；插件可以借助 `HybridWebBridgeTesting` 在没有 web view 的情况下做单元测试，
  示例 App 就是这样测试自己的插件的。

## 看看效果

以下画面来自[示例 App](#示例-app)，每项功能都有对应的演示：

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/screen-catalog-dark.png">
    <img src=".github/assets/readme/screen-catalog-light.png" width="190" alt="示例 App 首页按主题列出演示：基础、JS 桥与插件等。">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/screen-bridge-dark.png">
    <img src=".github/assets/readme/screen-bridge-light.png" width="190" alt="JS 桥演示：页面控制台显示一次成功的 greeting.hello 调用和一次 invalid_params 错误。">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/screen-access-dark.png">
    <img src=".github/assets/readme/screen-access-light.png" width="190" alt="访问控制演示：被授权的调用成功，没有规则授权的调用以 not_authorized 失败。">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/screen-swiftui-dark.png">
    <img src=".github/assets/readme/screen-swiftui-light.png" width="190" alt="SwiftUI 容器演示：HybridWebContainer 显示页面标题和页面定义的两个导航栏按钮。">
  </picture>
</p>
<p align="center"><sub>演示目录 · 类型化调用与稳定错误码 · 访问规则 · SwiftUI 容器</sub></p>

## 环境要求

| | 最低版本 |
|---|---|
| iOS | 15.0 |
| Swift | 6.0（Swift 6 语言模式） |
| Xcode | 16.0 |

部分能力需要更高系统：独立的持久化数据存储需要 iOS 17，Safari Web Inspector 调试（`isInspectable`）需要 iOS 16.4。

## 安装

### Swift Package Manager

在 Xcode 中选择 **File › Add Package Dependencies…**，输入：

```
https://github.com/luckyhong/HybridWebViewKit.git
```

或在 `Package.swift` 中添加：

```swift
dependencies: [
    .package(url: "https://github.com/luckyhong/HybridWebViewKit.git", from: "0.3.3"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "HybridWebViewKit", package: "HybridWebViewKit"),
        // 可选的内置桥插件：
        .product(name: "HybridWebCapabilities", package: "HybridWebViewKit"),
        .product(name: "HybridWebDeviceCapabilities", package: "HybridWebViewKit"),
        // 可选的 SwiftUI 容器：
        .product(name: "HybridWebSwiftUI", package: "HybridWebViewKit"),
    ]),
    // 插件单元测试（只加到测试 target）：
    .testTarget(name: "MyAppTests", dependencies: [
        .product(name: "HybridWebBridgeTesting", package: "HybridWebViewKit"),
    ]),
]
```

| 产品 | 内容 |
|---|---|
| `HybridWebViewKit` | 核心模型、运行时与 UI（伞模块） |
| `HybridWebCapabilities` | 不需要隐私用途说明的内置桥插件 |
| `HybridWebDeviceCapabilities` | 相机、相册、定位插件（需要在 Info.plist 中声明用途说明） |
| `HybridWebSwiftUI` | 面向 SwiftUI 的 `HybridWebContainer` 与会话状态对象 |
| `HybridWebBridgeTesting` | `HybridWebBridgeTestHarness`：不启动 web view 即可为桥插件写单元测试；只加到测试 target，1.0 之前可能调整 |

## 快速开始

展示一个带进度条、工具栏和标题的网页：

```swift
import HybridWebViewKit

let configuration = HybridWebSessionConfiguration.browser(
    URL(string: "https://example.com/help")!,
    title: .fixedThenPage("帮助")
)
let controller = try HybridWebViewController(configuration: configuration)
controller.showsToolbar = true
navigationController?.pushViewController(controller, animated: true)
```

控制器在出栈前会先在网页历史中后退；加载失败时显示重试视图；离开容器时自动关闭会话。

用 Combine 观察状态：

```swift
session.statePublisher
    .map(\.title)
    .removeDuplicates()
    .sink { [weak self] title in self?.navigationItem.title = title }
    .store(in: &cancellables)
```

## 会话模式

一个 `HybridWebSession` 持有一个 `WKWebView`，模式在创建时确定：

| | Browser | Local document | Hybrid |
|---|---|---|---|
| 内容 | 任意网页 | App 自有 HTML | 可信 origin 的页面 |
| 桥 | 不存在 | 不存在 | 按 origin、frame、method 授权 |
| 页面脚本 | 开 | 默认关 | 开 |
| 外观 | 强制浅色 | 跟随宿主 | 强制浅色 |
| 默认标题 | 页面标题 | 隐藏 | 页面标题 |

```swift
// 不受你控制的远程网页
var browser = HybridWebSessionConfiguration.browser(url)
browser.navigation.allowedExternalSchemes = ["tel", "mailto"]
browser.userAgent = .appendingApplicationName("MyApp/2.0")

// 协议、富文本：带基于 nonce 的内容安全策略（CSP）
let document = HybridWebHTMLDocument(title: "用户协议", bodyHTML: termsHTML)
let local = HybridWebSessionConfiguration.localDocument(html: document.render())

// 需要调用原生能力的自有页面
let bridge = HybridWebBridgeConfiguration(accessRules: [
    HybridWebBridgeAccessRule(
        origin: .exact("https://m.example.com")!,
        methods: .namespaces(["app", "navigation", "share"])
    ),
])
let hybrid = HybridWebSessionConfiguration.hybrid(url, bridge: bridge)
```

预设的每个属性都可以单独调整；调用 `validated()` 可以提前发现不可能生效的组合。

## JS 桥

原生侧——一个有类型的插件：

```swift
@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    struct Request: Decodable { var name: String }
    struct Reply: Encodable { var text: String }

    let namespace = "greeting"
    let events = ["changed"]

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { (request: Request, _) in
                guard !request.name.isEmpty else {
                    throw HybridWebBridgeError(.invalidParams, message: "name is empty")
                }
                return Reply(text: "Hello, \(request.name)")
            },
        ]
    }
}

let session = try HybridWebSession(configuration: hybrid, plugins: [GreetingPlugin()])
let controller = HybridWebViewController(session: session)
```

页面侧——SDK 会在任何页面脚本执行前注入到可信文档：

```js
const info = await HybridWeb.ready();      // { version, methods, events }
const { text } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
const off = HybridWeb.on('greeting.changed', (data) => console.log(data));
```

失败的调用以 `HybridWebError` reject，`code` 稳定不变（`not_authorized`、`invalid_params`、`timeout` 等）。
在 App 之外 `HybridWeb.isAvailable` 为 `false`，所有调用以 `unsupported` reject，同一页面在普通浏览器中也能运行。

页面不需要安装任何东西：SDK 由 App 注入。开发时可以用 [`JavaScript/`](JavaScript) 里的两样东西：TypeScript 类型声明
（[`types/hybridweb.d.ts`](JavaScript/types/hybridweb.d.ts)，每个内置方法都有带类型的参数与结果），以及在没有 App 时应答调用的浏览器 mock
（[`mock/hybridweb-mock.js`](JavaScript/mock/hybridweb-mock.js)），示例见 [`Example/BrowserPreview`](Example/BrowserPreview)。
它们之后会以 `hybridweb-bridge` 发布到 npm；在那之前，可以从本仓库的克隆安装：

```bash
git clone https://github.com/luckyhong/HybridWebViewKit.git
npm install ./HybridWebViewKit/JavaScript
```

包的说明见 [JavaScript README](JavaScript/README.md)。

访问规则决定「哪些页面」可以调用「哪些方法」；「仅登录用户可用」这类业务规则，通过 `HybridWebBridgeAuthorizing` 接入。

JS 桥面向宿主自己的第一方页面。自 2025 年 11 月起，App 审核指南 4.7.2 规定：未经 Apple 事先许可，App 不得向第三方小程序或 HTML5 游戏扩展或暴露原生平台 API。第三方内容请用没有桥的浏览器模式展示。

## 内置插件

```swift
import HybridWebCapabilities
import HybridWebViewKit

let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore())
let session = try HybridWebSession(configuration: hybrid, plugins: plugins.all)
let controller = HybridWebViewController(session: session)
plugins.useSystemUI(in: controller) // plugins 需与会话同生命周期持有
```

| 命名空间 | 方法 / 事件 |
|---|---|
| `app` | `getInfo`；事件 `lifecycle`、`visibility`、`themeChanged`、`safeAreaChanged` |
| `navigation` | 标题、最多两个导航栏按钮、返回拦截、关闭 |
| `ui` | Toast、Loading、Alert、Confirm、ActionSheet |
| `share` | `open`（系统分享面板） |
| `clipboard` | `writeText`；`readText` 默认关闭 |
| `haptics` | `impact`、`selection`、`notification` |
| `network` | 网络状态与 `changed` 事件 |
| `storage` | 按 origin 隔离、带配额的键值存储 |
| `router` | `open` 交给宿主路由，`openExternal` 打开白名单 scheme |
| `media` | `pickImages`（按体积预算缩放后的 JPEG data URL） |
| `file` | `download` 并用 Quick Look 预览 |
| `scanner` | `scan`，扫码器可替换 |
| `camera`、`album`、`location` | 位于 `HybridWebDeviceCapabilities`，调用前先检查用途说明与权限 |

所有宿主服务（`HybridWebInterfacePresenting`、`HybridWebSharing`、`HybridWebImagePicking` 等）都是带 UIKit 默认实现的协议，
可以替换成 App 自己的组件。

## 导航策略

每次导航都经过固定顺序的策略链：先是内置安全规则，然后按顺序执行宿主策略，最后是可选的、带超时的异步策略。

```swift
var configuration = HybridWebSessionConfiguration.browser(url)
configuration.navigation.hostPolicies = [
    HybridWebNavigationPolicyClosure { request in
        guard let url = request.url, url.host == "pay.example.com" else { return nil } // nil 表示不表态
        return .route(url) // 交给 session.routeHandler 处理
    },
]
```

决策包括 `allow`、`cancel`、`openExternally(URL)`、`route(URL)`、`download`、`replace(URLRequest)`。
宿主策略无法重新放行被内置规则拦截的请求。

## 嵌入使用

`HybridWebView` 可以放进任意视图层级，例如夹在原生视图之间或放进 cell：

```swift
let webView = HybridWebView(session: session, layoutMode: .selfSizing(.resizeObserver))
stackView.addArrangedSubview(webView)
session.load()
```

自适应高度的视图会上报内容高度（内容变矮时同样上报）；`unloadContent()` / `restoreContentIfNeeded()`
可以为离屏页面释放内存。

### SwiftUI

添加 `HybridWebSwiftUI` 产品。容器显示由你创建并持有的会话，状态对象负责让会话保持存活并发布其状态：

```swift
import HybridWebSwiftUI
import HybridWebViewKit
import SwiftUI

struct HelpScreen: View {
    @StateObject private var sessionObject: HybridWebSessionObject

    init(session: HybridWebSession) {
        _sessionObject = StateObject(wrappedValue: HybridWebSessionObject(session: session))
    }

    var body: some View {
        HybridWebContainer(session: sessionObject.session)
            .onCloseRequest { /* 页面请求关闭 */ }
    }
}
```

iOS 17 上可用 `HybridWebSessionModel`（基于 Observation），务必只创建一次，写法见文档中的 SwiftUI 文章。

## 架构

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/architecture-modules-dark.svg">
    <img src=".github/assets/readme/architecture-modules-light.svg" width="830" alt="模块依赖图：最底层是 HybridWebCore，其上是 HybridWebRuntime，再上是 HybridWebUI，顶层是伞模块 HybridWebViewKit 以及可选的 HybridWebSwiftUI、HybridWebCapabilities、HybridWebDeviceCapabilities；只用于测试 target 的 HybridWebBridgeTesting 依赖 Runtime。">
  </picture>
</p>

| 模块 | 职责 |
|---|---|
| `HybridWebCore` | 纯模型：配置、origin、导航策略链、桥线协议、JSON 值、错误、诊断。不依赖 UIKit / WebKit。 |
| `HybridWebRuntime` | `HybridWebSession`、WebKit 代理、桥内核与传输层、虚拟主机、下载、崩溃恢复。 |
| `HybridWebUI` | `HybridWebView`、`HybridWebViewController`、可复用 UI 部件、弹窗、文件预览。 |
| `HybridWebCapabilities` | 内置桥插件及其可替换的宿主服务。 |
| `HybridWebDeviceCapabilities` | 需要隐私用途说明的插件。 |
| `HybridWebSwiftUI` | `HybridWebContainer` 与会话状态对象；为 SwiftUI 包装 `HybridWebViewController`。 |
| `HybridWebBridgeTesting` | `HybridWebBridgeTestHarness`：用真实消息驱动桥、不需要 web view，用于插件单元测试。 |

分层由 target 依赖在编译期约束；编译器管不到的部分由 [`scripts/check_package.py`](scripts/check_package.py) 检查。

页面发起的每个调用，在到达你的插件之前，都按以下顺序经过同样的检查：

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/bridge-call-dark.svg">
    <img src=".github/assets/readme/bridge-call-light.svg" width="830" alt="一次桥调用的时序：页面发送消息，WebKit 附上发起调用的 frame 及其 origin；桥内核依次检查大小与嵌套深度、该 origin、frame 与方法的访问规则、握手、限流、方法是否已注册、宿主授权，然后调用插件，并且只应答页面一次。">
  </picture>
</p>

被拒绝的调用以检查项旁标出的错误码失败（`payload_too_large`、`not_authorized`、`handshake_required`、`rate_limited`、
`method_not_found`、`rejected_by_host`）。访问规则先于方法查找，所以无权调用某个方法的页面也无法得知这个方法是否存在。
每个调用恰好应答一次：插件的结果、插件的错误、`timeout`，或在页面切换时以 `cancelled` 结束。

## 文档

DocC 文档位于 [`Sources/HybridWebViewKit/HybridWebViewKit.docc`](Sources/HybridWebViewKit/HybridWebViewKit.docc)（英文），
包含入门、会话模式、安全模型、SwiftUI、编写插件、JS SDK、从自定义 `WKWebView` 控制器迁移等文章。本地构建：

```bash
xcodebuild docbuild -scheme HybridWebViewKit-Package \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/docs
```

JS SDK 另有 [README](JavaScript/README.md)。

## 示例 App

[`Example/`](Example) 是一个 UIKit 示例 App，每项功能都有可交互的演示页，按主题分组：浏览器模式、自适应高度的本地文档与
SwiftUI 容器；类型化的 JS 桥调用与事件、标准插件与设备插件、访问规则与限流；导航策略、弹出窗口、外部登录、HTTP 认证与公钥固定；
下载、Cookie 同步与加载错误；以及事件流。所有演示都使用内置页面或 App 内的小型 HTTP 服务器，离线即可运行；只有少数可选步骤需要联网。
工程还包含演示用自定义插件的单元测试，以及在桌面浏览器中预览其 JS 桥页面的示例。

```bash
open Example/HybridWebDemo.xcodeproj
```

想直接打开某个演示，把它的 ID 作为启动参数传入，例如
`xcrun simctl launch booted com.example.HybridWebDemo -DemoID bridge-basics`。
[`Example/README.md`](Example/README.md) 列出了每个演示及其 ID，并说明如何新增演示。

## 开发

```bash
scripts/test.sh                    # 在已安装的最低 iOS 版本模拟器上跑 XCTest，然后跑 JS SDK 测试
scripts/test.sh --all-os           # 在每个已安装的 iOS 版本上各跑一遍
python3 scripts/check_package.py   # import 白名单、分层、并发与 JS 产物一致性检查
swiftlint lint --strict            # 代码风格
node JavaScript/scripts/build.mjs  # 修改 JavaScript/src 后重新生成内置 SDK
```

运行时测试会在 `127.0.0.1` 启动本地 HTTP 服务（见 `Tests/HybridWebTestSupport`）。

## 安全

威胁模型、宿主 App 的职责以及私下报告漏洞的方式见 [SECURITY.md](SECURITY.md)。请不要通过公开 issue 报告安全问题。

## 参与贡献

欢迎提交 issue 和 PR，开始前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)，并遵守 [行为准则](CODE_OF_CONDUCT.md)。

## 许可证

HybridWebViewKit 基于 MIT 许可证发布，详见 [LICENSE](LICENSE)。
