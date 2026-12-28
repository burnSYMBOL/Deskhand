#!/usr/bin/env python3
"""Draws the moving pictures of the readme into docs/. They stand still for people who asked their system for less motion."""
import math, os, random
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
B, L, D, S = "#0B5CFF", "#6EA8FF", "#0A1020", "#8EA0BF"
FONT = 'text{font-family:Inter,-apple-system,"Segoe UI",Roboto,Helvetica,Arial,sans-serif}'
CALM = "@media(prefers-reduced-motion:reduce){*{animation:none!important}}"
DEFS = f'''<defs><linearGradient id="bg" x2="1" y2="1"><stop stop-color="#111B33"/><stop offset="1" stop-color="{D}"/></linearGradient>
<linearGradient id="wall" x2="1" y2="1"><stop stop-color="#1A4FC4"/><stop offset=".55" stop-color="#3B2FA8"/><stop offset="1" stop-color="#101B45"/></linearGradient>
<linearGradient id="glass" x2="0" y2="1"><stop stop-color="#3A3C42"/><stop offset=".12" stop-color="#1B1C20"/><stop offset="1" stop-color="#050506"/></linearGradient>
<radialGradient id="glow"><stop stop-color="{B}" stop-opacity=".5"/><stop offset="1" stop-color="{B}" stop-opacity="0"/></radialGradient></defs>'''
def save(name, w, h, label, css, body):
    s = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" role="img" aria-label="{label}"><style>{FONT}{css}{CALM}</style>{DEFS}{body}</svg>'
    open(os.path.join(OUT, name), "w").write(s)
def frames(name, stops): return f"@keyframes {name}{{" + "".join(f"{p}%{{{c}}}" for p, c in stops) + "}"

def window(id, places, dur, tint):
    """A window that goes from place to place. places: [(percent, x, y, w, h)]; it rests until the next one."""
    move, size, bar = [], [], []
    for i, (p, x, y, w, h) in enumerate(places):
        until = places[i + 1][0] - 5 if i + 1 < len(places) else 100
        for q in (p, until): move.append((q, f"transform:translate({x}px,{y}px)")); size.append((q, f"width:{w}px;height:{h}px")); bar.append((q, f"width:{w}px"))
    p, x, y, w, h = places[1]
    css = frames(id + "m", move) + frames(id + "s", size) + frames(id + "b", bar) + "".join(f".{id}{k}{{animation:{id}{k} {dur}s cubic-bezier(.3,.9,.3,1) infinite}}" for k in "msb")
    css += f".{id}m{{transform:translate({x}px,{y}px)}}.{id}s{{width:{w}px;height:{h}px}}.{id}b{{width:{w}px}}"
    lines = "".join(f'<rect x="14" y="{34 + i * 13}" width="{n}" height="5" rx="2.5" fill="#C9D3E6"/>' for i, n in enumerate((92, 108, 70)))
    body = f'<g class="{id}m"><rect class="{id}s" rx="9" fill="#F7F9FD" stroke="#0A1020" stroke-opacity=".35"/><rect class="{id}b" height="20" rx="9" fill="{tint}"/><circle cx="13" cy="10" r="3.4" fill="#FF5F57"/><circle cx="24" cy="10" r="3.4" fill="#FEBC2E"/><circle cx="35" cy="10" r="3.4" fill="#28C840"/><rect x="14" y="30" width="0" height="0"/>{lines}</g>'
    return css, body

def screen(x, y, w, h, inner):
    dock = "".join(f'<rect x="{w/2 - 62 + i*21}" y="{h - 21}" width="15" height="15" rx="4" fill="{c}"/>' for i, c in enumerate(("#6EA8FF", "#F5A524", "#43C59E", "#F0657A", "#B58BFF", "#E8EDF7")))
    return f'<g transform="translate({x},{y})"><rect x="-10" y="-10" width="{w+20}" height="{h+20}" rx="20" fill="#05080F" stroke="#2A3857"/><rect width="{w}" height="{h}" rx="11" fill="url(#wall)"/><path d="M0 11a11 11 0 0 1 11-11h{w-22}a11 11 0 0 1 11 11v5H0z" fill="#000"/><rect x="{w/2-70}" y="{h-25}" width="136" height="23" rx="8" fill="#fff" opacity=".18"/>{dock}{inner}</g>'

def fingers(id, steps, dur, x, y):
    """Two fingertips that swipe. steps: [(percent, dx, dy)]"""
    f = [(0, "opacity:0;transform:none")]
    for p, dx, dy in steps: f += [(p - 6, "opacity:0;transform:none"), (p - 4.5, "opacity:1;transform:none"), (p + 1, f"opacity:1;transform:translate({dx}px,{dy}px)"), (p + 3, f"opacity:0;transform:translate({dx}px,{dy}px)"), (p + 3.1, "opacity:0;transform:none")]
    f.append((100, "opacity:0;transform:none"))
    tip = "".join(f'<circle cx="{x + a}" cy="{y}" r="11" fill="#fff" fill-opacity=".85" stroke="{B}" stroke-width="3"/>' for a in (-14, 14))
    return frames(id, f) + f".{id}{{animation:{id} {dur}s ease-in-out infinite;opacity:0}}", f'<g class="{id}">{tip}</g>'

# ---- Banner ----
random.seed(7); W, H = 470, 290
c1, w1 = window("a", [(0, 44, 60, 210, 140), (14, 6, 22, 226, 236), (46, 6, 22, 226, 236), (62, 6, 22, 458, 236), (82, 44, 60, 210, 140)], 14, "#CFE0FF")
c2, w2 = window("c", [(0, 210, 100, 200, 130), (30, 238, 22, 226, 236), (62, 238, 22, 226, 236), (82, 210, 100, 200, 130)], 14, "#FFE2B8")
stars = "".join(f'<circle class="d" cx="{random.randint(20,1180)}" cy="{random.randint(16,444)}" r="{random.uniform(.8,2):.1f}" fill="{random.choice((L,"#fff","#F5A524","#B58BFF"))}" style="animation-delay:-{random.uniform(0,5):.1f}s"/>' for _ in range(46))
chips = "".join(f'<g class="t" style="animation-delay:{.7+i*.13:.2f}s"><g transform="translate({x},318)"><rect width="{w}" height="34" rx="17" fill="{B}" fill-opacity=".18" stroke="{L}" stroke-opacity=".45"/><text x="{w/2}" y="22.5" text-anchor="middle" font-size="15" font-weight="600" fill="#D7E5FF">{t}</text></g></g>' for i, (x, w, t) in enumerate(((72, 98, "Windows"), (180, 92, "Scrolling"), (282, 60, "Text"), (352, 86, "Internet"))))
save("banner.svg", 1200, 460, "Deskhand: a helping hand for your windows, your text and your internet",
 "@keyframes tw{50%{opacity:.1}}@keyframes up{from{transform:translateY(22px);opacity:0}to{transform:none;opacity:1}}@keyframes grow{from{transform:scaleX(0)}to{transform:none}}@keyframes fl{50%{transform:translateY(-9px)}}@keyframes gl{50%{opacity:.55}}.d{animation:tw 5s ease-in-out infinite}.t{animation:up .9s ease-out both}.l{transform-origin:72px 0;animation:grow 1.2s .2s ease-out both}.f{animation:fl 8s ease-in-out infinite}.g{animation:gl 6s ease-in-out infinite}" + c1 + c2,
 f'<rect width="1200" height="460" rx="26" fill="url(#bg)"/>{stars}<ellipse class="g" cx="880" cy="235" rx="380" ry="250" fill="url(#glow)"/><g class="f">{screen(650, 84, W, H, w2 + w1)}</g>'
 f'<g class="t"><text x="68" y="176" font-size="88" font-weight="800" letter-spacing="-3" fill="#fff">Deskhand</text></g><rect class="l" x="72" y="200" width="150" height="7" rx="3.5" fill="{B}"/><g class="t" style="animation-delay:.3s"><text x="72" y="250" font-size="25" font-weight="500" fill="#C7D5EF">One small app instead of a dozen.</text><text x="72" y="283" font-size="19" fill="{S}">For Mac and Windows. It sleeps until you need it.</text></g>{chips}')

# ---- Divider ----
cols = [B, L, "#B58BFF", "#F0657A", "#F5A524", "#43C59E"]
bars = "".join(f'<circle cx="{6+i*18}" cy="13" r="3.6" fill="{cols[int(i/67*len(cols))]}" style="animation-delay:-{i*.09:.2f}s"/>' for i in range(67))
save("line.svg", 1200, 26, "", "@keyframes w{0%,100%{transform:translateY(-6px);opacity:.35}50%{transform:translateY(6px);opacity:1}}circle{animation:w 3s ease-in-out infinite}", bars)

# ---- Swiping windows ----
c, w = window("a", [(0, 120, 80, 250, 160), (14, 6, 22, 548, 266), (34, 120, 80, 250, 160), (54, 6, 22, 272, 266), (74, 282, 22, 272, 266), (94, 120, 80, 250, 160)], 15, "#CFE0FF")
f1, g1 = fingers("fa", [(13, 0, -46), (33, 0, 46), (53, -60, 0), (73, 60, 0), (93, 0, 46)], 15, 860, 190)
words = [(9, 28, "Up", "fills the screen, the Dock stays"), (29, 48, "Down", "puts it back"), (49, 68, "Left", "takes the left half"), (69, 88, "Right", "takes the right half")]
cw = "".join(frames(f"k{i}", [(0, "opacity:0"), (a, "opacity:0"), (a + 3, "opacity:1"), (b - 2, "opacity:1"), (b, "opacity:0"), (100, "opacity:0")]) + f".k{i}{{animation:k{i} 15s linear infinite;opacity:{1 if i == 0 else 0}}}" for i, (a, b, _, _) in enumerate(words))
tw = "".join(f'<g class="k{i}"><text x="860" y="342" text-anchor="middle" font-size="30" font-weight="700" fill="#fff">{a}</text><text x="860" y="372" text-anchor="middle" font-size="18" fill="{S}">{b}</text></g>' for i, (_, _, a, b) in enumerate(words))
save("swipe.svg", 1100, 420, "Two fingers on a title bar: up fills the screen, down puts it back, left and right take half", c + f1 + cw,
 f'<rect width="1100" height="420" rx="22" fill="url(#bg)"/>{screen(56, 48, 560, 320, w)}<rect x="720" y="82" width="280" height="206" rx="22" fill="#1B2744" stroke="#34466E"/><path d="M740 262h240" stroke="#34466E"/>{g1}{tw}')

# ---- The bar beside selected text ----
def btn(x, wd, t, hot="no"): return f'<g transform="translate({x},0)"><rect class="{hot}" width="{wd}" height="52" fill="{B}" opacity="0"/><text x="{wd/2}" y="33" text-anchor="middle" font-size="20" font-weight="600" fill="#fff">{t}</text></g><path d="M{x+wd} 9v34" stroke="#fff" stroke-opacity=".2"/>'
css = (frames("sel", [(0, "transform:scaleX(0)"), (8, "transform:scaleX(0)"), (22, "transform:none"), (72, "transform:none"), (74, "transform:scaleX(0)"), (100, "transform:scaleX(0)")])
 + frames("pop", [(0, "opacity:0;transform:translateY(14px) scale(.92)"), (24, "opacity:0;transform:translateY(14px) scale(.92)"), (28, "opacity:1;transform:none"), (66, "opacity:1;transform:none"), (70, "opacity:0;transform:scale(.96)"), (100, "opacity:0;transform:scale(.96)")])
 + frames("cur", [(0, "transform:translate(300px,232px)"), (8, "transform:translate(300px,232px)"), (22, "transform:translate(610px,232px)"), (32, "transform:translate(610px,232px)"), (40, "transform:translate(486px,126px)"), (48, "transform:translate(486px,126px)"), (54, "transform:translate(396px,126px)"), (61, "transform:translate(396px,126px)"), (63, "transform:translate(396px,126px) scale(.84)"), (65, "transform:translate(396px,126px)"), (88, "transform:translate(300px,232px)"), (100, "transform:translate(300px,232px)")])
 + frames("h1", [(0, "opacity:0"), (38, "opacity:0"), (40, "opacity:1"), (50, "opacity:1"), (52, "opacity:0"), (100, "opacity:0")]) + frames("h2", [(0, "opacity:0"), (51, "opacity:0"), (53, "opacity:1"), (68, "opacity:1"), (70, "opacity:0"), (100, "opacity:0")])
 + frames("ok", [(0, "opacity:0"), (66, "opacity:0"), (69, "opacity:1"), (84, "opacity:1"), (88, "opacity:0"), (100, "opacity:0")])
 + ".sel{transform-origin:300px 0;animation:sel 9s ease-in-out infinite}.pop{transform-origin:240px 50px;animation:pop 9s ease-out infinite}.cur{transform:translate(396px,126px);animation:cur 9s ease-in-out infinite}.h1{animation:h1 9s linear infinite}.h2{opacity:1;animation:h2 9s linear infinite}.ok{opacity:0;animation:ok 9s linear infinite}")
bar = f'<g transform="translate(276,96)"><g class="pop"><clipPath id="r"><rect width="482" height="52" rx="13"/></clipPath><rect width="482" height="52" rx="13" fill="url(#glass)" stroke="#fff" stroke-opacity=".18"/><path d="M170 52l12 11 12-11z" fill="#050506"/><g clip-path="url(#r)">{btn(0, 74, "Cut")}{btn(74, 90, "Copy", "h2")}{btn(164, 92, "Paste", "h1")}{btn(256, 104, "Search")}{btn(360, 122, "Translate")}</g></g></g>'
save("text.svg", 1100, 330, "Select a word and a small black bar offers cut, copy, paste, search and translate", css,
 f'<rect width="1100" height="330" rx="22" fill="url(#bg)"/><rect x="90" y="52" width="920" height="226" rx="16" fill="#F7F9FD"/><rect class="sel" x="300" y="196" width="310" height="38" rx="5" fill="#A9C8FF"/><text x="135" y="223" font-size="25" fill="#1A2336" textLength="156">She kept all</text><g font-size="25" fill="#1A2336"><text x="304" y="223" textLength="302">the lanterns on the porch</text><text x="617" y="223" textLength="200">lit until morning.</text></g>{bar}<g class="ok"><rect x="478" y="96" width="126" height="40" rx="20" fill="#1E9E6A"/><text x="541" y="122" text-anchor="middle" font-size="18" font-weight="600" fill="#fff">Copied</text></g><g class="cur"><path d="M0 0v24l6-5 4 10 5-2-4-10h8z" fill="#0A1020" stroke="#fff" stroke-width="1.8" stroke-linejoin="round"/></g>')

# ---- Asking first ----
T = 10
css = (frames("stop", [(0, "opacity:0;transform:none"), (6, "opacity:1;transform:none"), (16, "opacity:1;transform:translateX(238px)"), (18, "opacity:0;transform:translateX(226px)"), (100, "opacity:0;transform:none")])
 + frames("wall", [(0, "opacity:1;transform:none"), (62, "opacity:1;transform:none"), (67, "opacity:0;transform:translateY(-70px)"), (96, "opacity:0;transform:translateY(-70px)"), (100, "opacity:1;transform:none")])
 + frames("card", [(0, "opacity:0;transform:translateY(26px)"), (17, "opacity:0;transform:translateY(26px)"), (23, "opacity:1;transform:none"), (60, "opacity:1;transform:none"), (65, "opacity:0;transform:translateY(26px)"), (100, "opacity:0;transform:translateY(26px)")])
 + frames("go", [(0, "opacity:0;transform:none"), (66, "opacity:0;transform:none"), (68, "opacity:1;transform:none"), (80, "opacity:1;transform:translateX(560px)"), (82, "opacity:0;transform:translateX(560px)"), (100, "opacity:0;transform:none")])
 + frames("hand", [(0, "opacity:0;transform:translate(960px,330px)"), (30, "opacity:0;transform:translate(960px,330px)"), (36, "opacity:1;transform:translate(960px,330px)"), (50, "opacity:1;transform:translate(708px,322px)"), (56, "opacity:1;transform:translate(708px,322px)"), (58, "opacity:1;transform:translate(708px,322px) scale(.82)"), (60, "opacity:1;transform:translate(708px,322px)"), (68, "opacity:0;transform:translate(800px,340px)"), (100, "opacity:0;transform:translate(960px,330px)")])
 + frames("glb", [(0, "opacity:.35"), (76, "opacity:.35"), (80, "opacity:1"), (94, "opacity:1"), (100, "opacity:.35")])
 + "".join(f".{n}{{animation:{n} {T}s ease-in-out infinite}}" for n in ("stop", "wall", "card", "go", "hand", "glb")) + ".stop,.go,.hand{opacity:0}")
dots = lambda k, n, col, gap: "".join(f'<circle class="{k}" cx="262" cy="112" r="6" fill="{col}" style="animation-delay:{i*gap:.2f}s"/>' for i in range(n))
save("ask.svg", 1100, 400, "A new app tries to go online, is held back, and Deskhand asks whether to allow it", css,
 f'<rect width="1100" height="400" rx="22" fill="url(#bg)"/><path d="M262 112H838" stroke="#34466E" stroke-width="3" stroke-dasharray="4 10" stroke-linecap="round"/><rect x="170" y="70" width="84" height="84" rx="20" fill="#F5A524"/><text x="212" y="128" text-anchor="middle" font-size="44" font-weight="700" fill="#fff">N</text><text x="212" y="184" text-anchor="middle" font-size="18" fill="{S}">New app</text>'
 f'<g class="glb"><circle cx="888" cy="112" r="44" fill="{B}"/><g fill="none" stroke="#fff" stroke-width="3"><circle cx="888" cy="112" r="23"/><ellipse cx="888" cy="112" rx="10" ry="23"/><path d="M865 112h46"/></g></g><text x="888" y="184" text-anchor="middle" font-size="18" fill="{S}">Internet</text>{dots("stop", 4, "#F5A524", .35)}{dots("go", 6, L, .22)}<g class="wall"><rect x="512" y="66" width="12" height="92" rx="6" fill="#E5484D"/></g>'
 f'<g transform="translate(338,204)"><g class="card"><rect width="424" height="150" rx="16" fill="#F7F9FD"/><rect x="20" y="20" width="48" height="48" rx="12" fill="#F5A524"/><text x="44" y="53" text-anchor="middle" font-size="26" font-weight="700" fill="#fff">N</text><text x="84" y="42" font-size="19" font-weight="700" fill="#141B2B">New app wants to go online</text><text x="84" y="64" font-size="14.5" fill="#A05A00">No known maker</text><rect x="188" y="94" width="122" height="38" rx="9" fill="#E3E8F2"/><text x="249" y="118" text-anchor="middle" font-size="15.5" font-weight="600" fill="#141B2B">Keep offline</text><rect x="320" y="94" width="84" height="38" rx="9" fill="{B}"/><text x="362" y="118" text-anchor="middle" font-size="15.5" font-weight="600" fill="#fff">Allow</text></g></g><g class="hand"><path d="M0 0v24l6-5 4 10 5-2-4-10h8z" fill="#0A1020" stroke="#fff" stroke-width="1.8" stroke-linejoin="round"/></g>')
