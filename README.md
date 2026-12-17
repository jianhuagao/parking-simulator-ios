# Parking Simulator iOS（停车模拟器）

俯视停车练习游戏的纯原生 Swift 版：SwiftUI 外壳 + Canvas 渲染 + 固定步长
（60Hz）游戏循环，核心引擎为无 UI 依赖的纯逻辑 Swift 代码。最低 iOS 26，
支持 iPhone + iPad、横屏 + 竖屏，界面中文（文案走 String Catalog 预留双语）。

与网页版（parking-simulator，试玩 https://parking.989842.xyz/ ）的关系：
原生版界面按游戏重做、不照搬网页布局，但玩法、车型参数、碰撞轮廓、评分与
关卡数据与网页版保持一致；10 张车型俯视贴图由网页版 WebP 转 PNG 打包进
Asset Catalog。**关卡 JSON 与网页版同格式、导入导出互通**：内置关卡以
JSON 资源打包，自定义关卡同格式存本地，可通过文件选择器/分享面板与网页版
互相导入导出。

## 结构

```
ParkingSimulator.xcodeproj/   手写工程（文件系统同步组，objectVersion 77）
ParkingSimulator-Info.plist   仅文档类型声明（public.json 关卡导入）；
                              其余 Info.plist 由构建设置生成
App/                          SwiftUI 界面层（菜单/车库/关卡选择/HUD/结算）
  Editor/EditorView.swift     原生关卡编辑器（工具栏/属性面板/校验/试玩）
  Assets.xcassets/            10 张车型贴图（car-<车型>）、AppIcon、AccentColor
  Localizable.xcstrings       String Catalog（开发语言 zh-Hans）
Core/                         纯逻辑引擎：运动学、轮廓碰撞、传感器、通关判定、
                              评分、关卡模型与校验、编辑器状态（无 UI 依赖）
Resources/Levels/*.json       内置关卡（与网页版同格式，JSON 数据驱动）
.github/workflows/ios.yml     未签名 IPA 构建（仅手动触发，见下）
```

工程用文件系统同步组（`PBXFileSystemSynchronizedRootGroup`）引用 `App/`、
`Core/`、`Resources/` 三个目录：往目录里加/删文件即自动进出 target，
不用改 `project.pbxproj`。单 App target，Bundle ID
`app.parking.simulator.ios`，Swift 6（严格并发 complete），部署目标
iOS 26.0，四方向旋转。

`Core/` 同时被独立的 core-tests（Swift Package，Linux 上 `swift test`）
编译验证逻辑与网页版等价；Xcode 工程里它直接编进 App target，不引入
Package 依赖，两处不会重复冲突——注意不要把 core-tests 的 Package 再
加进 Xcode 工程。

关卡 JSON 查找请用 `Bundle.main.urls(forResourcesWithExtension: "json",
subdirectory: nil)` 之类不依赖子目录的写法：同步组资源在 bundle 内的
目录层级未经 Xcode 实测确认（可能拍平到 bundle 根目录）。

## 构建

本地（Mac，Xcode 26+）：打开 `ParkingSimulator.xcodeproj`，选
ParkingSimulator scheme 直接运行；或命令行打未签名 IPA：

```sh
xcodebuild build -project ParkingSimulator.xcodeproj \
  -scheme ParkingSimulator -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/ParkingSimulator.app Payload/
codesign --force --sign - Payload/ParkingSimulator.app
zip -qry ParkingSimulator-unsigned.ipa Payload
```

未签名 IPA 用自己的 Apple ID / 证书重签后侧载安装。

GitHub Actions：`.github/workflows/ios.yml` **仅 `workflow_dispatch`
手动触发**（Actions 额度原因，绝不自动跑）。手动运行后在 macos-26 上
构建未签名 IPA，并发布到滚动预发布 `ios-latest`，固定下载地址：
https://github.com/jianhuagao/parking-simulator-ios/releases/download/ios-latest/ParkingSimulator-unsigned.ipa

## 数据

成绩、自定义关卡、所选车型存本地（UserDefaults + 文件），不联网。
自定义关卡 JSON 与网页版互通，格式以网页版为准。

## 关卡编辑器

主菜单或自定义关卡页进入：新建、编辑已有自定义关卡，或在闯关页长按
内置/示例关卡"复制为自定义并编辑"。画布与游戏同一渲染管线，支持
双指缩放平移、单指拖拽、旋转手柄、0.25 m/5° 吸附；14 种工具、
属性面板、实时校验（错误阻止试玩、保存需确认）、100 步撤销/重做、
草稿自动保存恢复、一键试玩返回继续编辑、导出 JSON 分享。
