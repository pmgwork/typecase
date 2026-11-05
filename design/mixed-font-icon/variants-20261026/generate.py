from pathlib import Path
import json
root = Path(__file__).parent
stroke = 'fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"'
def p(d): return f'<path {stroke} d="{d}"/>'
a = p('M13.1 10.1C13.7 9 17.6 8.5 17.6 11.2V15.5M17.6 12.1H15.3C11.9 12.1 12.1 15.6 14.5 15.6C16.2 15.6 17.6 14.5 17.6 13')
variants = [
 ('01', '素直なア', '折れを直線にして、文字の形を自然に。', p('M2 4.7H11.1L8.1 8.7M6.2 7.2V9.5C6.2 12 5.3 13.8 3.1 15.6')+a),
 ('02', '柔らかなア', '折れと払いに、控えめな丸み。', p('M2 4.7H11.1C10.7 6.4 9.7 7.8 8.1 8.8M6.2 7.2V9.5C6.2 12 5.2 14 3.1 15.6')+a),
 ('03', '小さなア', '文字の大きさを揃えて、横並びに。', p('M1.7 6.3H10.1L7.7 9.7M5.7 8.5V10C5.7 12.2 4.8 14 2.8 15.4')+a),
 ('04', '角と丸', '異なる形を、ひとつの組に。', p('M9.7 13.8H3.7Q2.5 13.8 2.5 12.6V3.8Q2.5 2.6 3.7 2.6H12.5Q13.7 2.6 13.7 3.8V5.6')+f'<circle {stroke} cx="12.4" cy="12.3" r="5.1"/>'),
 ('05', '二つの括弧', '角ばった形と曲線を、左右に対置。', p('M8 3.3H3.5V16.7H8M12 3.3C18 3.3 18 16.7 12 16.7')),
 ('06', '組み合わせ', '二つの輪郭を、上下で噛み合わせる。', p('M7 12H4Q2.5 12 2.5 10.5V4Q2.5 2.5 4 2.5H10.5Q12 2.5 12 4V7M13 8H16Q17.5 8 17.5 9.5V16Q17.5 17.5 16 17.5H9.5Q8 17.5 8 16V13M7 7H13V13H7Z')),
]
def svg(body): return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" width="20" height="20">{body}</svg>'
cards=[]
for num,title,desc,body in variants:
 s=svg(body)
 (root/f'{num}.svg').write_text(s+'\n')
 cards.append(f'<article><header><b>{num}</b><span>{title}</span></header><div class="large">{s}</div><p>{desc}</p><div class="row">{s}<span>Mixed Fonts</span></div><div class="row selected">{s}<span>Mixed Fonts</span></div></article>')
html='''<!doctype html><html lang="ja"><meta charset="utf-8"><style>
*{box-sizing:border-box}body{margin:0;font-family:var(--font-sans,system-ui);color:var(--foreground,#222)}.intro{font-size:13px;color:var(--muted-foreground,#666);margin:0 0 14px}.grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}article{border:1px solid var(--border,#ddd);border-radius:12px;padding:16px;min-width:0}header{display:flex;gap:10px;align-items:center;font-size:13px}header b{font:11px ui-monospace;color:var(--muted-foreground,#777)}.large{height:116px;display:grid;place-items:center}.large svg{width:76px;height:76px}p{font-size:11px;line-height:1.6;color:var(--muted-foreground,#777);min-height:36px;margin:0 0 12px}.row{display:flex;align-items:center;gap:8px;font-size:12px;padding:8px;border-radius:6px;white-space:nowrap}.row svg{width:20px;height:20px;flex-shrink:0}.selected{background:#2878e3;color:white;margin-top:4px}@media(max-width:540px){.grid{grid-template-columns:repeat(2,minmax(0,1fr))}article{padding:12px}.row{padding:6px;font-size:11px}}</style><p class="intro">01–03：アの形を整える案　／　04–06：文字を使わない案<br>拡大図 + 20px のサイドバー表示（通常・選択時）</p><div class="grid">'''+''.join(cards)+'</div></html>'
(root/'preview.html').write_text(html)
print(html)
