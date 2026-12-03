"""Icone con lo sfondo del colore dell'app (dal 03/12/2026). Uso: python tools/colora_icona.py — parte dalle icone
con sfondo blu scuro create da genera_icona.py e riscrive assets, Android e iPhone. Da lanciare una volta sola."""
import glob, json, os, re, sys
import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

COLORI = {'tk-acconti': (2, 132, 199), 'tk-clienti': (37, 99, 235), 'tk-ftp': (217, 139, 20), 'tk-iscrizioni': (124, 58, 237),
          'tk-desk': (5, 150, 105), 'tk-foto': (13, 148, 136), 'tk-pdf': (225, 29, 72), 'tk-note': (234, 88, 12)}


SENZA_TK = ('tk-pdf',)  # ha già la scritta PDF
FONT = r"C:\Windows\Fonts\segoeuib.ttf"


def simbolo(im, app, piatto=False):
    """Solo il simbolo (bianco e bollino) con la sua trasparenza, staccato dallo sfondo blu scuro."""
    p = np.array(im.convert("RGBA")).astype(float)
    alfa, p = p[..., 3:], p[..., :3]
    h, w = p.shape[:2]
    B, W = np.median(p[(p.max(2) - p.min(2) > 110) & (alfa[..., 0] > 250)], axis=0), np.full(3, 255.)
    y, x = np.mgrid[0:h, 0:w]
    t, ty = ((x + y) / (w + h - 2))[..., None], (y / (h - 1))[..., None]
    if piatto:
        N = np.broadcast_to(np.array([15., 23., 42.]), p.shape)
    else:
        alto, basso, sx, dx = p[3, w // 2], p[h - 4, w // 2], p[h // 2, 3], p[h // 2, w - 4]
        m = (alto + basso) / 2
        N = alto * (1 - ty) + basso * ty if abs(sx - dx).sum() < 4 else (2 * alto - m) * (1 - t) + (2 * basso - m) * t
    col = np.array(COLORI[app], float)
    u, v, d = B - N, W - N, p - N
    uu, vv, uv, du, dv = (u * u).sum(2), (v * v).sum(2), (u * v).sum(2), (d * u).sum(2), (d * v).sum(2)
    det = uu * vv - uv * uv
    b = np.clip((du * vv - dv * uv) / det, 0, 1)[..., None]
    c = np.clip((dv * uu - du * uv) / det, 0, 1)[..., None]
    s = np.maximum(b + c, 1)
    b, c = b / s, c / s
    b[b < .12] = 0
    c[c < .03] = 0
    tot = b + c
    colore = (b * (W if app == 'tk-desk' else col) + c * W) / np.maximum(tot, 1e-6)
    return Image.fromarray(np.concatenate([np.clip(colore, 0, 255), np.clip(tot * alfa, 0, 255)], 2).astype("uint8"), "RGBA")


def pieno(sim):
    """Sagoma del simbolo coi vuoti interni riempiti (dentro il simbolo il tk non si vede)."""
    q = sim.getchannel("A").resize((256, 256), Image.LANCZOS).point(lambda a: 255 if a > 40 else 0)
    q = q.filter(ImageFilter.MaxFilter(15)).filter(ImageFilter.MinFilter(15))
    f = Image.new("L", (258, 258), 0)
    f.paste(q, (1, 1))
    ImageDraw.floodfill(f, (0, 0), 128)
    f = f.point(lambda a: 0 if a == 128 else 255).crop((1, 1, 257, 257))
    return f.filter(ImageFilter.GaussianBlur(1)).resize(sim.size, Image.LANCZOS)


def ridimensiona(sim, k):
    w = sim.width
    n = round(w * k)
    q, out = sim.resize((n, n), Image.LANCZOS), Image.new("RGBA", sim.size, (0, 0, 0, 0))
    o = (w - n) // 2
    if n <= w:
        out.paste(q, (o, o))
    else:
        out = q.crop((-o, -o, -o + w, -o + w))
    return out


def con_tk(sim, app, corpo):
    """Simbolo con il tk grande in trasparenza dietro."""
    w = sim.width
    if app in SENZA_TK:
        return sim
    m = Image.new("L", sim.size, 0)
    ImageDraw.Draw(m).text((w / 2, w * .51), "tk", font=ImageFont.truetype(FONT, round(w * corpo)), fill=46, anchor="mm")
    if app != "tk-foto":  # la cornice di tk-foto è aperta: il tk si vede anche dentro
        m = ImageChops.multiply(m, ImageChops.invert(pieno(sim)))
    else:
        m = ImageChops.multiply(m, ImageChops.invert(sim.getchannel("A")))
    tk = Image.new("RGBA", sim.size, (255, 255, 255, 0))
    tk.putalpha(m)
    return Image.alpha_composite(tk, sim)


def su_sfondo(dis, app, forma=None):
    w = dis.width
    y, x = np.mgrid[0:w, 0:w]
    t = ((x + y) / (2 * w - 2))[..., None]
    col = np.array(COLORI[app], float)
    out = Image.fromarray(np.clip(col * 1.06 * (1 - t) + col * .78 * t, 0, 255).astype("uint8")).convert("RGBA")
    out.alpha_composite(dis)
    if forma is not None:
        out.putalpha(forma)
    return out


def fai(radice, app):
    j = lambda *a: os.path.join(radice, *a)
    ios = j("ios/Runner/Assets.xcassets/AppIcon.appiconset")
    orig = Image.open(j("assets/icona.png")).convert("RGBA")
    sp = simbolo(Image.open(j("assets/icona-adattiva.png")), app, True)
    if app in ("tk-pdf", "tk-note"):  # dal primo piano: le altre icone hanno margini o angoli vuoti
        si = ridimensiona(sp, 1.3 if app == "tk-pdf" else 1.06)
        sg = ridimensiona(sp, 1.2 if app == "tk-pdf" else 1.0)
    else:
        si = ridimensiona(simbolo(orig, app), .9)
        sg = ridimensiona(simbolo(Image.open(ios + "/Icon-App-1024x1024@1x.png"), app), .88)
    intera = su_sfondo(con_tk(si, app, .82), app, orig.getchannel("A"))
    primo = con_tk(sp, app, .66)
    g = su_sfondo(con_tk(sg, app, .84), app).convert("RGB")
    intera.save(j("assets/icona.png"), optimize=True)
    primo.save(j("assets/icona-adattiva.png"), optimize=True)
    res = j("android/app/src/main/res")
    for f in glob.glob(res + "/mipmap-*/ic_launcher.png"):
        intera.resize(Image.open(f).size, Image.LANCZOS).save(f, optimize=True)
    for f in glob.glob(res + "/drawable-*/ic_launcher_foreground.png"):
        primo.resize(Image.open(f).size, Image.LANCZOS).save(f, optimize=True)
    esa = "#%02X%02X%02X" % tuple(int(k * .88) for k in COLORI[app])
    for f in [res + "/values/colors.xml", j("pubspec.yaml")]:
        s = open(f, encoding="utf-8", newline="").read()
        if f.endswith("xml"):
            s2 = re.sub(r'(ic_launcher_background">)#\w+', lambda m: m[1] + esa, s)
        else:
            s2 = re.sub(r"(adaptive_icon_background:\s*[^#\n]*)#\w+", lambda m: m[1] + esa, s)
        assert s != s2, f
        open(f, "w", encoding="utf-8", newline="").write(s2)
    for i in json.load(open(ios + "/Contents.json"))["images"]:
        if i.get("filename"):
            l = round(float(i["size"].split("x")[0]) * int(i["scale"][0]))
            g.resize((l, l), Image.LANCZOS).save(os.path.join(ios, i["filename"]), optimize=True)
    return intera, primo, g


if __name__ == "__main__":
    radice = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    fai(radice, re.sub(r"-app$", "", os.path.basename(radice)))
