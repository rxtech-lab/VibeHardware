"use client";
import type { Locale } from "../app/locales";

import { useEffect, useRef, useState } from "react";
import { Captions, CaptionsOff, Maximize, Minimize, Pause, Play, Volume2, VolumeX } from "lucide-react";
import { languages } from "../app/locales";
import { renderFilm } from "./renderFilm";
import { trackEvent } from "./Analytics";
import styles from "./Film.module.css";

const labels = {
  en: {
    play: "Play", pause: "Pause", seek: "Seek", volume: "Volume", mute: "Mute", unmute: "Unmute",
    captions: "Captions", off: "Off", expand: "Full screen", exit: "Exit full screen",
    loading: "Loading…", retry: "Audio unavailable. Try again",
  },
  "zh-CN": {
    play: "播放", pause: "暂停", seek: "播放进度", volume: "音量", mute: "静音", unmute: "取消静音",
    captions: "字幕", off: "关闭", expand: "全屏", exit: "退出全屏",
    loading: "加载中…", retry: "音频加载失败，点击重试",
  },
  "zh-TW": {
    play: "播放", pause: "暫停", seek: "播放進度", volume: "音量", mute: "靜音", unmute: "取消靜音",
    captions: "字幕", off: "關閉", expand: "全螢幕", exit: "退出全螢幕",
    loading: "載入中…", retry: "音訊載入失敗，點選重試",
  },
  ja: {
    play: "再生", pause: "一時停止", seek: "再生位置", volume: "音量", mute: "ミュート", unmute: "ミュート解除",
    captions: "字幕", off: "オフ", expand: "全画面表示", exit: "全画面表示を終了",
    loading: "読み込み中…", retry: "音声を読み込めません。再試行",
  },
};

function clock(seconds: number) {
  return Math.floor(seconds / 60) + ":" + String(Math.floor(seconds % 60)).padStart(2, "0");
}

export default function Film({ locale }: { locale: Locale }) {
  const t = labels[locale] ?? labels.en;
  const player = useRef<HTMLDivElement>(null);
  const audio = useRef<HTMLAudioElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const [status, setStatus] = useState("loading");
  const [playing, setPlaying] = useState(false);
  const [volume, setVolume] = useState(1);
  const [time, setTime] = useState(0);
  const [duration, setDuration] = useState(90);
  const [language, setLanguage] = useState<string>(locale);
  const [caption, setCaption] = useState("");
  const [fullscreen, setFullscreen] = useState<boolean | null>(null);

  function play() {
    // Browsers that require another user gesture leave the Play button available.
    audio.current!.play().catch(() => {});
  }

  useEffect(() => {
    const media = audio.current!;
    const controller = new AbortController();
    renderFilm(media, canvas.current!, controller.signal, locale);
    play();
    if (document.fullscreenEnabled) {
      setFullscreen(false);
      document.addEventListener("fullscreenchange", () => {
        setFullscreen(document.fullscreenElement === player.current);
      }, { signal: controller.signal });
    }
    return () => {
      controller.abort();
      media.pause();
    };
  }, [locale]);

  // Hidden tracks keep the browser's WebVTT timing while we position the cue
  // over the canvas. A newly loaded language can arrive while playback is paused.
  useEffect(() => {
    const media = audio.current!;
    const tracks = Array.from(media.querySelectorAll("track"));
    const selected = tracks.find(track => track.srclang === language);
    for (const item of tracks) item.track.mode = item === selected ? "hidden" : "disabled";
    function update() {
      const cue = Array.from(selected?.track.cues ?? []).find(
        cue => cue.startTime <= media.currentTime && media.currentTime < cue.endTime
      );
      setCaption(cue instanceof VTTCue ? cue.text : "");
    }
    update();
    if (!selected) return;
    selected.addEventListener("load", update);
    selected.track.addEventListener("cuechange", update);
    media.addEventListener("seeked", update);
    return () => {
      selected.removeEventListener("load", update);
      selected.track.removeEventListener("cuechange", update);
      media.removeEventListener("seeked", update);
    };
  }, [language]);

  return (
    <div className={styles.player} ref={player}>
      <audio ref={audio} lang="en" src="/film/timer.mp3"
        onLoadedMetadata={e => setDuration(e.currentTarget.duration)}
        onCanPlay={() => setStatus("ready")}
        onWaiting={() => setStatus("loading")}
        onError={e => { if (e.currentTarget.error) setStatus("error"); }}
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
        onEnded={() => trackEvent("film_complete")}
        onTimeUpdate={e => setTime(e.currentTarget.currentTime)}
        onVolumeChange={e => setVolume(e.currentTarget.muted ? 0 : e.currentTarget.volume)}>
        {Object.entries(languages).map(([code, name]) => (
          <track key={code} srcLang={code} label={name} kind="subtitles" src={`/film/${code}.vtt`} />
        ))}
      </audio>
      <div className={styles.picture}>
        <canvas ref={canvas} width={960} height={540} role="img" aria-labelledby="panel-title" />
        {caption && <span className={styles.caption} lang={language}>{caption}</span>}
        {status === "loading" && <span role="status" className={styles.notice}>{t.loading}</span>}
        {status === "error" && (
          <button className={styles.notice} onClick={() => {
            setStatus("loading");
            audio.current!.load();
            play();
          }}>{t.retry}</button>
        )}
      </div>
      <div className={styles.controls}>
        <button aria-label={playing ? t.pause : t.play} onClick={() => playing ? audio.current!.pause() : play()}>
          {playing ? <Pause size={18} fill="currentColor" /> : <Play size={18} fill="currentColor" />}
        </button>
        <span>{clock(time)}</span>
        <input type="range" aria-label={t.seek} aria-valuetext={clock(time)}
          min={0} max={duration} step="any" value={time}
          onChange={e => {
            audio.current!.currentTime = e.target.valueAsNumber;
            setTime(e.target.valueAsNumber);
          }} />
        <span>{clock(duration)}</span>
        <div className={styles.volume}>
          <button aria-label={volume ? t.mute : t.unmute} onClick={() => {
            if (!audio.current!.volume) audio.current!.volume = 1;
            audio.current!.muted = volume > 0;
          }}>
            {volume ? <Volume2 size={20} /> : <VolumeX size={20} />}
          </button>
          <input type="range" aria-label={t.volume} min={0} max={1} step={0.01}
            value={volume} onChange={e => {
              audio.current!.volume = e.target.valueAsNumber;
              audio.current!.muted = false;
            }} />
        </div>
        <label title={t.captions}>
          {language === "off" ? <CaptionsOff size={21} /> : <Captions size={21} />}
          <select aria-label={t.captions} value={language} onChange={e => setLanguage(e.target.value)}>
            <option value="off">{t.off}</option>
            {Object.entries(languages).map(([code, name]) =>
              <option key={code} lang={code} value={code}>{name}</option>)}
          </select>
        </label>
        {fullscreen !== null && (
          <button aria-label={fullscreen ? t.exit : t.expand}
            onClick={() => {
              const change = fullscreen ? document.exitFullscreen() : player.current!.requestFullscreen();
              change.catch(() => setFullscreen(null));
            }}>
            {fullscreen ? <Minimize size={18} /> : <Maximize size={18} />}
          </button>
        )}
      </div>
    </div>
  );
}
