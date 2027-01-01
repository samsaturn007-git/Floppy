// Day and night colors mirror ThemeColors in the Mac app. Keep category order
// shared by the overview, map, scanner, tray and ring.
const themeKeys =
  'main end green active nav card bg glow bloom highlight ink muted graph secondary warm cool tertiary bright deep softColor pale neutral'.split(
    ' '
  )
const themes = {
  Emerald: [
    '00745E 00604C 006551 CDE9DE EDF0EE FFFFFF F7F8F7 EAF4F0 F3F6F5 54CBB0 192621 5A6863 177348 2864A0 C97C11 118786 7950AC B44678 C14934 789833 916144 738B84',
    '126C36 085C32 85E699 113720 060807 0E110F 000000 103C21 092518 9BEBA1 EFF3F0 A3AEA7 33D682 67AEFA F4BA52 55E1DF B69AF9 F68CBF FA806A B3D868 D1A47F 627872',
  ],
  Ocean: [
    '2553CA 443CCC 1E4CAD C2DBFF EAF1FE FEFEFF F1F5FD A6DAFF CCC3FB 5DBEF5 13203A 435471 3263D6 6A59BB E27734 008FAD BA4B86 C1941A CB5651 279D7E 74863E 798EAC',
    '375CD1 5142C8 A1CCFF 213E6C 101C35 16243D 0A1224 174980 443376 85DFFF F5F8FF BBCBE2 6DA9FF A89BFF FF9F66 50DAEE FA90C1 FFD36C FF807F 6EDDB2 C7D979 7087A5',
  ],
  Jade: [
    '006E5F 005E69 005C4A C5ECE2 E9F5F1 FEFFFE F1F8F6 91EAC9 A4D5F1 52DAC3 13203A 435471 008371 365CAB C8712C 1484BD 7D57AC A78C20 C9516E 70A33B 965638 759392',
    '007462 075B76 7DE9C9 11463F 0E2626 152F30 081B1D 035F54 144668 8DF3D5 F5F8FF BBCBE2 49D7B8 80A0FF FFAA60 61CCFF C299F4 F4D86B FA86A2 AFDF72 D39A76 688B89',
  ],
  Iris: [
    '6836C5 90316D 6032A7 E9DDFF F3EEFD FFFEFF F8F4FD C8B0FF FFC6DB D19AFF 13203A 435471 7A46CC 356FC0 CA7431 128C97 C23986 CC9829 C1545A 379164 6557BC 877B9E',
    '7440C5 8B377E D6B9FF 473061 221A36 2A2240 161127 53297D 702B57 ECB7FA F5F8FF BBCBE2 BD90FC 78B6FF FBA057 58D4DE FA84C1 FFCD61 FF8882 69DA9D 9395FF 867894',
  ],
  Pastel: [
    '7054B4 924E8F 59408E E7DBFF F2EDFE FFFBFF FBF6FF E0CEFF FFD1C1 F5AFD5 302443 635572 A38ADE F3A5BE F4B184 5CBFAB 88B4E9 EAC66D D7829A A7C99A 8781C5 B8AECA',
    '7051B4 914887 E1C4FF 49375E 2C253E 382D48 211B30 553B75 63354B F7B9E0 FBF4FF D4C5E2 CCA9FF FFAEC9 FFC29C 86DAC7 A5D0FF F8D988 E28BA2 BBDDA2 A291F8 897D9D',
  ],
  Rosewater: [
    'A43863 873855 8C2852 FAD9E2 FAE9ED FFFBFA FFF5F5 F9CBD9 F7DFC3 EC8DA6 3B1D2C 71485E D66D8C AA78B5 F0A66B 5AA698 9A4674 ECC070 BE5357 94B38A CB92A7 BBA2A8',
    'AA365D 86304D FFB4CD 612B42 321D29 402431 24141F 692C49 673833 FFA8C8 FFF0F3 E0BCC9 F894B0 D0A8DC F9AD80 76C9B1 DB7DA6 F6D59A E47772 A7D7A0 F4B9C9 967581',
  ],
  Classic: [
    '1855AA 1E4092 154587 CFDEF5 E7EBF1 FEFEFF F3F5F8 D1DEF1 E6E9EF 8FBCFA 1B2534 445064 387BD9 64768F D99030 319F94 835FB8 DDB440 D86457 73A65A 4CAACD 9BA7B7',
    '1658BB 20439C A9D4FF 233F65 191D24 222831 111419 243145 292E35 99CAFF F6F8FC C0CAD9 66A5FF A0B0C7 F9B35D 51C3AA B798F9 F5D06F F29182 9ECD7E 87DDEE 737E8F',
  ],
  'Retro Beige': [
    '9D4322 833D1E 803718 F2D2AA EFE1C8 FFF9EC F9F1DB E8C28C F5CF9F F6BD70 352719 68513B DB713B D8A633 989744 328780 5579A1 9270A3 BC5142 6A9F72 B58358 AA9680',
    'AA4923 87341D FFBD84 623922 352B22 403329 241D18 61412E 513A21 F7C27B FFF0D6 DFC9A8 FF9D61 F3C465 B6BB74 60BCA9 8DB5D8 BE93CE E77F63 90C790 E0AE83 99816A',
  ],
}
const categories = [
  'Developer',
  'System & Library',
  'App data',
  'Home files',
  'Applications',
  'Media',
  'Caches & temp',
  'App containers',
  'Recycle Bin',
  'Unmeasured',
  'Other',
]
const storageColor = (name, index = 0) => {
  const n = categories.indexOf(name)
  return 'var(--' + (n === 10 ? 'highlight' : themeKeys[12 + (n < 0 ? index % 10 : n)]) + ')'
}
const darkMode = matchMedia('(prefers-color-scheme: dark)')
const modeFor = (s) => (s.theme === 'dark' || (s.theme !== 'light' && darkMode.matches) ? 'dark' : 'light')
const themeFor = (s, mode) =>
  Object.hasOwn(themes, s[mode + 'Theme']) ? s[mode + 'Theme'] : mode === 'dark' ? 'Emerald' : 'Retro Beige'
let appearanceSettings = {}
function appearance(s) {
  appearanceSettings = s
  const root = document.documentElement
  const mode = modeFor(s),
    theme = themeFor(s, mode)
  root.dataset.theme = s.theme || 'system'
  root.dataset.palette = theme
  root.dataset.motion = s.reduceMotion ? 'reduce' : 'system'
  root.dataset.depth = s.depth || '3D'
  themes[theme][Number(mode === 'dark')]
    .split(' ')
    .forEach((value, i) => root.style.setProperty('--' + themeKeys[i], '#' + value))
}
darkMode.addEventListener('change', () => appearance(appearanceSettings))

document.documentElement.addEventListener('widget-theme', () =>
  appearance({ ...document.documentElement.dataset })
)
