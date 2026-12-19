# 在 Mac 上构建

需要 Xcode 26+，iOS 26+ SDK。应用标识为 `app.parking.simulator.ios`。在本地仓库根目录执行以下命令检查环境并运行核心测试。

```sh
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
swift --version
sh core-tests/run.sh
```

## 模拟器

在 Xcode 中打开 `ParkingSimulator.xcodeproj`，选择 ParkingSimulator 和已安装的 iOS 26+ 模拟器后运行。也可以执行以下脚本，它会创建临时 iPhone 模拟器、安装 Debug 构建、启动应用、截取首页并清理本次创建的设备。截图保存在 `build/home.png`。

```sh
bash tools/smoke-ios.sh
```

## 真机 IPA

以下命令使用独立临时目录打包，避免混入上一次构建的文件。生成的 IPA 位于仓库根目录，仅带占位签名。请通过自己的签名工具重签后安装。

```sh
(
  set -eu
  xcodebuild build -project ParkingSimulator.xcodeproj \
    -scheme ParkingSimulator -configuration Release -sdk iphoneos \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  stage=$(mktemp -d)
  trap 'rm -rf "$stage"' EXIT
  mkdir "$stage/Payload"
  cp -R build/Build/Products/Release-iphoneos/ParkingSimulator.app "$stage/Payload/"
  codesign --force --sign - "$stage/Payload/ParkingSimulator.app"
  (cd "$stage" && zip -qry ParkingSimulator-unsigned.ipa Payload)
  mv "$stage/ParkingSimulator-unsigned.ipa" .
)
```

如果缺少地图，检查应用包根目录或 Levels 子目录中的 builtin.json、large.json 和 samples.json。若无法连接真机，先用模拟器验证界面，再按[验收清单](DELIVERY.md)检查触控和音频。
