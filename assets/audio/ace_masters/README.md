# ACE Music V1 Flash — generated game music

Four adaptive music layers for QUIETLOOM were generated locally with **ACE Music v1 Flash**
(v0.3.0, ROCm/PyTorch + nanovllm backend on an AMD Radeon RX 9070 XT) and converted into
22,050 Hz mono 16-bit seamless loops (matching the game's baked-audio contract) with an
equal-power crossfade and a RIFF `smpl` forward-loop chunk.

| Layer | Master | Seed | Source length | Loop length | Crossfade | Prompt |
|---|---|---|---|---|---|---|
| `menu` | `music_menu.flac` | 1101 | 36 s | 32 s | 4 s | instrumental cinematic sci-fi title theme for a quiet mysterious space game, warm analog synth pads, gentle felt piano bells, slow arpeggio, hopeful and contemplative, no drums, no vocals |
| `space` | `music_space.flac` | 1102 | 40 s | 32 s | 3 s | instrumental ambient space exploration loop, deep drifting synth pads, soft sub pulse, faint shimmering arpeggio, weightless calm, sparse, no vocals, seamless steady mood |
| `planet` | `music_planet.flac` | 1103 | 40 s | 32 s | 3 s | instrumental alien planet exploration loop, contemplative warm pads, gentle plucked synth melody, airy wind texture, subtle slow pulse, wondrous and serene, no vocals |
| `combat` | `music_combat.flac` | 1104 | 36 s | 32 s | 4 s | instrumental tense sci-fi combat loop, driving electronic percussion, pulsing synth bass ostinato, sharp rhythmic stabs, urgent focused energy, no vocals |

Final loops live at `assets/audio/music_{menu,space,planet,combat}.wav` (16-bit PCM mono
22,050 Hz, forward loop flag baked in the `smpl` chunk). The generator + loop-conversion
recipe is in `tools/ace_music_loops.py` / `PROGRESS.md`.
