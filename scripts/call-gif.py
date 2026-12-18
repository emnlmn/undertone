"""Draws .github/assets/call.gif, the README's animation of the call detection: python3 scripts/call-gif.py <frames folder>, then ffmpeg (see the end of the file)."""
import math, os, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
S = 2                      # drawn at 2x, scaled down at the end
W, H = 824, 380
FPS = 20
TOTAL = 13.0

GROUND = (228, 226, 221)
PAPER = (5, 5, 5)
WHITE = (255, 255, 255)
LIGHT = (237, 235, 227)
RECORD = (255, 69, 59)
ORANGE = (255, 159, 10)
INK = (40, 40, 38)
MUTED = (112, 110, 104)

SF = "/System/Library/Fonts/SFNS.ttf"
_fonts = {}
def font(size, weight="Regular"):
    key = (size, weight)
    if key not in _fonts:
        f = ImageFont.truetype(SF, int(size * S))
        f.set_variation_by_name(weight)
        _fonts[key] = f
    return _fonts[key]

def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))

def clamp(x): return max(0.0, min(1.0, x))
def ease(t):
    t = clamp(t)
    return 1 - (1 - t) ** 3
def ramp(t, a, b): return clamp((t - a) / (b - a))

def P(*v): return [x * S for x in v]

def text(d, xy, s, f, fill, anchor="la"):
    d.text((xy[0] * S, xy[1] * S), s, font=f, fill=fill, anchor=anchor)

def width(s, f): return f.getlength(s) / S

def island(d, cx, w, h=32, flare=6, r=12):
    """The island: hangs from the top edge, its upper corners flaring into it."""
    l, rgt = cx - w / 2, cx + w / 2
    # body
    d.rounded_rectangle(P(l + flare, -20, rgt - flare, h), radius=r * S, fill=PAPER)
    d.rectangle(P(l + flare, -20, rgt - flare, h - r), fill=PAPER)
    # flares: a square of paper with a quarter circle of ground cut out
    for x0, cut in ((l, l), (rgt - flare, rgt)):
        d.rectangle(P(x0, 0, x0 + flare, flare), fill=PAPER)
        d.ellipse(P(cut - flare, 0, cut + flare, 2 * flare), fill=GROUND)

def shadowed(base, box, radius, alpha):
    """A soft shadow under a rounded box: black at 0.4, 16 round, 6 down."""
    if alpha <= 0: return
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    x0, y0, x1, y1 = box
    ld.rounded_rectangle(P(x0, y0 + 6, x1, y1 + 6), radius=radius * S, fill=(0, 0, 0, int(90 * alpha)))
    layer = layer.filter(ImageFilter.GaussianBlur(12 * S))
    base.alpha_composite(layer)

def mic(d, cx, cy, color, s=1.0, slash=False):
    d.rounded_rectangle(P(cx - 3 * s, cy - 7 * s, cx + 3 * s, cy + 2 * s), radius=3 * s * S, fill=color)
    d.arc(P(cx - 5.5 * s, cy - 5 * s, cx + 5.5 * s, cy + 5 * s), 0, 180, fill=color, width=int(1.6 * s * S))
    d.line(P(cx, cy + 5 * s, cx, cy + 8 * s), fill=color, width=int(1.6 * s * S))
    if slash:
        d.line(P(cx - 7 * s, cy - 8 * s, cx + 7 * s, cy + 8 * s), fill=color, width=int(1.8 * s * S))

def camera(d, cx, cy, color):
    d.rounded_rectangle(P(cx - 9, cy - 5.5, cx + 3, cy + 5.5), radius=2.5 * S, fill=color)
    d.polygon(P(cx + 3.5, cy - 1, cx + 9, cy - 5, cx + 9, cy + 5, cx + 3.5, cy + 1), fill=color)

def check(d, cx, cy, color, w=1.8):
    d.line(P(cx - 4, cy, cx - 1.2, cy + 3, cx + 4.5, cy - 3.5), fill=color, width=int(w * S), joint="curve")

def pointer(img, x, y, pressed):
    s = 0.92 if pressed else 1.0
    pts = [(0, 0), (0, 17), (4.2, 13.2), (7, 19.5), (9.6, 18.4), (6.9, 12.3), (12.4, 12.3)]
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.polygon([((x + px * s) * S, (y + py * s + 1.5) * S) for px, py in pts], fill=(0, 0, 0, 70))
    layer = layer.filter(ImageFilter.GaussianBlur(1.5 * S))
    img.alpha_composite(layer)
    d = ImageDraw.Draw(img)
    d.polygon([((x + px * s) * S, (y + py * s) * S) for px, py in pts], fill=(0, 0, 0), outline=WHITE, width=int(1.4 * S))

# The timeline, in seconds.
MIC_ON = 1.0          # the call app turns its microphone on
OFFER = 2.0           # CallWatch has looked (once a second): the card drops
POINT_FROM, POINT_TO = 2.9, 4.0
CLICK = 4.3
NOTE = 4.55           # the note starts
TURNS = (5.4, 6.6, 7.8)
CALL_END = 9.2        # the microphone goes off
SAVED = 9.7
FADE = 12.4

STEPS = [
    (0.0, "A call starts", "Zoom, Teams, Meet, FaceTime… turns your microphone on."),
    (OFFER, "The island offers to take notes", "Nothing starts by itself. Ignore it and it goes away."),
    (NOTE, "You and Them, as they speak", "Your microphone, and the others through your speakers."),
    (CALL_END, "The call ends, so does the note", "A Markdown file on your Mac. No bot joined the call."),
]

CALL_WIN = (40, 104, 372, 296)
NOTE_WIN = (440, 104, 784, 296)
CARD_W, CARD_H = 340, 124
TURN_TEXT = [
    ("You", "Can we ship the beta on Friday?"),
    ("Them", "Yes, if the release notes are done."),
    ("You", "I'll write them tomorrow morning."),
]

def frame(t):
    img = Image.new("RGBA", (W * S, H * S), GROUND + (255,))
    d = ImageDraw.Draw(img)
    stage_h = 312

    # The menu bar's microphone dot: macOS's own sign that an app is listening.
    on = MIC_ON <= t < CALL_END
    if on:
        a = ease(ramp(t, MIC_ON, MIC_ON + 0.25))
        d.ellipse(P(W - 30, 12, W - 22, 20), fill=mix(GROUND, ORANGE, a))

    # The call app's window.
    x0, y0, x1, y1 = CALL_WIN
    ended = ease(ramp(t, CALL_END, CALL_END + 0.4))
    shadowed(img, CALL_WIN, 10, 0.5)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle(P(*CALL_WIN), radius=10 * S, fill=(250, 249, 247))
    for i, c in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        d.ellipse(P(x0 + 14 + i * 16, y0 + 12, x0 + 24 + i * 16, y0 + 22), fill=c)
    text(d, ((x0 + x1) / 2, y0 + 17), "Weekly sync", font(12, "Semibold"), MUTED, "mm")
    tiles = [(x0 + 12, y0 + 34, (x0 + x1) / 2 - 4, y1 - 46), ((x0 + x1) / 2 + 4, y0 + 34, x1 - 12, y1 - 46)]
    names = ["You", "Sara"]
    for k, tile in enumerate(tiles):
        tile_color = mix((58, 60, 66), (200, 198, 192), ended)
        d.rounded_rectangle(P(*tile), radius=8 * S, fill=tile_color)
        cx, cy = (tile[0] + tile[2]) / 2, (tile[1] + tile[3]) / 2 - 6
        # who is speaking: a ring that breathes on the tile
        speaking = on and t >= NOTE and int((t - NOTE) / 1.2) % 2 == k
        if on and t < NOTE: speaking = k == 0 and t > MIC_ON + 0.2
        if speaking and ended == 0:
            d.rounded_rectangle(P(*tile), radius=8 * S, outline=(48, 209, 88), width=int(2 * S))
        face = mix((120, 124, 132), (222, 220, 214), ended)
        d.ellipse(P(cx - 18, cy - 18, cx + 18, cy + 18), fill=face)
        text(d, (cx, cy), names[k][0], font(16, "Semibold"), mix(WHITE, MUTED, ended), "mm")
        text(d, (tile[0] + 8, tile[3] - 8), names[k], font(10.5, "Medium"), mix((230, 230, 230), MUTED, ended), "ld")
    # the bar: the microphone, and the call's state
    by = y1 - 22
    if t < MIC_ON:
        d.ellipse(P(x0 + 150, by - 13, x0 + 176, by + 13), fill=(226, 224, 219))
        mic(d, x0 + 163, by + 0.5, MUTED, 0.95, slash=True)
        text(d, (x0 + 186, by), "Joining…", font(11.5), MUTED, "lm")
    elif t < CALL_END:
        d.ellipse(P(x0 + 150, by - 13, x0 + 176, by + 13), fill=(58, 60, 66))
        mic(d, x0 + 163, by + 0.5, WHITE, 0.95)
        secs = int(t - MIC_ON)
        d.rounded_rectangle(P(x1 - 64, by - 11, x1 - 12, by + 11), radius=11 * S, fill=(255, 59, 48))
        text(d, (x1 - 38, by), "Leave", font(11.5, "Semibold"), WHITE, "mm")
    else:
        text(d, ((x0 + x1) / 2, by), "Call ended", font(11.5, "Medium"), MUTED, "mm")

    # The note's window, while the note is taken and after.
    nt = ease(ramp(t, NOTE + 0.15, NOTE + 0.55))
    if nt > 0:
        lift = (1 - nt) * 10
        nx0, ny0, nx1, ny1 = NOTE_WIN
        ny0 += lift; ny1 += lift
        shadowed(img, (nx0, ny0, nx1, ny1), 12, nt)
        layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        ld.rounded_rectangle(P(nx0, ny0, nx1, ny1), radius=12 * S, fill=PAPER + (255,))
        rec = t < CALL_END
        if rec:
            ld.ellipse(P(nx0 + 16, ny0 + 17, nx0 + 24, ny0 + 25), fill=RECORD)
            mins = int((t - NOTE) * 75)
            text(ld, (nx0 + 32, ny0 + 21), f"Recording · {mins // 60}:{mins % 60:02d}", font(12, "Medium"), (255, 255, 255, 150), "lm")
        else:
            check(ld, nx0 + 20, ny0 + 21, WHITE)
            text(ld, (nx0 + 32, ny0 + 21), "Weekly sync · saved", font(12, "Medium"), (255, 255, 255, 150), "lm")
        ty = ny0 + 46
        for i, (who, said) in enumerate(TURN_TEXT):
            a = ease(ramp(t, TURNS[i], TURNS[i] + 0.35))
            if a <= 0: continue
            al = int(255 * a)
            dy = (1 - a) * 6
            text(ld, (nx0 + 16, ty + dy), who, font(11, "Semibold"), (255, 255, 255, int(al * 0.56)))
            said_shown = said[: max(1, int(len(said) * clamp((t - TURNS[i]) / 0.7)))]
            text(ld, (nx0 + 16, ty + 16 + dy), said_shown, font(13), (255, 255, 255, al))
            ty += 44
        layer.putalpha(Image.eval(layer.getchannel("A"), lambda v: int(v * nt)))
        img.alpha_composite(layer)
        d = ImageDraw.Draw(img)

    # The island, and what hangs from it.
    cx = W / 2
    rec_in = ease(ramp(t, NOTE, NOTE + 0.35))
    rec_out = ease(ramp(t, CALL_END, CALL_END + 0.3))
    iw = 190 + (250 - 190) * rec_in * (1 - rec_out)
    island(d, cx, iw)
    if rec_in > 0 and rec_out < 1:
        a = rec_in * (1 - rec_out)
        d.ellipse(P(cx - iw / 2 + 22, 12, cx - iw / 2 + 30, 20), fill=mix(PAPER, RECORD, a))
        mins = int((t - NOTE) * 75)
        text(d, (cx - iw / 2 + 38, 16), f"{mins // 60}:{mins % 60:02d}", font(12, "Medium"), mix(PAPER, WHITE, a), "lm")
        bx = cx + iw / 2 - 26
        d.ellipse(P(bx - 10, 6, bx + 10, 26), fill=mix(PAPER, WHITE, a))
        check(d, bx, 16, PAPER)

    # The offer: the card drops 10 below the island, its ring the time it has left.
    if OFFER <= t < NOTE + 0.3:
        a = ease(ramp(t, OFFER, OFFER + 0.35)) * (1 - ease(ramp(t, CLICK + 0.1, NOTE + 0.25)))
        if a > 0:
            drop = (1 - a) * -14
            l, top = cx - CARD_W / 2, 42 + drop
            box = (l, top, l + CARD_W, top + CARD_H)
            shadowed(img, box, 16, a)
            layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
            ld = ImageDraw.Draw(layer)
            ld.rounded_rectangle(P(*box), radius=16 * S, fill=PAPER + (255,))
            # the app's mark, the title, the ring with ✕
            camera(ld, l + 25, top + 26, WHITE)
            text(ld, (l + 42, top + 26), "Call on Zoom", font(13.5, "Semibold"), WHITE, "lm")
            rx, ry = l + CARD_W - 12 - 10, top + 26
            ld.ellipse(P(rx - 10, ry - 10, rx + 10, ry + 10), outline=(255, 255, 255, 56), width=int(1.5 * S))
            left = 1 - clamp((t - OFFER) / 12)
            ld.arc(P(rx - 9.25, ry - 9.25, rx + 9.25, ry + 9.25), -90, -90 + 360 * left, fill=(255, 255, 255, 200), width=int(1.5 * S))
            ld.line(P(rx - 3, ry - 3, rx + 3, ry + 3), fill=WHITE, width=int(1.5 * S))
            ld.line(P(rx - 3, ry + 3, rx + 3, ry - 3), fill=WHITE, width=int(1.5 * S))
            text(ld, (l + 16, top + 46), "Take notes of it on this Mac?", font(13), (255, 255, 255, 153))
            # the answer
            pressed = CLICK <= t < CLICK + 0.18
            label, key = "Take notes", "⌥M"
            fl, fk = font(13, "Semibold"), font(13, "Heavy")
            bw = width(label, fl) + 6 + width(key, fk) + 28
            bx1, by0 = l + CARD_W - 12, top + CARD_H - 14 - 30
            inset = 1.5 if pressed else 0
            ld.rounded_rectangle(P(bx1 - bw + inset, by0 + inset, bx1 - inset, by0 + 30 - inset), radius=15 * S,
                                 fill=mix(LIGHT, (210, 208, 200), 1 if pressed else 0) + (255,))
            text(ld, (bx1 - bw + 14, by0 + 15), label, fl, (0, 0, 0, 255), "lm")
            text(ld, (bx1 - 14, by0 + 15), key, fk, (0, 0, 0, 140), "rm")
            layer.putalpha(Image.eval(layer.getchannel("A"), lambda v: int(v * a)))
            img.alpha_composite(layer)
            d = ImageDraw.Draw(img)
            global BUTTON
            BUTTON = (bx1 - bw / 2, by0 + 17)

    # The saved note: a toast under the island.
    if t >= SAVED:
        a = ease(ramp(t, SAVED, SAVED + 0.35)) * (1 - ease(ramp(t, FADE - 0.4, FADE)))
        if a > 0:
            s1, s2 = "Note saved · 412 words", "Open"
            f1, f2 = font(13, "Medium"), font(13, "Semibold")
            w = 16 + width(s1, f1) + 12 + width(s2, f2) + 24 + 6
            l, top = cx - w / 2, 42 + (1 - a) * -10
            box = (l, top, l + w, top + 36)
            shadowed(img, box, 18, a)
            layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
            ld = ImageDraw.Draw(layer)
            ld.rounded_rectangle(P(*box), radius=18 * S, fill=PAPER + (255,))
            text(ld, (l + 16, top + 18), s1, f1, WHITE, "lm")
            ow = width(s2, f2) + 24
            ld.rounded_rectangle(P(l + w - 6 - ow, top + 6, l + w - 6, top + 30), radius=12 * S, fill=LIGHT + (255,))
            text(ld, (l + w - 6 - ow / 2, top + 18), s2, f2, (0, 0, 0, 255), "mm")
            layer.putalpha(Image.eval(layer.getchannel("A"), lambda v: int(v * a)))
            img.alpha_composite(layer)
            d = ImageDraw.Draw(img)

    # The pointer goes to the answer.
    if POINT_FROM <= t < NOTE + 0.6:
        start = (W / 2 + 230, 290)
        end = BUTTON if "BUTTON" in globals() else (W / 2 + 100, 150)
        k = ease(ramp(t, POINT_FROM, POINT_TO))
        x = start[0] + (end[0] - start[0]) * k
        y = start[1] + (end[1] - start[1]) * k - math.sin(k * math.pi) * 20
        pointer(img, x, y, CLICK <= t < CLICK + 0.18)
        d = ImageDraw.Draw(img)

    # The caption: which step, and what happens in it.
    d.rectangle(P(0, stage_h, W, H), fill=(214, 212, 206))
    current = max(i for i, s in enumerate(STEPS) if t >= s[0])
    _, title, line = STEPS[current]
    ca = ease(ramp(t, STEPS[current][0], STEPS[current][0] + 0.3))
    if t > FADE - 0.4: ca = 1 - ease(ramp(t, FADE - 0.4, FADE))
    base = (214, 212, 206)
    text(d, (24, stage_h + 23), f"{current + 1}", font(13, "Bold"), mix(base, MUTED, ca), "lm")
    text(d, (44, stage_h + 23), title, font(15, "Semibold"), mix(base, INK, ca), "lm")
    text(d, (44, stage_h + 46), line, font(13), mix(base, MUTED, ca), "lm")
    for i in range(4):
        dx = W - 24 - (3 - i) * 16
        fill = INK if i == current else (180, 178, 172)
        d.ellipse(P(dx - 4, stage_h + 30, dx + 4, stage_h + 38), fill=fill)

    # From the end back to the start, through the empty desk.
    if t > FADE:
        a = ease(ramp(t, FADE, TOTAL))
    return img.resize((W, H), Image.LANCZOS).convert("RGB")

n = int(TOTAL * FPS)
for i in range(n):
    frame(i / FPS).save(f"{OUT}/f{i:04d}.png")
print(n, "frames")

# ffmpeg -framerate 20 -i <frames>/f%04d.png \
#   -vf "split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
#   -loop 0 .github/assets/call.gif
