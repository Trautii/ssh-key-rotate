"""Builds hero.svg and overlap.svg. Needs fonttools and the Fira Sans Compressed fonts (OFL).

Text is converted to outlines, because GitHub shows SVGs without access to web fonts.
"""
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

FONTS = Path("/usr/share/fonts/TTF")
OUT = Path(__file__).parent

ENAMEL, DEEP, STEEL = "#0B5563", "#073B46", "#2F7C8A"
BRASS, BRASS_DARK = "#F2B632", "#B97F0E"  # the new key, everywhere
NICKEL, NICKEL_DARK = "#A9BDC3", "#6F888F"  # the old key, everywhere
PIN, WHITE = "#EE6A4D", "#F3FAFA"

fonts = {}


def text(s, x, y, size, fill=WHITE, weight="Medium", anchor="start"):
    if weight not in fonts:
        fonts[weight] = TTFont(FONTS / f"FiraSansCompressed-{weight}.ttf")
    font = fonts[weight]
    glyphs, cmap, k = font.getGlyphSet(), font.getBestCmap(), size / font["head"].unitsPerEm
    names = [cmap[ord(c)] for c in s]
    width = sum(glyphs[n].width for n in names) * k
    x -= {"start": 0, "middle": width / 2, "end": width}[anchor]
    pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.1f}".rstrip("0").rstrip("."))
    for n in names:
        glyphs[n].draw(TransformPen(pen, (k, 0, 0, -k, x, y)))
        x += glyphs[n].width * k
    return f'<path fill="{fill}" d="{pen.getCommands()}"/>'


def svg(name, w, h, label, body, style=""):
    (OUT / name).write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" role="img" aria-label="{label}">'
        f"<style>{style}</style><clipPath id='c'><rect width='{w}' height='{h}' rx='18'/></clipPath>"
        f'<g clip-path="url(#c)"><rect width="{w}" height="{h}" fill="{ENAMEL}"/>{"".join(body)}</g></svg>\n'
    )


def lerp(points, x):
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        if x0 <= x <= x1:
            return y0 + (y1 - y0) * (x - x0) / (x1 - x0 or 1)
    return None


def hero():
    w, h = 1200, 540
    shear, top, floor, bottom = 318, 222, 432, 446
    pins = [566 + 78 * i for i in range(7)]
    cuts = [382, 402, 364, 410, 376, 396, 370]  # height of the blade under each pin
    left, tip = 470, pins[-1] + 62

    blade = [(left, 352)]
    for x, y in zip(pins, cuts):
        blade += [(x - 28, 356), (x - 9, y), (x + 9, y), (x + 28, 356)]
    blade += [(tip - 26, 366), (tip, floor - 4)]

    def pin_height(x, offset):
        """Lowest point of a pin at x while the key is shifted by offset."""
        hits = [lerp(blade, x - offset + d) for d in (-7, 0, 7)]
        return min([y for y in hits if y is not None], default=floor)

    # The key slides in once, every pin rides over its teeth and stops at the shear line.
    steps, start, moves = 90, -700, []
    for i in range(steps + 1):
        t = i / steps
        moves.append(start * (1 - (t * t * (3 - 2 * t))))

    def frames(name, values):
        stops = "".join(f"{100 * i / steps:.1f}%{{transform:{v}}}" for i, v in enumerate(values))
        return f"@keyframes {name}{{{stops}}}"

    css, body = [frames("key", [f"translateX({m:.1f}px)" for m in moves])], []

    body.append(f'<path fill="{STEEL}" d="M{left} 200H{w}V{h}H{left}Z"/>')
    body.append(f'<path fill="{DEEP}" d="M{left} {shear}H1136V{bottom + 24}H{left}Z" opacity=".55"/>')
    body.append(f'<path fill="{DEEP}" d="M{left} 346H1096V{bottom}H{left}Z"/>')
    for x in pins:
        body.append(f'<path fill="{DEEP}" d="M{x - 19} {top}H{x + 19}V{floor}H{x - 19}Z"/>')

    outline = "L".join(f"{x} {y}" for x, y in blade)
    body.append(
        f'<g class="key"><path fill="{BRASS}" d="M{left - 40} 352L{outline}L{tip - 22} {bottom - 4}H{left - 40}Z"/>'
        f'<path fill="{BRASS_DARK}" d="M{left - 40} 420H{tip - 12}V427H{left - 40}Z"/>'
        f'<path fill="{BRASS}" fill-rule="evenodd" d="M430 334C400 306 352 290 296 290C196 290 128 334 128 397'
        f'S196 504 296 504C352 504 400 488 430 460ZM226 361a36 36 0 1 0 .1 0Z"/>'
        f'<path fill="{BRASS_DARK}" d="M430 334h14v126h-14Z"/></g>'
    )

    for i, (x, y) in enumerate(zip(pins, cuts)):
        drop = [pin_height(x, m) - y for m in moves]
        rest = shear - 44 - top
        css.append(frames(f"p{i}", [f"translateY({d:.1f}px)" for d in drop]))
        css.append(frames(f"s{i}", [f"scaleY({(rest + d) / rest:.3f})" for d in drop]))
        css.append(f".s{i}{{transform-origin:{x}px {top}px}}")
        coil = "".join(f"L{x + (13 if n % 2 else -13)} {top + rest * n / 8:.1f}" for n in range(1, 8))
        body.append(
            f'<path class="a s{i}" fill="none" stroke="{NICKEL}" stroke-width="4" stroke-linejoin="round" '
            f'd="M{x} {top}{coil}L{x} {top + rest}"/>'
            f'<g class="a p{i}"><path fill="{WHITE}" d="M{x - 16} {shear - 44}h32v43h-32Z"/>'
            f'<path fill="{PIN}" d="M{x - 16} {shear + 1}h32V{y - 9}L{x + 7} {y}h-14L{x - 16} {y - 9}Z"/></g>'
        )

    body.append(f'<path class="line" stroke="{BRASS}" stroke-width="5" d="M{left} {shear}H{w}"/>')
    body.append(text("ssh-key-rotate", 56, 128, 126, weight="Heavy"))
    for i, line in enumerate(("Put a new SSH key on every", "server, retire the old one, and", "never lock yourself out.")):
        body.append(text(line, 844, 64 + 34 * i, 28))

    names = "".join(f".p{i}{{animation-name:p{i}}}.s{i}{{animation-name:s{i}}}" for i in range(len(pins)))
    css.append(
        "@keyframes line{from{opacity:.15}to{opacity:1}}"
        "@media (prefers-reduced-motion:no-preference){"
        ".key,.a{animation-duration:3.2s;animation-delay:.5s;animation-timing-function:linear;animation-fill-mode:both}"
        f".key{{animation-name:key}}{names}.line{{animation:line .35s 3.7s both}}}}"
    )
    svg("hero.svg", w, h, "A brass key slides into a cutaway lock and lifts every pin to the shear line", body, "".join(css))


def overlap():
    w, h = 1200, 560
    add, test, confirm, switch, remove = 262, 420, 590, 760, 930
    body = [f'<path fill="{DEEP}" d="M{add} 120H{remove}V404H{add}Z" opacity=".6"/>']

    for x, label in ((add, "Add"), (test, "Test"), (confirm, "You confirm"), (switch, "Switch"), (remove, "Remove")):
        strong = x == confirm
        body.append(text(label, x, 62, 34, weight="Heavy" if strong else "Medium", anchor="middle"))
        body.append(
            f'<path stroke="{WHITE}" stroke-width="{4 if strong else 2}" d="M{x} 82V{h if strong else 404}"'
            f'{"" if strong else " opacity=\'.35\'"}/>'
        )

    def teeth(x0, x1, y, depth):
        """Cut edge of a blade between x0 and x1."""
        d, x, i, step = "", x0, 0, 1 if x1 > x0 else -1
        cuts = (16, 30, 10, 26, 20, 34, 12, 28)
        while (x1 - x - 80 * step) * step > 0:
            c = cuts[i % len(cuts)] * depth
            d += f"L{x + 22 * step} {y}L{x + 38 * step} {y + c}L{x + 52 * step} {y + c}L{x + 68 * step} {y}"
            x, i = x + 76 * step, i + 1
        return d

    # Time runs left to right: the old key ends at "Remove", the new one begins at "Add".
    body.append(
        f'<path fill="{NICKEL}" fill-rule="evenodd" d="M176 156{teeth(176, remove, 156, 1)}L{remove - 26} 156L{remove} 212L{remove - 20} 232'
        f'H176C158 250 134 260 108 260C68 260 40 232 40 194S68 128 108 128C134 128 158 138 176 156ZM82 176a18 18 0 1 0 .1 0Z"/>'
        f'<path fill="{NICKEL_DARK}" d="M176 212H{remove - 6}V217H176Z"/>'
    )
    body.append(
        f'<path fill="{BRASS}" fill-rule="evenodd" d="M1024 292{teeth(1024, add, 292, 1)}L{add + 26} 292L{add} 348L{add + 20} 368'
        f'H1024C1042 386 1066 396 1092 396C1132 396 1160 368 1160 330S1132 264 1092 264C1066 264 1042 274 1024 292ZM1118 312a18 18 0 1 0 .1 0Z"/>'
        f'<path fill="{BRASS_DARK}" d="M1024 348H{add + 6}V353H1024Z"/>'
    )
    body.append(text("Old key", 186, 206, 25, DEEP, "Heavy"))
    body.append(text("New key", 1014, 342, 25, DEEP, "Heavy", "end"))
    body.append(f'<path fill="#084451" d="M{confirm - 178} 236h356v50h-356Z"/>')  # interrupts the lines behind the text
    body.append(text("Both keys open every server", confirm, 268, 29, anchor="middle"))

    body.append(text("Something fails here?", confirm - 34, 460, 32, weight="Heavy", anchor="end"))
    body.append(text("The old key still works everywhere.", confirm - 34, 502, 29, anchor="end"))
    body.append(text("Something fails here?", confirm + 34, 460, 32, weight="Heavy"))
    body.append(text("The new key already works everywhere.", confirm + 34, 502, 29))
    svg("overlap.svg", w, h, "Timeline: the new key is added and tested before the old key is removed", body)


hero()
overlap()
