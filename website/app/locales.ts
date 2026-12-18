export const languages = {
  en: "English",
  "zh-CN": "简体中文",
  "zh-TW": "繁體中文",
  ja: "日本語",
};

export type Locale = keyof typeof languages;
export type Copy = typeof translations[Locale];
export const route = (locale: string) => locale === "en" ? "/" : "/" + locale;
export const dashboardRoute = (locale: string) => (locale === "en" ? "" : "/" + locale) + "/dashboard";
/** `[]`, `["ja"]`, `["dashboard"]` or `["ja", "dashboard"]` → locale and page. */
export function parsePath(path: string[] = []) {
  const dashboard = path.at(-1) === "dashboard";
  const language = (dashboard ? path.slice(0, -1) : path)[0];
  const locale = Object.hasOwn(languages, language) ? language as Locale : "en";
  return { locale, dashboard };
}
export const repositoryUrl = "https://github.com/rxtech-lab/VibeHardware";

export const translations = {
  en: {
    download: "Download for macOS",
    language: "Language", upload: "Import USDZ", edit: "Customize", film: "Watch demo",
    demoTitle: "Building a focus timer", close: "Close", top: "Back to top",
    scroll: "Scroll to explore", layers: "Hardware layers", choose: "Select a part to customize",
    editor: "Customize Voice Pad", rendered: "Rendered with", view: "View on GitHub",
    steps: [
      {
        name: "Assembly", title: ["Hardware,", "in motion", "."],
        text: "Design hardware with AI on your Mac. Try it on your desk in augmented reality with your iPhone.",
      },
      {
        name: "Faceplate", title: ["Make it", "yours", "."],
        text: "Pick a key, change an LED, or switch the display from a glowing waveform to an E Ink clock.",
      },
      {
        name: "Circuit board", title: ["Follow the", "signal", "."],
        text: "Explore an illustrative PCB, from the USB-C connector and copper traces to the RP2040 controller.",
      },
      {
        name: "Enclosure", title: ["Check", "the fit", "."],
        text: "Look inside the 92 × 66 mm shell. Check the mounting posts, vents and port opening before you print.",
      },
    ],
  },
  "zh-CN": {
    download: "下载 macOS 版",
    language: "语言", upload: "导入 USDZ", edit: "自定义", film: "观看演示",
    demoTitle: "制作专注计时器", close: "关闭", top: "返回顶部",
    scroll: "滚动探索", layers: "硬件分层", choose: "选择要自定义的部件",
    editor: "自定义 Voice Pad", rendered: "渲染引擎", view: "在 GitHub 上查看",
    steps: [
      {
        name: "整机", title: ["硬件设计，", "动起来", "。"],
        text: "在 Mac 上与 AI 一起设计硬件，用 iPhone 的增强现实功能在桌面上试用原型。",
      },
      {
        name: "面板", title: ["定制你的", "操作面板", "。"],
        text: "为每个按键和指示灯单独配色，或将显示屏上的动态波形切换为电子墨水时钟。",
      },
      {
        name: "电路板", title: ["追踪信号", "的路径", "。"],
        text: "从 USB-C 接口、铜箔走线到 RP2040 控制器，逐一探索这块示意电路板上的元件。",
      },
      {
        name: "外壳", title: ["检查装配", "是否合适", "。"],
        text: "查看 92 × 66 毫米的外壳内部，在打印前检查安装柱、通风孔和接口开孔的位置。",
      },
    ],
  },
  "zh-TW": {
    download: "下載 macOS 版",
    language: "語言", upload: "匯入 USDZ", edit: "自訂", film: "觀看示範",
    demoTitle: "製作專注計時器", close: "關閉", top: "回到頂端",
    scroll: "捲動探索", layers: "硬體分層", choose: "選取要自訂的零件",
    editor: "自訂 Voice Pad", rendered: "算繪引擎", view: "在 GitHub 上檢視",
    steps: [
      {
        name: "整機", title: ["硬體設計，", "動起來", "。"],
        text: "在 Mac 上與 AI 一起設計硬體，用 iPhone 的擴增實境功能在桌面上試用原型。",
      },
      {
        name: "面板", title: ["打造專屬", "操作面板", "。"],
        text: "為每個按鍵和指示燈單獨配色，或將螢幕上的動態波形切換成電子紙時鐘。",
      },
      {
        name: "電路板", title: ["追蹤訊號", "的路徑", "。"],
        text: "從 USB-C 連接埠、銅箔走線到 RP2040 控制器，逐一探索這塊示意電路板上的元件。",
      },
      {
        name: "外殼", title: ["檢查組裝", "是否合適", "。"],
        text: "查看 92 × 66 毫米的外殼內部，在列印前檢查固定柱、通風孔和連接埠開孔的位置。",
      },
    ],
  },
  ja: {
    download: "macOS 版をダウンロード",
    language: "言語", upload: "USDZ を読み込む", edit: "カスタマイズ", film: "デモを見る",
    demoTitle: "集中タイマーを作る", close: "閉じる", top: "先頭に戻る",
    scroll: "スクロールして分解", layers: "ハードウェアの構成", choose: "編集するパーツを選択",
    editor: "Voice Pad をカスタマイズ", rendered: "レンダリング", view: "GitHub で見る",
    steps: [
      {
        name: "全体", title: ["ハードウェアに", "動きを", "。"],
        text: "Mac で AI と一緒にハードウェアを設計。iPhone の AR で、机の上に置いて試せます。",
      },
      {
        name: "パネル", title: ["操作パネルを", "自分好みに", "。"],
        text: "キーや LED の色を一つずつ選べます。光る波形を電子ペーパーの時計に切り替えてみましょう。",
      },
      {
        name: "基板", title: ["信号の流れを", "たどる", "。"],
        text: "USB-C コネクタから銅箔配線、RP2040 コントローラまで、基板の構成例を詳しく見てみましょう。",
      },
      {
        name: "ケース", title: ["収まりを", "確かめる", "。"],
        text: "92 × 66 mm のケースの内側を見て、印刷前に取り付け用の支柱や通気口、端子の位置を確認できます。",
      },
    ],
  },
};
