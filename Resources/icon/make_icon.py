# AppIcon.svg 생성 스크립트. 수정 후: python3 make_icon.py 로 다시 만든다.
import math

kbx, kbw, kby, kbh = 182, 660, 560, 300
kw, kh, gap = 50, 50, 12
row1 = 10 * kw + 9 * gap
x0 = kbx + (kbw - row1) / 2
y0 = kby + 40

keys = []
for r, (n, off) in enumerate([(10, 0), (9, 31), (8, 62)]):
    for i in range(n):
        keys.append(f'<rect x="{x0 + off + i * (kw + gap):.0f}" y="{y0 + r * (kh + gap)}" '
                    f'width="{kw}" height="{kh}" rx="11" fill="#DCE6FF"/>')
sw = 3 * (kw + gap) + kw + 100
keys.append(f'<rect x="{kbx + (kbw - sw) / 2:.0f}" y="{y0 + 3 * (kh + gap)}" '
            f'width="{sw}" height="{kh}" rx="11" fill="#DCE6FF"/>')

# 아이폰 쪽(오른쪽)을 향하는 ")" 모양 신호
cx, cy = 300, 400
arcs = []
for r, op in [(70, 1.0), (125, 0.7), (180, 0.42)]:
    a = math.radians(42)
    x1, y1 = cx + r * math.cos(-a), cy + r * math.sin(-a)
    x2, y2 = cx + r * math.cos(a), cy + r * math.sin(a)
    arcs.append(f'<path d="M {x1:.1f} {y1:.1f} A {r} {r} 0 0 1 {x2:.1f} {y2:.1f}" '
                f'stroke-width="22" opacity="{op}"/>')

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#6170FF"/>
    <stop offset="1" stop-color="#2233B5"/>
  </linearGradient>
  <radialGradient id="glow" cx="0.3" cy="0.15" r="0.75">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.22"/>
    <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="kb" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFFFFF"/>
    <stop offset="1" stop-color="#EDF1FF"/>
  </linearGradient>
  <linearGradient id="phone" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#1B1F3B"/>
    <stop offset="1" stop-color="#0E1129"/>
  </linearGradient>
  <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
    <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#0A1050" flood-opacity="0.35"/>
  </filter>
  <clipPath id="squircle"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath>
</defs>
<g clip-path="url(#squircle)">
  <rect x="100" y="100" width="824" height="824" fill="url(#bg)"/>
  <rect x="100" y="100" width="824" height="824" fill="url(#glow)"/>
  <g filter="url(#shadow)">
    <rect x="560" y="190" width="250" height="440" rx="52" fill="url(#phone)"/>
    <rect x="576" y="206" width="218" height="408" rx="40" fill="#F5F7FF"/>
    <rect x="648" y="222" width="74" height="22" rx="11" fill="#1B1F3B"/>
    <rect x="604" y="300" width="160" height="16" rx="8" fill="#B9C4FF"/>
    <rect x="604" y="332" width="120" height="16" rx="8" fill="#B9C4FF"/>
    <rect x="604" y="364" width="68" height="16" rx="8" fill="#5B6CFF"/>
    <rect x="680" y="358" width="6" height="28" rx="3" fill="#2335B8"/>
  </g>
  <g fill="none" stroke="#FFFFFF" stroke-linecap="round">
    {''.join(arcs)}
  </g>
  <g filter="url(#shadow)">
    <rect x="{kbx}" y="{kby}" width="{kbw}" height="{kbh}" rx="44" fill="url(#kb)"/>
    {''.join(keys)}
  </g>
</g>
</svg>
'''
open('AppIcon.svg', 'w').write(svg)
