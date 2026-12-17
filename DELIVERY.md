# 本期交付说明


## 本期范围

- [x] 骨架 + 核心引擎移植 + 测试平移（Linux 可验证逻辑）
- [x] 游戏场景渲染 + HUD + 横竖屏 + 震动 + 音效，内置关卡可玩
- [x] 车库选车、关卡选择、成绩存储、结算/暂停
- [x] 自定义关卡（列表/导入导出/试玩，JSON 与网页版同格式）
- [x] 图标、启动屏、设置页
- 关卡编辑器（第二期）：主菜单/自定义页新建、编辑已有自定义关卡，
  内置/示例关卡长按"复制为自定义并编辑"；同一 Canvas 渲染管线
  （网格/边界墙/起点箭头/目标标签/选中框+旋转手柄），双指缩放平移、
  单指拖拽、旋转手柄（0.25 m 网格吸附、5° 角度吸附，均可关）；
  14 种工具（选择/平移/起点/车位/9 道具/橡皮擦，道具工具连点连放），
  属性面板数值+滑杆调坐标/角度/尺寸/颜色/朝向，复制/删除；
  关卡属性（名称/描述/par/地图宽高/底色），实时校验列表
  （硬错误阻止试玩、保存需确认）；撤销/重做 100 步（拖拽合并一步）、
  清空确认、草稿 350 ms 防抖自动保存与恢复横幅/丢弃；
  一键试玩（所选车型、返回编辑、不写成绩），保存进自定义列表，
  导出 JSON 与网页版互通。编辑器状态逻辑在 Core/Editor.swift
  （纯逻辑可测），界面 App/Editor/EditorView.swift。

## 素材与工程

- 10 张车型贴图：网页版 `assets/cars/*.webp` 转 PNG（保留透明通道、原尺寸
  512 宽），进 `App/Assets.xcassets/car-<车型>.imageset`。
- AppIcon：1024 单尺寸，深色沥青底 + 白色车位线 + 琥珀色俯视小车纯色剪影，
  无渐变、无透明通道。
- 工程：手写 `project.pbxproj`（文件系统同步组 App/Core/Resources，
  单 target，iOS 26.0，Swift 6，Bundle ID `app.parking.simulator.ios`，
  四方向旋转，开发语言 zh-Hans），共享 scheme `ParkingSimulator`。
- CI：`.github/workflows/ios.yml` 仅手动触发，构建未签名 IPA 并发布到
  滚动预发布 `ios-latest`；本期未跑 Actions，靠 Mac 本地编译。

## 测试结果


- core-tests：3044 项断言全过（第二期新增编辑器 41 项：增删改/撤销重做/手势合并/校验联动/草稿与导出往返/内置关卡复制）（swiftc 6.4.3 -swift-version 6，含 -warnings-as-errors）；Swift↔网页 JSON 双向互通验证通过；14 关×10 车型步进无异常
- Mac 本地编译：未进行（等用户提供 Mac）；SwiftUI 代码仅 swiftc -parse 全过 + AppState/GameSession 对真实 Core typecheck 通过，未经 Xcode 编译
- 真机验证（手感/震动/横竖屏/导入导出）：未进行，待 Mac 编译出 IPA 后侧载验证

## 已知未验证项

- 手写 pbxproj 未经 Xcode 打开验证（同步组、生成式 Info.plist 与
  `ParkingSimulator-Info.plist` 的合并、四方向旋转键）。
- 同步组下 `Resources/Levels/*.json` 在 bundle 内的目录层级未实测；
  代码应以不依赖子目录的方式查找关卡 JSON。
- AppIcon 单尺寸在 iOS 26 桌面/设置等场景的实际观感待真机确认。

## 下一期

- Mac 编译出 IPA 后真机调编辑器手感（拖拽/捏合/旋转手柄命中、
  横竖屏工具栏与属性面板布局）；校验错误文案目前为 Core 英文原文，
  双语化时需映射到 String Catalog。
