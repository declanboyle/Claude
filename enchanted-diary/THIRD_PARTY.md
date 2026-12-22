# Third-party material

## Handwriting

The four hands in `DiaryCore/Sources/DiaryCore/Resources/Hands` are modified versions of single-stroke
SVG fonts from the [EMS collection](https://gitlab.com/oskay/svg-fonts) (SVG conversion by Windell H. Oskay,
created by Sheldon B. Michaels), smoothed, resampled and converted by `tools/build_hands.py`.

| In the app | Source | Derived from | Designer |
| --- | --- | --- | --- |
| Correspondent | EMS Allure | Allura | Rob Leuschke, TypeSETit |
| Copperplate | EMS Invite | Tangerine | Toshi Omagari |
| Chancery | EMS Felix | Felipa | Fontstage |
| Scholar | EMS Neato | Bad Script | Roman Shchyukin, Gaslight |

They are licensed under the [SIL Open Font License 1.1](https://openfontlicense.org), and the converted files
remain under that licence.

## Server packages

`@anthropic-ai/sdk` (MIT) and `zod` (MIT). `typescript` and `@types/node` are used only to build.

The iPad app uses no third-party code.
