import type { Locale } from "../app/locales";

export type Layer = "face" | "board" | "tray";
export type Colors = Partial<Record<number, string>>;
export interface Screen {
  technology: "oled" | "lcd" | "ink" | "led";
  type: "wave" | "clock" | "meter" | "matrix";
  color: string;
}
export interface PadProps {
  locale: Locale;
  colors: Colors;
  screen: Screen;
  onSelect: (id: number) => void;
}

function part(id: number, layer: Layer, color: string, en: string, cn: string, tw: string, ja: string) {
  return { id, layer, color, name: { en, "zh-CN": cn, "zh-TW": tw, ja } };
}

// IDs match the red and green channels of the lossless /pad/*-parts.webp maps.
export const parts = [
  part(1, "face", "#efeeea", "Faceplate", "面板", "面板", "フロントパネル"),
  part(2, "face", "#080b0d", "Display", "显示屏", "螢幕", "ディスプレイ"),
  part(3, "face", "#f7f6f1", "Confirm button", "确认键", "確認鍵", "確認ボタン"),
  part(4, "face", "#343538", "Reject button", "拒绝键", "拒絕鍵", "拒否ボタン"),
  part(5, "face", "#ff4a09", "Voice button", "语音键", "語音鍵", "音声ボタン"),
  part(6, "face", "#18ff93", "LED 1", "指示灯 1", "指示燈 1", "LED 1"),
  part(7, "face", "#ff9200", "LED 2", "指示灯 2", "指示燈 2", "LED 2"),
  part(8, "face", "#ff3d16", "LED 3", "指示灯 3", "指示燈 3", "LED 3"),
  part(9, "face", "#525357", "Microphone grille", "麦克风网罩", "麥克風網罩", "マイクグリル"),
  part(10, "face", "#c8c9c9", "Panel screws", "面板螺丝", "面板螺絲", "パネルねじ"),
  part(11, "face", "#525357", "Speaker grille", "扬声器格栅", "喇叭格柵", "スピーカーグリル"),

  part(12, "tray", "#d4d4d1", "Lower case", "底壳", "底殼", "底面ケース"),
  part(13, "tray", "#101114", "Rubber pads", "橡胶垫", "橡膠墊", "ゴムパッド"),
  part(14, "tray", "#ffbb50", "Threaded inserts", "螺纹嵌件", "螺紋嵌件", "インサートナット"),
  part(15, "tray", "#c8c9c9", "USB-C trim", "USB-C 饰圈", "USB-C 飾框", "USB-C フレーム"),
  part(16, "tray", "#525357", "Air vents", "通风口", "通風口", "通気口"),

  part(17, "board", "#075344", "Circuit board", "电路板", "電路板", "プリント基板"),
  part(18, "board", "#288768", "Traces", "走线", "走線", "配線パターン"),
  part(19, "board", "#181b1d", "RP2040 controller", "RP2040 主控", "RP2040 控制器", "RP2040 マイコン"),
  part(20, "board", "#181b1d", "Flash memory", "闪存", "快閃記憶體", "フラッシュメモリ"),
  part(21, "board", "#181b1d", "Audio amplifier", "音频功放", "音訊放大器", "オーディオアンプ"),
  part(22, "board", "#181b1d", "PCM audio chip", "PCM 音频芯片", "PCM 音訊晶片", "PCM オーディオ IC"),
  part(23, "board", "#181b1d", "3.3 V regulator", "3.3 V 稳压器", "3.3 V 穩壓器", "3.3 V レギュレーター"),
  part(24, "board", "#ffc251", "GPIO pins", "GPIO 排针", "GPIO 排針", "GPIO ピン"),
  part(25, "board", "#f6f3e8", "Boot button", "启动键", "開機鍵", "起動ボタン"),
  part(26, "board", "#f6f3e8", "Display connector", "屏幕连接器", "螢幕連接器", "ディスプレイコネクタ"),
  part(27, "board", "#ff7a24", "Diagnostic LEDs", "诊断灯", "診斷燈", "診断用 LED"),
  part(28, "board", "#ffc251", "Contact pads", "焊盘", "焊墊", "接点パッド"),
  part(29, "board", "#bf8962", "Ceramic capacitors", "陶瓷电容", "陶瓷電容", "セラミックコンデンサ"),
  part(30, "board", "#181b1d", "Inductor", "电感", "電感", "インダクター"),
  part(31, "board", "#bcc3c4", "Electrolytic capacitors", "电解电容", "電解電容", "電解コンデンサ"),
  part(32, "board", "#bcc3c4", "USB-C connector", "USB-C 插座", "USB-C 插座", "USB-C コネクタ"),
];
