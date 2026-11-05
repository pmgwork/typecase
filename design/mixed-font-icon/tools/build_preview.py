"""Mixed Font アイコン案の SVG と、比較用の自己完結 HTML を書き出す。

    python3 design/mixed-font-icon/tools/build_preview.py

座標は 20 × 20 pt（SidebarIcon の枠、16 pt regular の記号が収まる大きさ）で、1 単位 = 1 pt。
線幅は SF Symbols の 16 pt regular を実測した 1.5 pt、端部と角はどちらも丸。
textformat の実測（字高 y 4.5–16、左右 1–19、視覚中心およそ (10, 10.25)）に合わせ、
字の上端の中心線を y 5.25、ベースラインの中心線を y 15.25 に置く。

書き出すもの
  - design/mixed-font-icon/<id>.svg       各案の単色 SVG（currentColor）
  - design/mixed-font-icon/preview.html   実寸・拡大・明暗背景の比較ページ（SF Symbols の PNG を埋め込む）
SF Symbols の参照画像は render_sf_reference.swift で先に書き出しておく。
"""

import base64
import html
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REFERENCE = ROOT / "reference"
STROKE = 1.5

# ア（片仮名）: 横画から左下へ折れる 1 画目と、横画の下から左下へ払う 2 画目。
KANA_A = (
    '<path d="M2.5 5.25H10.5C10.15 6.75 9.35 7.85 8.05 8.85"/>'
    '<path d="M6.5 7.45C6.5 11.15 5.4 13.75 2.6 15.4"/>'
)
# a（二階建て）: textformat の a と同じく字高の約 7 割の x ハイト。
LATIN_A = (
    '<path d="M12.6 9.95C13 9.25 13.8 8.9 14.85 8.9C16.4 8.9 17.25 9.75 17.25 11.2V15.25"/>'
    '<path d="M17.25 12.15H15C13.3 12.15 12.35 12.85 12.35 13.9C12.35 14.85 13.05 15.45 14.15 15.45'
    'C15.75 15.45 17.25 14.5 17.25 13"/>'
)

CONCEPTS = [
    {
        "id": "mixed-a-kana-latin",
        "label": "A案 アa（並置）",
        "summary": "片仮名のアと欧文の a を、textformat（Aa）と同じ骨格で並べる。",
        "pros": "All Fonts の textformat と兄弟に見え、16 pt でも 12 pt でも潰れにくい。和文と欧文の組み合わせが字そのもので伝わる。",
        "cons": "textformat と並ぶと形の系統が近いので、違いは左の字（A かアか）だけになる。",
        "body": KANA_A + LATIN_A,
    },
    {
        "id": "mixed-b-em-box",
        "label": "B案 全角ボディ＋a（バッジ）",
        "summary": "和文の全角ボディ（仮想ボディ）の中にア、その角に欧文の a を folder.badge 式の切り欠きで重ねる。",
        "pros": "「和文のボディに欧文を混ぜる」という混植の考え方が図になる。他の行と形の系統が重ならない。",
        "cons": "ボディ内のアが約 6 pt と小さく、12 pt の行頭マークではアが読み取りにくい。",
        "body": (
            '<defs><mask id="{id}-cut" maskUnits="userSpaceOnUse" x="0" y="0" width="20" height="20">'
            '<rect width="20" height="20" fill="#fff"/>'
            '<rect x="11.1" y="9.45" width="9" height="9.5" rx="2" fill="#000"/>'
            "</mask></defs>"
            '<g transform="translate(0 0.4)">'
            '<rect x="2.5" y="3" width="10.5" height="10.5" rx="2.75" mask="url(#{id}-cut)"/>'
            '<path d="M5.1 5.9H10.4C10.15 6.95 9.6 7.7 8.8 8.3"/>'
            '<path d="M7.55 7.25C7.55 9.4 6.95 10.85 5.3 11.7"/>'
            '<path d="M12.95 11.05C13.3 10.5 14.05 10.25 15 10.25C16.5 10.25 17.5 11 17.5 12.35V16"/>'
            '<path d="M17.5 13.2H15.3C13.7 13.2 12.75 13.85 12.75 14.8C12.75 15.65 13.4 16.2 14.45 16.2'
            'C15.95 16.2 17.5 15.35 17.5 14.05"/>'
            "</g>"
        ),
    },
    {
        "id": "mixed-c-pair-tile",
        "label": "C案 アa タイル（組の札）",
        "summary": "保存した組み合わせを 1 枚の札として表し、角丸の枠の中にアと a を並べる。",
        "pros": "リストに並ぶ「保存した組」というものらしさが出る。枠があるので 16 pt で存在感が揃う。",
        "cons": "枠の中の字は約 6 pt で、PlayGround の character.textbox と形の系統が近い。12 pt では字が詰まる。",
        "body": (
            '<rect x="1.75" y="3.75" width="16.5" height="12.5" rx="3.25"/>'
            '<path d="M4.25 7.25H9.25C9 8.3 8.45 9 7.7 9.55"/>'
            '<path d="M6.65 8.6C6.65 11 5.95 12.6 4.25 13.6"/>'
            '<ellipse cx="13.85" cy="11.6" rx="2" ry="2.15"/>'
            '<path d="M15.85 9.4V13.75"/>'
        ),
    },
]


def inner(concept):
    return concept["body"].replace("{id}", concept["id"])


def svg(concept, size=None, extra=""):
    dims = f' width="{size}" height="{size}"' if size else ""
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"{dims} fill="none" '
        f'stroke="currentColor" stroke-width="{STROKE}" stroke-linecap="round" stroke-linejoin="round"'
        f' role="img" aria-label="{html.escape(concept["label"])}">{extra}{inner(concept)}</svg>'
    )


def grid():
    lines = []
    for i in range(21):
        lines.append(f'<line x1="{i}" y1="0" x2="{i}" y2="20"/>')
        lines.append(f'<line x1="0" y1="{i}" x2="20" y2="{i}"/>')
    keylines = (
        '<line class="key" x1="0" y1="4.5" x2="20" y2="4.5"/>'
        '<line class="key" x1="0" y1="16" x2="20" y2="16"/>'
        '<line class="key center" x1="10" y1="0" x2="10" y2="20"/>'
    )
    return f'<g class="grid">{"".join(lines)}{keylines}</g>'


def data_uri(path):
    return "data:image/png;base64," + base64.b64encode(path.read_bytes()).decode()


def sf(name, point=16):
    """SF Symbols の PNG を前景色で塗るための span。画像は 32 pt（44 pt 版は 80 pt）の正方形。"""
    canvas = 32 if point == 16 else 80
    return (
        f'<span class="sf" style="--img:url({data_uri(REFERENCE / f"{name}-{point}.png")});'
        f'--canvas:{canvas}px" title="{name}"></span>'
    )


SIDEBAR_ROWS = [
    ("textformat", "All Fonts"),
    ("star", "Favorites"),
    ("macbook", "System Fonts"),
    ("folder", "Local Library"),
    (None, "Mixed Fonts"),
    ("square.on.square", "Duplicates"),
]


def sidebar(concept):
    rows = []
    for symbol, title in SIDEBAR_ROWS:
        if symbol:
            icon = sf(symbol)
        elif concept is None:
            icon = sf("rectangle.on.rectangle")
        else:
            icon = f'<span class="custom">{svg(concept)}</span>'
        selected = " selected" if symbol is None else ""
        rows.append(f'<li class="row{selected}"><span class="icon">{icon}</span>{title}</li>')
    return f'<ul class="sidebar">{"".join(rows)}</ul>'


def build():
    for concept in CONCEPTS:
        (ROOT / f'{concept["id"]}.svg').write_text(svg(concept, 20) + "\n")

    columns = [(None, "現状 rectangle.on.rectangle")] + [(c, c["label"]) for c in CONCEPTS]

    cards = []
    for c in CONCEPTS:
        sizes = "".join(
            f'<figure class="size"><span class="slot" style="--pt:{pt}px">{svg(c)}</span>'
            f"<figcaption>{pt} pt</figcaption></figure>"
            for pt in (12, 16, 20, 32)
        )
        cards.append(
            f"""
<section class="card" id="{c['id']}">
  <h2>{html.escape(c['label'])}</h2>
  <p class="summary">{html.escape(c['summary'])}</p>
  <div class="card-body">
    <div class="zoom">{svg(c, extra=grid())}</div>
    <div class="facts">
      <div class="sizes light">{sizes}</div>
      <div class="sizes dark">{sizes}</div>
      <dl>
        <dt>良い点</dt><dd>{html.escape(c['pros'])}</dd>
        <dt>気になる点</dt><dd>{html.escape(c['cons'])}</dd>
      </dl>
      <p class="file">{c['id']}.svg</p>
    </div>
  </div>
</section>"""
        )

    def sidebars(theme):
        cols = "".join(
            f'<div class="col"><h3>{html.escape(label)}</h3>{sidebar(concept)}</div>'
            for concept, label in columns
        )
        return f'<div class="sidebars {theme}">{cols}</div>'

    def overlay_row():
        cells = []
        for c in CONCEPTS:
            cells.append(
                f'<figure class="overlay"><span class="stack">{sf("textformat")}'
                f'<span class="custom">{svg(c)}</span></span>'
                f'<figcaption>textformat（灰）＋{html.escape(c["label"].split(" ")[0])}</figcaption></figure>'
            )
        return "".join(cells)

    def contexts(theme):
        items = []
        for concept, label in columns:
            icon = sf("rectangle.on.rectangle") if concept is None else f'<span class="custom">{svg(concept)}</span>'
            big = (
                sf("rectangle.on.rectangle", 44)
                if concept is None
                else f'<span class="custom big">{svg(concept)}</span>'
            )
            items.append(
                f"""
<div class="ctx">
  <h3>{html.escape(label)}</h3>
  <div class="toolbar">
    <span class="tb">{sf('textformat')}</span>
    <span class="tb">{icon}</span>
    <span class="tb-sep"></span>
    <span class="tb small-text">PlayGround · Mixed Font</span>
  </div>
  <div class="pairrow"><span class="mark">{icon}</span><b>ヒラギノ角ゴシック + Helvetica Neue</b><span>W5 · Medium</span></div>
  <div class="empty">{big}<b>No mixed pairs yet</b><span>Use the toolbar’s Mixed Font button…</span></div>
</div>"""
            )
        return f'<div class="contexts {theme}">{"".join(items)}</div>'

    page = f"""<!doctype html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>TypeCase — Mixed Font アイコン案</title>
<style>
:root {{ color-scheme: light; font: 13px/1.5 -apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif; }}
body {{ margin: 0; padding: 32px 40px 64px; background: #f5f5f7; color: #1d1d1f; }}
h1 {{ font-size: 22px; margin: 0 0 4px; }}
h2 {{ font-size: 16px; margin: 0 0 4px; }}
h3 {{ font-size: 11px; font-weight: 600; margin: 0 0 8px; opacity: .6; }}
.lead {{ margin: 0 0 24px; color: #6e6e73; max-width: 70em; }}
.section-title {{ font-size: 15px; margin: 40px 0 12px; }}
.cards {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(420px, 1fr)); gap: 16px; }}
.card {{ background: #fff; border-radius: 12px; padding: 20px; box-shadow: 0 0 0 .5px rgba(0,0,0,.1); }}
.card.recommended {{ box-shadow: 0 0 0 2px #0a84ff; }}
.badge {{ display: inline-block; font-size: 11px; color: #fff; background: #0a84ff; border-radius: 4px; padding: 0 6px; margin-left: 6px; vertical-align: 2px; }}
.summary {{ margin: 0 0 16px; color: #424245; }}
.card-body {{ display: flex; gap: 20px; align-items: flex-start; }}
.zoom svg {{ width: 200px; height: 200px; display: block; color: #1d1d1f; background: #fff; }}
.grid line {{ stroke: #0a84ff; stroke-width: .03; opacity: .35; }}
.grid line.key {{ stroke: #ff375f; stroke-width: .05; opacity: .6; }}
.grid line.center {{ stroke-dasharray: .3 .3; }}
.facts {{ flex: 1; min-width: 0; }}
.sizes {{ display: flex; gap: 14px; align-items: flex-end; padding: 10px 12px; border-radius: 8px; margin-bottom: 8px; }}
.sizes.light {{ background: #f2f2f4; color: #1d1d1f; }}
.sizes.dark {{ background: #1e1e20; color: #f5f5f7; }}
.size {{ margin: 0; text-align: center; }}
.size figcaption {{ font-size: 10px; opacity: .55; }}
.slot {{ display: inline-flex; width: calc(var(--pt) * 1.25); height: calc(var(--pt) * 1.25); align-items: center; justify-content: center; }}
.slot svg {{ width: calc(var(--pt) * 1.25); height: calc(var(--pt) * 1.25); }}
dl {{ margin: 12px 0 0; }}
dt {{ font-weight: 600; font-size: 11px; color: #6e6e73; }}
dd {{ margin: 0 0 8px; }}
.file {{ font: 11px ui-monospace, SFMono-Regular, monospace; color: #86868b; margin: 0; }}

.sf {{ display: inline-block; width: var(--canvas); height: var(--canvas); background: currentColor;
       -webkit-mask: var(--img) center / contain no-repeat; mask: var(--img) center / contain no-repeat; }}
.icon, .tb, .mark {{ position: relative; display: inline-flex; width: 20px; height: 20px; align-items: center; justify-content: center; flex: none; }}
.icon .sf, .tb .sf, .mark .sf {{ position: absolute; left: -6px; top: -6px; }}
.custom svg {{ width: 20px; height: 20px; display: block; }}

.sidebars {{ display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; padding: 16px; border-radius: 12px; }}
.sidebars.light {{ background: #e8e8ea; color: #1d1d1f; }}
.sidebars.dark {{ background: #2a2a2c; color: #f5f5f7; }}
.sidebar {{ list-style: none; margin: 0; padding: 0; font-size: 13px; }}
.row {{ display: flex; align-items: center; gap: 6px; height: 28px; padding: 0 8px; border-radius: 6px; }}
.row .icon {{ color: #0a84ff; }}
.sidebars.light .row.selected {{ background: rgba(0,0,0,.08); }}
.sidebars.dark .row.selected {{ background: rgba(255,255,255,.1); }}

.overlays {{ display: flex; gap: 24px; padding: 16px; background: #fff; border-radius: 12px; box-shadow: 0 0 0 .5px rgba(0,0,0,.1); }}
.overlay {{ margin: 0; text-align: center; font-size: 11px; color: #6e6e73; }}
.stack {{ position: relative; display: inline-block; width: 160px; height: 160px; background:
          repeating-linear-gradient(0deg, transparent 0 7px, rgba(10,132,255,.12) 7px 8px),
          repeating-linear-gradient(90deg, transparent 0 7px, rgba(10,132,255,.12) 7px 8px); }}
.stack .sf {{ position: absolute; left: -48px; top: -48px; width: 256px; height: 256px; color: rgba(0,0,0,.18); }}
.stack .custom svg {{ position: absolute; inset: 0; width: 160px; height: 160px; color: rgba(255,55,95,.75); }}

.contexts {{ display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; padding: 16px; border-radius: 12px; }}
.contexts.light {{ background: #ececee; color: #1d1d1f; }}
.contexts.dark {{ background: #232325; color: #f5f5f7; }}
.toolbar {{ display: flex; align-items: center; gap: 4px; height: 36px; padding: 0 8px; border-radius: 18px; margin-bottom: 10px; }}
.light .toolbar {{ background: rgba(255,255,255,.75); box-shadow: 0 0 0 .5px rgba(0,0,0,.12); }}
.dark .toolbar {{ background: rgba(255,255,255,.08); box-shadow: 0 0 0 .5px rgba(255,255,255,.12); }}
.tb {{ width: 28px; height: 28px; }}
.tb .sf {{ left: -2px; top: -2px; }}
.tb-sep {{ width: 1px; height: 16px; background: currentColor; opacity: .15; margin: 0 4px; }}
.small-text {{ width: auto; font-size: 10px; opacity: .5; }}
.pairrow {{ min-width: 0; overflow: hidden; display: flex; align-items: center; gap: 8px; font-size: 13px; padding: 8px 10px; border-radius: 8px; margin-bottom: 10px; }}
.light .pairrow {{ background: #fff; }}
.dark .pairrow {{ background: #1b1b1d; }}
.pairrow b {{ font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }}
.pairrow span:last-child {{ font-size: 12px; opacity: .55; white-space: nowrap; }}
/* 行頭マークは .callout（約 12 pt）を 16 pt 幅に置く。 */
.mark {{ width: 16px; height: 16px; opacity: .55; }}
.mark .sf {{ transform: scale(.75); left: -8px; top: -8px; }}
.mark .custom svg {{ width: 15px; height: 15px; }}
.empty {{ display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 20px 8px; text-align: center; border-radius: 8px; }}
.empty > .sf {{ width: 80px; height: 80px; margin: -12px 0 -12px; opacity: .45; }}
.empty .custom.big svg {{ width: 55px; height: 55px; opacity: .45; }}
.empty b {{ font-size: 15px; }}
.empty span {{ font-size: 11px; opacity: .55; }}
.note {{ max-width: 70em; }}
.note li {{ margin-bottom: 4px; }}
</style>
</head>
<body>
<h1>Mixed Font アイコン案</h1>
<p class="lead">和文と欧文を組み合わせる Mixed Font の自作アイコン 3 案です。20 × 20 pt の座標（1 単位 = 1 pt）に、SF Symbols の 16 pt regular を実測した 1.5 pt の線、丸い端部と角で描いています。字の上端とベースラインは textformat の実測（y 4.5 と 16、赤のキーライン）に揃えました。灰色の参照記号は、この Mac の SF Symbols を書き出した実物の画像です。</p>

<h2 class="section-title">案</h2>
<div class="cards">{''.join(cards)}</div>

<h2 class="section-title">サイドバー（16 pt regular・20 × 20 pt の枠、ライト／ダーク）</h2>
{sidebars('light')}
<div style="height:12px"></div>
{sidebars('dark')}

<h2 class="section-title">textformat との重ね合わせ（8 倍）</h2>
<div class="overlays">{overlay_row()}</div>

<h2 class="section-title">ツールバー・ペアの行頭マーク（約 12 pt）・空状態（約 44 pt）</h2>
{contexts('light')}
<div style="height:12px"></div>
{contexts('dark')}

<h2 class="section-title">推奨</h2>
<div class="note">
<p><b>A案 アa（並置）</b>を推します。</p>
<ul>
<li>表示する 4 か所（サイドバー 16 pt、ツールバー、ペアの行頭マーク約 12 pt、空状態）のどれでも字が潰れません。B案と C案は枠の中の字が約 6 pt になり、行頭マークでは読み取りにくくなります。</li>
<li>All Fonts の textformat（Aa）と同じ骨格なので、SF Symbols の中で最も自然になじみます。左の字が A からアに変わるだけで、「欧文の組」に対して「和文と欧文の組」と読めます。</li>
<li>現状の rectangle.on.rectangle は Duplicates の square.on.square とほぼ同じ形で見分けにくいため、置き換えればこの問題も解消します。</li>
</ul>
<p>B案は混植の考え方が最も明確なので、空状態など大きい表示だけで使う別案として残す価値があります。C案は PlayGround の character.textbox と系統が重なるため推しません。</p>
<p>アプリに組み込む場合は、SF Symbols アプリのカスタムシンボル用テンプレート（Regular の S/M/L）に A案のパスを移すと、太さ・スケール・ベースラインがシステムと揃います（今回は未実施）。</p>
</div>
</body>
</html>
"""
    page = page.replace(
        '<section class="card" id="mixed-a-kana-latin">\n  <h2>A案 アa（並置）</h2>',
        '<section class="card recommended" id="mixed-a-kana-latin">\n  <h2>A案 アa（並置）<span class="badge">推奨</span></h2>',
    )
    (ROOT / "preview.html").write_text(page)
    print("wrote", ROOT / "preview.html")


if __name__ == "__main__":
    build()
