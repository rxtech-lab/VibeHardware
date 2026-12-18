import type { Locale } from "../app/locales";
import { repositoryUrl, translations } from "../app/locales";
import { TrackedLink } from "./Analytics";
import MacDownload from "./MacDownload";
import styles from "./Showcase.module.css";

const copy = {
  en: {
    design: "Design on Mac.",
    test: "Test on iPhone.",
    detail: "Wire the circuit and run the firmware on your Mac. Pair your iPhone, place the board on your desk in AR, and press the button to light the LED.",
    mac: "A Raspberry Pi Pico circuit and its firmware in VibeHardware on Mac",
    phone: "The same circuit with a push button and red LED in the iPhone preview",
  },
  "zh-CN": {
    design: "在 Mac 上设计。",
    test: "用 iPhone 测试。",
    detail: "在 Mac 上连接电路，运行固件。配对 iPhone 后，用 AR 把电路板放到桌上，按下按钮，点亮 LED。",
    mac: "Mac 版 VibeHardware 中的 Raspberry Pi Pico 电路和固件",
    phone: "在 iPhone 上预览同一电路中的按钮和红色 LED",
  },
  "zh-TW": {
    design: "在 Mac 上設計。",
    test: "用 iPhone 測試。",
    detail: "在 Mac 上接好電路，執行韌體。配對 iPhone 後，用 AR 將電路板放到桌上，按下按鈕，點亮 LED。",
    mac: "Mac 版 VibeHardware 中的 Raspberry Pi Pico 電路與韌體",
    phone: "在 iPhone 上預覽同一電路中的按鈕與紅色 LED",
  },
  ja: {
    design: "Mac で設計。",
    test: "iPhone でテスト。",
    detail: "Mac で回路を配線し、ファームウェアを実行。ペアリングした iPhone で机の上に基板を AR 表示して、ボタンを押して LED を点灯させてみましょう。",
    mac: "Mac 版 VibeHardware で開いた Raspberry Pi Pico の回路とファームウェア",
    phone: "同じ回路の押しボタンと赤い LED を iPhone でプレビュー",
  },
};

export default function Showcase({ locale }: { locale: Locale }) {
  const t = copy[locale] ?? copy.en;
  return (
    <section className={styles.showcase} aria-labelledby="showcase-title">
      <div className={styles.inner}>
        <div className={styles.copy}>
          <h2 id="showcase-title">{t.design}<br />{t.test}</h2>
          <p>{t.detail}</p>
          <div className={styles.actions}>
            <MacDownload label={translations[locale].download} placement="showcase" className={styles.download} />
            <TrackedLink destination="github" placement="showcase" className={styles.github} href={repositoryUrl}>
              <img src="/github.svg" width="21" height="21" alt="" />
              {translations[locale].view}
            </TrackedLink>
          </div>
        </div>
        <div className={styles.devices}>
          <img className={styles.mac} src="/studio/mac.webp" loading="lazy"
            width="1647" height="1037" alt={t.mac} />
          <img className={styles.phone} src="/studio/iphone.webp" loading="lazy"
            width="603" height="1311" alt={t.phone} />
        </div>
      </div>
    </section>
  );
}
