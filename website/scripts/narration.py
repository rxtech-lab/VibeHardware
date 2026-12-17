"""Regenerate the non-English demo tracks on macOS with say and ffmpeg.

Run manually from the repository: python3 website/scripts/narration.py
"""
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory

SITE = Path(__file__).resolve().parents[1]
FILM = SITE / "public/film"
SCORE = SITE.parent / "Demo/Source/Score.wav"
VOICES = {
    # Voice, rate, gain in dB relative to the original score.
    "zh-CN": ("Tingting", 210, 0),
    "zh-TW": ("Meijia", 210, -2.5),
    "ja": ("Kyoko", 200, 7),
}
SAMPLE_RATE = 48000
PCM = ["-ar", str(SAMPLE_RATE), "-ac", "1", "-f", "f32le"]


def spoken(text, locale):
    text = text.replace("\n", "")
    if locale.startswith("zh"):
        # Both Mandarin voices spell out "Pi". Shorten the pause before iPhone.
        text = text.replace("Raspberry Pi Pico", "Raspberry 派 Pico").replace("USDZ", "U S D Z")
        return text.replace("，用 iPhone", "用 iPhone")
    for word, reading in {
        "VibeHardware": "バイブハードウェア", "Raspberry Pi Pico": "ラズベリーパイ ピコ",
        "Codex": "コーデックス", "Mac": "マック", "iPhone": "アイフォーン",
        "3D": "スリーディー", "AR": "エーアール", "USDZ": "ユーエスディーゼット",
    }.items():
        text = text.replace(word, reading)
    return text


def seconds(timestamp):
    h, m, s = timestamp.split(":")
    return 3600 * int(h) + 60 * int(m) + float(s)


def render(locale):
    voice, rate, gain = VOICES[locale]
    vtt = (FILM / f"{locale}.vtt").read_text(encoding="utf8")
    cues = re.findall(r"([\d:.]+) --> ([\d:.]+)\n(.+?)(?:\n\n|\Z)", vtt.strip(), re.S)
    if not cues:
        raise ValueError(f"No caption cues in {locale}")
    narration = bytearray(90 * SAMPLE_RATE * 4)
    with TemporaryDirectory() as directory:
        for index, (start, end, text) in enumerate(cues):
            clip = Path(directory) / f"{index}.aiff"
            subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", clip,
                            spoken(text, locale)], check=True)
            # Trim only the trailing pause so natural pauses within a cue survive.
            samples = subprocess.check_output([
                "ffmpeg", "-v", "error", "-i", clip, "-af",
                "areverse,silenceremove=start_periods=1:start_threshold=-55dB:start_silence=0.04,areverse",
                *PCM, "-",
            ])
            if not samples:
                raise ValueError(f"Empty speech for {locale} at {start}")
            duration = len(samples) / (4 * SAMPLE_RATE)
            window = seconds(end) - seconds(start)
            tempo = duration / (window - 0.05)
            if tempo > 1:
                samples = subprocess.check_output([
                    "ffmpeg", "-v", "error", *PCM, "-i", "-", "-af", f"atempo={tempo}",
                    *PCM, "-",
                ], input=samples)
            offset = round(seconds(start) * SAMPLE_RATE) * 4
            if len(samples) > window * SAMPLE_RATE * 4 or offset + len(samples) > len(narration):
                raise ValueError(f"Speech overrun for {locale} at {start}")
            narration[offset:offset + len(samples)] = samples

    subprocess.run([
        "ffmpeg", "-v", "error", "-y", "-i", SCORE, *PCM, "-i", "-", "-filter_complex",
        f"[1:a]volume={gain}dB,pan=stereo|c0=c0|c1=c0[voice];"
        "[0:a][voice]amix=inputs=2:normalize=0,alimiter=limit=0.84:level=0:latency=1",
        "-b:a", "128k", FILM / f"timer-{locale}.mp3",
    ], input=narration, check=True)
    print(f"{locale} rendered {len(cues)} cues")


if __name__ == "__main__":
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(render, VOICES))
