"use client";

import { useEffect, useRef, type ReactNode } from "react";
import styles from "./Delivery.module.css";

export default function DeliveryStage({ children }: { children: ReactNode }) {
  const track = useRef<HTMLElement>(null);
  const stage = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const section = track.current!;
    const frame = stage.current!;
    const target = canvas.current!;
    const motion = matchMedia("(prefers-reduced-motion: no-preference)");
    let scene: ReturnType<typeof import("./deliveryScene").createDeliveryScene> | undefined;
    let active = true;
    let offset = 0;

    function update() {
      const distance = section.offsetHeight - frame.offsetHeight;
      if (!scene || distance <= 0) return;
      const progress = (offset - section.getBoundingClientRect().top) / distance;
      scene.render(Math.max(0, Math.min(1, progress)));
    }

    function resize() {
      // On short screens let the copy scroll up before pinning the illustration.
      offset = Math.min(0, window.innerHeight - frame.offsetHeight);
      frame.style.top = offset + "px";
      scene?.resize();
      update();
    }

    const sizes = new ResizeObserver(resize);
    const nearby = new IntersectionObserver(async ([entry]) => {
      if (!entry.isIntersecting) return;
      nearby.disconnect();
      try {
        const { createDeliveryScene } = await import("./deliveryScene");
        if (!active || !motion.matches || scene) return;
        scene = createDeliveryScene(target);
        section.dataset.animated = "";
        resize();
        target.addEventListener("webglcontextlost", stop);
        sizes.observe(frame);
        sizes.observe(target);
        window.addEventListener("resize", resize);
        window.addEventListener("scroll", update, { passive: true });
      } catch {
        // The server-rendered parcel remains usable without WebGL or the chunk.
        stop();
      }
    }, { rootMargin: "100% 0px" });

    function stop() {
      nearby.disconnect();
      sizes.disconnect();
      target.removeEventListener("webglcontextlost", stop);
      window.removeEventListener("scroll", update);
      window.removeEventListener("resize", resize);
      delete section.dataset.animated;
      scene?.dispose();
      scene = undefined;
    }
    function syncMotion() {
      if (motion.matches) nearby.observe(section);
      else stop();
    }
    syncMotion();
    motion.addEventListener("change", syncMotion);
    return () => {
      active = false;
      motion.removeEventListener("change", syncMotion);
      stop();
    };
  }, []);

  return (
    <section ref={track} className={styles.track} aria-labelledby="delivery-title">
      <div ref={stage} className={styles.delivery}>
        {children}
        <div className={styles.parcel} aria-hidden="true">
          <img src="/studio/parcel.svg" alt="" width="800" height="680" loading="lazy" />
          <canvas ref={canvas} />
        </div>
      </div>
    </section>
  );
}
