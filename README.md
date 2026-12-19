# 停车大师 · Parking Simulator iOS

原生俯视停车练习游戏，支持 iOS / iPadOS 26 及以上版本。SwiftUI 负责界面，Canvas 绘制场景，Swift 6 核心引擎以每秒 60 步运行。驾驶、编辑和成绩保存均可离线使用。

## 玩法

- 在首页点当前车型进入车库。11 款小车和 5 款大型车分别对应 12 关和 10 关常规挑战。首页进度按当前车型统计，示例关卡单独列出。
- 油门前进，另一侧踏板先刹车，停稳后继续按住可倒车。支持方向盘和按键转向、全景和跟随视角、近景、夜间模式、侧后视镜和倒车影像。
- 常规关卡按碰撞次数、换向次数依次比较成绩。无碰撞且换向次数不超过关卡目标可得三星。随机挑战每张地图只计一次通关。科目二限小车，单独记录考试成绩。
- 长按内置关卡或示例可复制到编辑器。手机编辑时需要横屏。编辑器支持拖动、旋转、缩放、吸附、撤销、草稿恢复及试玩，试玩不会写入成绩。
- 在自定义关卡页可导入或分享与[网页版](https://parking.989842.xyz/)兼容的 JSON。文件上限 1 MiB，每关最多 300 个道具。重新导入同一 ID 会更新已有关卡。

## 开发与验证

用 Xcode 26 或更新版本打开 `ParkingSimulator.xcodeproj`，选择 `ParkingSimulator` scheme 和 iOS 26+ 模拟器。项目使用文件系统同步组，`App/`、`Core/`、`Resources/` 中的文件自动纳入应用目标。无需安装第三方依赖。

| 路径 | 主要职责 |
| --- | --- |
| App/Game | 游戏循环、触控、HUD、俯视和倒车视图 |
| App/Editor | 关卡编辑器与草稿生命周期 |
| Core | 车辆运动、碰撞、传感器、评分、关卡生成与校验、考试、存储 |
| Resources/Levels | 小车、大型车及示例关卡 |
| core-tests | Swift 6 断言测试和驾驶回放基准 |

在仓库根目录运行以下命令。核心测试可在 macOS 或 Linux 上使用 Swift 6 运行，默认从 PATH 查找 swiftc，也可设置 SWIFTC。模拟器检查需要 Mac 和 iOS 26+ 模拟器运行时。

```sh
sh core-tests/run.sh
sh core-tests/benchmark.sh
# 可选，用同一份回放比较另一个工作树中的 Core
sh core-tests/benchmark.sh ../baseline/Core
bash tools/smoke-ios.sh
```

回放对每个车型组的全部常规关卡分别执行静止和驾驶输入，每关 360 步，预热一轮后取五轮中位数。结果为每步微秒数，不含关卡加载、场景绘制或音频。比较时请同时查看末态校验值。

## 构建与安装

- [验证工作流](.github/workflows/verify.yml)在手动触发或面向 main 的拉取请求中检查引擎、Release 构建和模拟器启动，保存测试 IPA 和首页截图。验证任务只有仓库读取权限。
- [发布工作流](.github/workflows/ios.yml)在推送到 main（仅文档变更除外）或手动触发时更新滚动预发布。可下载[当前发布版 IPA](https://github.com/jianhuagao/parking-simulator-ios/releases/download/ios-latest/ParkingSimulator-unsigned.ipa)。分支测试包与此链接独立。
- IPA 使用临时签名，真机安装前需用自己的证书重签。详见 [Mac 构建说明](MAC-COMPILE.md)和[真机验收清单](DELIVERY.md)。

## 本地数据

设置和成绩保存在 UserDefaults。自定义关卡保存在 Documents/custom-levels.json，草稿保存在 Documents/editor-drafts.json。两份文件独立原子写入。读取失败时保留原文件，写入失败时不提交对应的内存变更。卸载前请导出需要保留的关卡。
