These are the core commands used in the app

Update the app to use this command to record

-- record
flatpak run --command=gpu-screen-recorder com.dec05eba.gpu_screen_recorder -w screen -f 30 -a "$(pactl get-default-source)" -o ~/Videos/rec_$(date +%Y%m%d_%H%M%S).mp4


and this command to increase and gain and reduce the noise after the session is finished
-- increase gain
ffmpeg -i ~/Videos/rec_20260625_130545.mp4 -filter:a "afftdn=nf=-25,acompressor=threshold=-20dB:ratio=4:attack=5:release=50,loudnorm=I=-23:TP=0:LRA=11" -c:v copy -c:a libopus ~/Videos/rec_20260625_130545_final.mp4



Explained:
For an AI agent, it's better to think of **ANC (noise reduction)** and **Gain (volume amplification)** as separate processing stages.

Your current command:

```bash
ffmpeg -i INPUT.mp4 \
-filter:a "afftdn=nf=-25,acompressor=threshold=-20dB:ratio=4:attack=5:release=50,loudnorm=I=-23:TP=0:LRA=11" \
-c:v copy -c:a libopus OUTPUT.mp4
```

contains:

| Filter        | Purpose                           |
| ------------- | --------------------------------- |
| `afftdn`      | Noise reduction (ANC-like effect) |
| `acompressor` | Controls dynamic range            |
| `loudnorm`    | Final loudness normalization      |

## 1. Increase Noise Reduction (Stronger ANC)

Current:

```bash
afftdn=nf=-25
```

More aggressive:

```bash
afftdn=nf=-35
```

Very aggressive:

```bash
afftdn=nf=-45
```

### Scale

| Value | Effect                       |
| ----- | ---------------------------- |
| -15   | Light cleanup                |
| -25   | Medium cleanup               |
| -35   | Strong cleanup               |
| -45   | Maximum cleanup              |
| < -50 | Usually causes robotic voice |

For AI:

```text
Lower nf value = stronger noise reduction
Higher nf value = weaker noise reduction
```

Examples:

```bash
afftdn=nf=-15
```

keeps more ambient sound.

```bash
afftdn=nf=-40
```

removes much more fan/hiss noise.

---

## 2. Increase Gain (Make Voice Louder)

### Method A: Volume Filter

Add:

```bash
volume=2.0
```

Examples:

```bash
volume=1.5
```

+50%

```bash
volume=2.0
```

+100%

```bash
volume=3.0
```

+200%

---

### Method B: Loudness Target

Current:

```bash
loudnorm=I=-23
```

For louder output:

```bash
loudnorm=I=-18
```

or

```bash
loudnorm=I=-16
```

### Scale

| I value | Loudness        |
| ------- | --------------- |
| -23     | Broadcast       |
| -20     | Moderate        |
| -18     | Loud            |
| -16     | Very loud       |
| -14     | Podcast/YouTube |

For AI:

```text
Less negative value = louder output
More negative value = quieter output
```

---

## 3. Increase Voice Presence

Increase compressor strength:

Current:

```bash
acompressor=threshold=-20dB:ratio=4
```

Stronger:

```bash
acompressor=threshold=-24dB:ratio=6
```

Very strong:

```bash
acompressor=threshold=-28dB:ratio=8
```

This makes quiet speech easier to hear.

---

# Recommended Levels

## Light Cleanup

```bash
-filter:a "afftdn=nf=-20,loudnorm=I=-20"
```

---

## Balanced (Recommended Default)

```bash
-filter:a "afftdn=nf=-30,acompressor=threshold=-20dB:ratio=4:attack=5:release=50,loudnorm=I=-18:TP=0:LRA=11"
```

---

## Noisy Microphone

```bash
-filter:a "afftdn=nf=-40,acompressor=threshold=-24dB:ratio=6:attack=3:release=40,loudnorm=I=-16:TP=0:LRA=7"
```

---

# AI Agent Configuration

A good approach is exposing two sliders:

```json
{
  "noise_reduction": 50,
  "gain": 50
}
```

Map them like this:

### Noise Reduction

```text
0   → nf=-10
25  → nf=-20
50  → nf=-30
75  → nf=-40
100 → nf=-45
```

### Gain

```text
0   → I=-23
25  → I=-20
50  → I=-18
75  → I=-16
100 → I=-14
```

Pseudo-code:

```python
nf = -10 - (noise_reduction * 0.35)

if gain < 25:
    loudness = -23
elif gain < 50:
    loudness = -20
elif gain < 75:
    loudness = -18
elif gain < 90:
    loudness = -16
else:
    loudness = -14
```

## Production-Ready Post Processing Command

```bash
ffmpeg -i INPUT.mp4 \
-filter:a "afftdn=nf=-30,\
acompressor=threshold=-20dB:ratio=4:attack=5:release=50,\
loudnorm=I=-18:TP=0:LRA=11" \
-c:v copy \
-c:a libopus \
OUTPUT.mp4
```

This is a good default for screen recordings because it removes background hiss, boosts speech intelligibility, avoids clipping, and keeps the original video stream untouched.

