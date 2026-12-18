import { ArrowUpRight, Truck } from "lucide-react";
import { dashboardRoute, type Locale } from "../app/locales";
import { waitlistCopy } from "./waitlistCopy";
import DeliveryStage from "./DeliveryStage";
import { TrackedLink } from "./Analytics";
import styles from "./Delivery.module.css";

const copy = {
  en: {
    design: "Create your design.",
    deliver: "We deliver it to your door.",
    detail: "Submit your .vibehardware project to join the waitlist. We’ll email you when we’re ready to build and ship it.",
  },
  "zh-CN": {
    design: "你来设计，",
    deliver: "我们组装，送货上门。",
    detail: "提交 .vibehardware 项目即可加入候补名单。组装与配送服务开放后，我们会发邮件通知你。",
  },
  "zh-TW": {
    design: "你來設計，",
    deliver: "我們組裝，送到你家。",
    detail: "提交 .vibehardware 專案即可加入候補名單。組裝與配送服務開放後，我們會寄電子郵件通知你。",
  },
  ja: {
    design: "あなたの設計を、",
    deliver: "組み立ててご自宅へ。",
    detail: ".vibehardware プロジェクトを送信して、順番待ちにご登録ください。組み立てと発送が可能になり次第、メールでお知らせします。",
  },
};

export default function Delivery({ locale }: { locale: Locale }) {
  const t = copy[locale];
  const waitlist = waitlistCopy[locale];
  return (
    <DeliveryStage>
      <div className={styles.copy}>
        <div className={styles.label}><Truck size={20} aria-hidden="true" />{waitlist.title}</div>
        <h2 id="delivery-title">{t.design} <span>{t.deliver}</span></h2>
        <p>{t.detail}</p>
        <TrackedLink destination="dashboard" placement="delivery" href={dashboardRoute(locale)}>
          {waitlist.join}<ArrowUpRight size={18} aria-hidden="true" />
        </TrackedLink>
      </div>
    </DeliveryStage>
  );
}
