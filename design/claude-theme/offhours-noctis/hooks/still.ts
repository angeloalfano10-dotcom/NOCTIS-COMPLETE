// The finished scene for Reduce Motion and phones: same sky, drawn as SVG.
const rand = (n: number) => {
  const v = Math.sin(n * 91.7) * 4375.85
  return v - Math.floor(v)
}

const STARS = Array.from({ length: 110 }, (_, i) => {
  const fill = rand(i + 4) > 0.86 ? '#ffd2a2' : rand(i + 4) > 0.72 ? '#8ea2ff' : '#f5f2ec'
  const twinkle = i % 4 === 0 ? ` class="t" style="animation-delay:-${(rand(i) * 9).toFixed(1)}s"` : ''
  return `<circle cx="${Math.round(rand(i + 1) * 1600)}" cy="${Math.round(rand(i + 2) * 640)}" r="${(0.6 + rand(i + 3) * 1.2).toFixed(1)}" fill="${fill}" opacity=".75"${twinkle}/>`
}).join('')

const hill = (fill: string, y: number, rim: number) =>
  `<path d="M0 ${y}C220 ${y - 60} 420 ${y + 40} 700 ${y - 8}S1150 ${y - 70} 1600 ${y - 10}V900H0Z" fill="${fill}" stroke="url(#rim)" stroke-width="1.6" stroke-opacity="${rim}"/>`

export const STILL = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMid slice">
<style>
.t{animation:tw 9s ease-in-out infinite}
.a{animation:br 18s ease-in-out infinite}
.e{animation:bl 6.4s infinite;transform-box:fill-box;transform-origin:center}
@keyframes tw{50%{opacity:.35}}
@keyframes br{50%{opacity:.6;transform:translateY(14px)}}
@keyframes bl{0%,93%,100%{transform:scaleY(1)}95.5%{transform:scaleY(.08)}}
</style>
<defs>
<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#07070d"/><stop offset="1" stop-color="#0d0a0d"/></linearGradient>
<linearGradient id="rim" x1="0" y1="0" x2="1" y2="0"><stop offset=".2" stop-color="#6f8cff"/><stop offset=".8" stop-color="#ffb36b"/></linearGradient>
<radialGradient id="blue"><stop offset="0" stop-color="#6f8cff" stop-opacity=".2"/><stop offset="1" stop-color="#6f8cff" stop-opacity="0"/></radialGradient>
<radialGradient id="warm"><stop offset="0" stop-color="#ffb36b" stop-opacity=".22"/><stop offset="1" stop-color="#ffb36b" stop-opacity="0"/></radialGradient>
<linearGradient id="moon" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ffd2a2"/><stop offset="1" stop-color="#ffb36b"/></linearGradient>
</defs>
<rect width="1600" height="900" fill="url(#sky)"/>
<ellipse cx="180" cy="40" rx="700" ry="420" fill="url(#blue)"/>
<ellipse cx="1150" cy="830" rx="720" ry="300" fill="url(#warm)"/>
<g class="a" fill="none" stroke="url(#rim)" stroke-linecap="round">
<path d="M-40 250C260 150 520 300 820 220S1360 130 1660 230" stroke-width="90" stroke-opacity=".07"/>
<path d="M-40 250C260 150 520 300 820 220S1360 130 1660 230" stroke-width="28" stroke-opacity=".13"/>
<path d="M-40 345C300 290 600 390 900 320S1380 270 1660 330" stroke-width="44" stroke-opacity=".06"/>
</g>
${STARS}
<circle cx="1420" cy="124" r="110" fill="url(#warm)"/>
<circle cx="1420" cy="128" r="46" fill="#1a1519"/>
<path d="M1406 84C1388 90 1374 107 1374 128C1374 154 1395 174 1420 174C1439 174 1455 163 1462 147C1450 153 1434 151 1422 143C1401 129 1394 104 1406 84Z" fill="url(#moon)"/>
${hill('#110c0f', 750, 0.4)}${hill('#0d0a0c', 800, 0.3)}${hill('#09070a', 852, 0.2)}
<ellipse cx="1372" cy="838" rx="90" ry="14" fill="#000" opacity=".5"/>
<rect x="1338" y="752" width="92" height="88" rx="14" fill="#6b6668"/>
<rect x="1325" y="746" width="94" height="94" rx="14" fill="#d8d3cc"/>
<g fill="#6f6a68"><circle cx="1328" cy="776" r="1"/><circle cx="1352" cy="749" r="1"/><circle cx="1397" cy="750" r="1.2"/><circle cx="1416" cy="797" r="1"/><circle cx="1330" cy="821" r="1.2"/><circle cx="1370" cy="837" r="1"/><circle cx="1411" cy="832" r="1.1"/></g>
<rect x="1330" y="751" width="84" height="84" rx="10" fill="#060507"/>
<g fill="#f5f2ec"><ellipse class="e" cx="1358" cy="793" rx="8.5" ry="10.5"/><ellipse class="e" cx="1386" cy="793" rx="8.5" ry="10.5"/></g>
</svg>`
