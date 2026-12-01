MusicOrganizer v0.3.23 分发包（本地直发，非官方发布页）
====================================================

构建时间：2026-12-01
版本：0.3.23（build 239，版本戳 0.3.23-AC4WCB）
说明：本目录用于直接发给他人使用，官方发布以 Gitee / GitHub Releases 为准。

文件
----
MusicOrganizer-0.3.23-windows-x64.zip          Windows 桌面版（解压后运行 musicorganizer.exe）
MusicOrganizer-0.3.23-android-arm64-v8a.apk    安卓 64 位（绝大多数现代手机）
MusicOrganizer-0.3.23-android-x86_64.apk       安卓 x86_64（少数 Intel 平板 / 模拟器）
MusicOrganizer-0.3.23-android-armeabi-v7a.apk  安卓 32 位（老旧设备）
SHA256SUMS.txt                                 以上文件的 SHA-256 校验和

安装 / 使用
----------
Windows：解压 zip，双击 musicorganizer.exe。首次运行若被 SmartScreen 拦，
  点「更多信息 → 仍要运行」即可（安装包未向微软付费签名，属正常提示）。
  之后可在「音乐库左上角齿轮 → 关于 → 版本与更新 → 检查更新」里直接下载更新。

Android：允许「未知来源」后安装对应 ABI 的 APK。
  - 不确定机型就装 android-arm64-v8a（主流）；很老的 32 位机装 armeabi-v7a；
    x86_64 仅用于 Intel 芯片平板或安卓模拟器。
  - 本包为 release 构建，使用与官方发布一致的正式签名，可直接覆盖升级。

本版变化
--------
桌面端两处：
1. 点列表最后一行下方的空白处即可取消选择（左右页面边距同样生效）；
   只认左键，右键仍留给上下文菜单。
2. 双击图标不再开出第二个窗口：已有窗口时再启动只会把它提到前台，
   不会闪出一个新窗口再消失。

顺带修好：按 Esc 或点底部「关闭」退出多选后，界面上不再残留一行蓝色高亮。

本版只影响 Windows 端，手机端界面与操作不变。

校验（可选）
----------
sha256sum -c SHA256SUMS.txt

升级说明
--------
自 v0.2.3 起统一使用同一把正式签名，之后所有版本都能直接覆盖安装，
不再需要先卸载旧版。若从 v0.2.2 及更早版本（debug 签名）升级，需先卸载一次。
