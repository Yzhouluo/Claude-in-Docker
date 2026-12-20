# Claude-in-Docker · CǐD

Windows 和 Web 共用透明底鲸鱼图标，颜色与圆角针对小尺寸显示。图形为个人项目识别，不表示 Docker 或 Anthropic 官方发行或背书。

主源文件为 cid.png。通过 windows/client/Build-Icon.ps1 生成 Windows 多分辨率 cid.ico 与 Web 使用的 cid-256.png。

[Claude Code 的终端图标](../desktop/root/usr/share/icons/hicolor/scalable/apps/cid-code.svg)和 [Xfwm4 的窗口控件](../desktop/root/usr/share/cid/theme/build.py)由项目用 SVG 路径绘制。桌面、面板和原生控件的样式位于 [主题目录](../desktop/root/usr/share/cid/theme)。界面预览来自无账户数据的 Linux 测试会话。

## 生成记录

使用内置 imagegen，最终提示词如下。

Use case: logo-brand. Redesign this icon for Claude-in-Docker, shortened CǐD. Produce a pure, flat, modern vector silhouette app icon on genuine transparent alpha. Keep the same recognizable left-facing Docker-style blue whale with an upturned split tail on the right, one simple eye, and the orange Claude irregular multi-ray asterisk inside the whale body. Completely remove the previous 3D rendering. Use precisely two main solid opaque flat spot colors, bright Docker blue #087AF5 and lively Claude orange #FF8047 for the mark. A small white or dark navy dot is the one eye. No gradients of any kind, no glow, no lighting, no gloss, no shadows, no outlines, no inner contour, no textures. Whale body one absolutely solid, uniform flat blue shape with smooth, extremely refined geometric curves. Five or six compact plain blue cargo blocks stacked on top, separated by clean narrow transparent gaps, with subtly rounded corners; no ribs, no inset lines. Make the orange irregular Claude starburst a little more compact with twelve mildly tapered chunky rays and balanced bold negative spaces that read at 24 pixels. Keep it inside the whale's generous belly and well away from the eye, maintaining clear blue breathing room around the whole orange symbol. The whale itself is the app mark. No badge or surrounding tile. Center and balance this compact single graphic for a square Windows taskbar icon, full silhouette inside the 1:1 square canvas with only about 4% outer padding. No words, letters, slogans, labels, watermarks or background.

前一版参考底稿的生成提示词如下。

Use case: logo-brand
Asset type: Windows application icon artwork for a personal open-source desktop client named CID, a Docker-hosted Claude desktop.
Primary request: Design one beautiful compact, unmistakable blue Docker-style whale carrying a small tidy stepped stack of blue shipping container blocks on its back. Inside the whale's rounded blue body is a single bold terracotta-orange Claude starburst logo shape with the irregular tapered rays of Claude's familiar asterisk. Make the orange mark large, centered in the body, as an integrated inlay, entirely inside the whale silhouette. One simple dark dot for the eye near the snout. A strong raised split tail and an instantly readable silhouette.
Style: expertly drawn vector-like Windows app glyph with subtle dimensional color depth, brilliant cobalt and sky blue, warm Claude terracotta accent, clean edges and simple, legible negative space, friendly and precise. Keep the design legible at taskbar sizes.
Composition: one centered, nearly square compact mascot occupying 92 percent of the width and about 80 percent of height. All of the whale, tail, and containers must fit within the canvas with a narrow even safe margin. Actual alpha transparency around the silhouette. No background tile, no circle, no shadows outside, no dock or desktop, no letters, no text, no labels, no watermark, no border or badge, no sea or waves.

## 桌面背景

日景和夜景使用内置 imagegen 生成。夜景以日景原图为参考，保留左侧低对比区域，便于阅读图标标题。文件位于 `desktop/root/usr/share/backgrounds/cid`，均保留原始 PNG。

### lake.png

Create one finished landscape desktop wallpaper, ultra-wide 2:1 aspect ratio, high-resolution full bleed, no text. A quiet, carefully art-directed digital gouache and vector landscape at blue hour, a still remote alpine lake with a few beautifully simplified silhouettes of slate blue and petrol teal mountains stepping back into mist, a small pale apricot sun near the far shore at 74% across the image and 46% down. Delicate narrow warm reflection behind the dark water. One small stand of beautifully crisp evergreen silhouettes at the far right edge. Muted blue sky graduating towards peach mist over the distant peaks, luminous horizon, atmospheric perspective. A single deep midnight indigo sloping foreground ridge along the lower left leading the eye toward the sunset. Structure the entire left third as spacious, uniformly medium-dark desaturated ink blue with very low contrast and no detail or shapes demanding attention; white desktop icons will appear there later. Keep the focal shapes well inside the middle 60% height so an ultra-wide crop still works. Capture the subtle tactile finish and carefully chosen broad shapes of a premium contemporary operating system default wallpaper, very fine paper grain only, clean smooth tonal transitions, gentle wilderness calm, restrained palette, sophisticated stylized illustration. No interface, no windows, no icons, no text, no words, no watermarks, no frame, no signature, no outline, no logos, no people, no buildings.

### moon.png

Make the nighttime counterpart of this finished wide 2:1 landscape desktop wallpaper. Keep its exact framing, geometry, lake, tree silhouettes and distant mountains. Turn the sky into deep dusk ultramarine and midnight indigo with a sparse handful of tiny subdued warm-white stars, the sunset into a faint mauve to deep cyan horizon and the sun into a small slender ivory crescent moon higher in the right-hand sky, its calm, very faint silver-blue glint on the lake beneath it. Preserve the exquisite tactile, quiet premium OS illustration feel. Restrain the contrast and keep the left third dark, low detail and clean for application icons. No letters or UI of any kind, no people, no branding, no watermark. Full-bleed edge-to-edge 2:1 aspect ratio, same landscape composition, maximum resolution.
