# League Director (Zig + dvui)

A native Zig + dvui rewrite of League Director for League of Legends. It controls the replay camera, rendering settings, visibility, particle effects, camera keyframe sequences, and replay video recording. The application uses SDL2 as its window and graphics backend and works directly with the local replay API exposed by the League of Legends client (`https://127.0.0.1:2999/replay/*`).

## Supported Languages

The UI text is loaded from JSON files in `resources/lang/`. Switch languages from the top bar or the connect screen; the selected language is saved in the user config. Language font subsets are included in `resources/fonts/`, and the combined CJK font is embedded in the executable, so no font installation is required.

- Simplified Chinese: `resources/lang/zh.json`
- English: `resources/lang/en.json`
- Korean: `resources/lang/ko.json`
- Japanese: `resources/lang/ja.json`
- Traditional Chinese: `resources/lang/zh-Hant.json`

![Supported Languages](docs/languages.png)

![League Director](docs/screenshot.png)

## Packaging (Windows)

Run the packaging script to build the ReleaseSafe binary and create the distribution folder and zip package:

```powershell
.\package.ps1
```

The script embeds the application icon into `league-director.exe` and writes the output to `dist\LeagueDirector-Windows-x64` and `dist\LeagueDirector-Windows-x64.zip`.

## License & Acknowledgements

- This project is licensed under the Apache License 2.0. See [LICENSE](LICENSE).
- The original League Director was developed by Riot Games and is copyright Riot Games. The UI layout, action naming, and some assets in this project are based on [Riot Games League Director](https://github.com/riotgames/leaguedirector) and the Simplified Chinese repository [oarinv/LeagueDirector-SimplifiedChinese](https://github.com/oarinv/LeagueDirector-SimplifiedChinese). Please retain the original copyright notices and LICENSE when using this project.
- The embedded CJK font is a subset of Noto Sans CJK and is licensed under the SIL Open Font License 1.1. See `resources/fonts/OFL.txt` (`src/assets/OFL.txt`).
- GUI framework: [dvui](https://github.com/david-vanderson/dvui) (MIT License).
- Skybox assets, icons, and other original material come from the original League Director project; their copyright belongs to Riot Games. See `resources/skyboxes/LICENSE`.
