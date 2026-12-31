# TalonShot — iOS 全能长截图与隐私美化工具

100% 原生 SwiftUI + Vision + CoreImage + ReplayKit + PhotoKit 打造的离线 iOS 截图工具（零第三方依赖、不上传云端）。

## 核心功能

1. **四合一长截图引擎**
   - **相册多图智能无缝拼接**：自动检测重叠区域（8 桶特征粗搜 + 全像素细精调），自动识别并裁切中间重复的状态栏/导航栏与底部栏，支持竖向/横向拼接、直接拼合、1px 拼接缝手动微调、拼完一键清理相册碎片原图。
   - **控制中心实时滚动录屏（ReplayKit Broadcast Upload Extension）**：通过低内存 `SampleHandler` 自动跳过静止帧并将滚动帧写入 App Group，切回 App 一键无缝拼成长图。
   - **系统录屏视频抽帧长图**：直接导入系统相册录屏视频，自动抽帧去重生成长图。
   - **整页网页长截图**：内置 `WKWebView` 浏览器，一键导出高清整页长图。

2. **端侧 AI 隐私打码（Apple Vision）**
   - 本地自动识别手机号、银行卡/证件号、金额数字、邮箱地址、微信号/账号与人脸。
   - 支持高斯模糊 / 马赛克 / 纯色遮挡，可按分类一键开关，也可在预览图上直接点击任意检测框切换。

3. **专业标注与防盗水印**
   - 聚光灯（Spotlight）、圆形局部放大镜（Loupe）、步骤序号（①②③）、箭头、矩形/椭圆框、荧光笔、自由涂抹马赛克、胶囊文字标注。
   - 支持全屏斜向防盗平铺水印与右下角标水印。

4. **颜值套壳美化 & 多图拼版**
   - iPhone 钛金属 / 午夜黑外框（含灵动岛）、圆角阴影、多款渐变及主色毛玻璃背景。
   - 一键适配小红书 3:4、朋友圈 1:1、16:9、9:16、自适应比例，支持 2–4 张截图社媒拼版。

5. **智能截图库 & 端侧 OCR 识字**
   - 自动聚合并发现 45 秒内的「连续截图组」方便一键拼长图。
   - 任意截图一键端侧 Vision OCR 提取全部中英文文字，支持搜索、单行点击复制和全文复制。

## 构建与测试

```bash
python3 generate_project.py
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project TalonShot.xcodeproj -scheme TalonShot -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```
