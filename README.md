# League Director (Zig + dvui)

《英雄联盟》回放导演工具（League Director）的 Zig + dvui 原生重写版本。用于在《英雄联盟》回放或观战过程中控制回放镜头、渲染设置、可见性与粒子效果，编辑和播放相机关键帧序列，以及录制回放视频。程序使用 SDL2 作为窗口与图形后端，直接通过《英雄联盟》客户端提供的本地回放 API（`https://127.0.0.1:2999/replay/*`）工作。

界面语言与文案由 `resources/lang/zh.json` 和 `resources/lang/en.json` 配置文件提供，可在程序内切换中英文。

![League Director](docs/screenshot.png)

## 许可与致谢

- 本项目遵循 Apache License 2.0，见 [LICENSE](LICENSE)。
- 原版 League Director 由 Riot Games 开发，版权归 Riot Games 所有；本项目的界面布局、动作命名与部分资源来自 [Riot Games League Director](https://github.com/riotgames/leaguedirector) 及其中文汉化仓库 [oarinv/LeagueDirector-SimplifiedChinese](https://github.com/oarinv/LeagueDirector-SimplifiedChinese)。使用时请保留原作者的版权信息与 LICENSE。
- 内嵌中文字体为 Noto Sans SC 子集，遵循 SIL Open Font License 1.1，见 `resources/fonts/OFL.txt`（`src/assets/OFL.txt`）。
- GUI 框架：[dvui](https://github.com/david-vanderson/dvui)（MIT License）。
- 天空盒资源与图标等来自原版 League Director 项目，相关版权归 Riot Games 所有，见 `resources/skyboxes/LICENSE`。
