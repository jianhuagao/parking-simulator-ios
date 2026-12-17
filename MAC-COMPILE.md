# Mac 首次编译清单（2026-12-17 晚）

目标：Mac 本地编译出未签名 IPA，用户自己重签侧载；顺便把代码一次推到私有仓库
`jianhuagao/parking-simulator-ios`（main 已有初始提交 `68abcaa`，只有 README）。
不跑 GitHub Actions。

## 0. 前提

- Xcode 需支持 iOS 26 SDK（工程部署目标 26.0、Swift 6、Bundle ID
  `app.parking.simulator.ios`、scheme `ParkingSimulator`）。
- 先确认版本：`xcodebuild -version`、`xcrun --sdk iphoneos --show-sdk-version`。

## 1. 代码到 Mac

本地仓库 `~/workspace/parking-simulator-ios/repo`（65 文件、约 5.2 MB，
含 11 个 PNG 二进制）。传输方式按用户晚上给的 Mac 接入方式定
（SSH / 共享文件夹 / 直接在 Mac 上 clone 后覆盖均可）。

## 2. 编译未签名 IPA

```sh
cd parking-simulator-ios
xcodebuild -project ParkingSimulator.xcodeproj -scheme ParkingSimulator \
  -configuration Release -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  build
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/ParkingSimulator.app Payload/
zip -r ParkingSimulator-unsigned.ipa Payload
```

产物 `ParkingSimulator-unsigned.ipa` 交用户重签侧载。

## 3. 首次编译最可能卡的点（按优先级排查）

1. 手写 `project.pbxproj`：文件系统同步组（App/Core/Resources）、生成式
   Info.plist 与 `ParkingSimulator-Info.plist` 合并、四方向旋转键——
   Xcode 打不开工程或文件没进 target 先查这里。
2. `App/Theme.swift` 的 `glassEffect` 写法（Liquid Glass，iOS 26 API）。
3. `App/Editor/EditorView.swift` 的 `MagnifyGesture` 锚点字段
   （`startAnchor` 等，skills 未覆盖，需编译确认）。
4. TimelineView 驱动 tick、Canvas 文本缩放、AVAudioEngine 回调的
   Swift 6 严格并发报错。
5. `Resources/Levels/*.json` 在 bundle 内的目录层级（加载代码已兼容
   根目录与 `Levels/` 子目录两种，仍需实测关卡能读出来）。
6. ColorPicker / Form / fullScreenCover 试玩返回的呈现问题（编译过、
   真机才暴露）。

SwiftUI 代码此前仅 `swiftc -parse` 全过 + AppState/GameSession 对真实
Core typecheck 通过，未经 Xcode 编译；核心逻辑 core-tests 3044 项断言
已在 Linux 全过，编译报错应集中在 App 层。

## 4. 推到 GitHub（一次批量）

```sh
git init -b main   # 若 Mac 上是全新目录
git remote add origin https://github.com/jianhuagao/parking-simulator-ios.git
git fetch origin
git reset --soft origin/main   # 保留远端初始提交历史，本地文件进暂存区
git add -A
git commit -m "Native Swift parking trainer with level editor (iOS 26+)"
git push origin main
```

注意：远端 README 会被本地 README 覆盖，属预期。推送前确认 `.gitignore`
已排除 `build/`、`Payload/`、`*.ipa`。

## 5. 真机验证顺序（侧载后）

1. 能打开、主菜单/车库/关卡列表正常，14 关缩略图与星级显示。
2. 任一关驾驶：方向盘拖拽 + 左右按键、油门/刹车/倒挡、横竖屏切换不重置。
3. 碰撞震动四档、传感器 tick、通关震动；音效。
4. 编辑器：放置/拖拽/捏合缩放/旋转手柄、吸附、撤销重做、试玩返回、
   草稿恢复、导出 JSON 再导入网页版互通。
5. 图标桌面观感。

已知待办：校验错误文案是 Core 英文原文，双语化时映射到 String Catalog。
