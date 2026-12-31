const root = document.documentElement;
const themeButton = document.querySelector('#theme');
const systemTheme = matchMedia('(prefers-color-scheme: dark)');

function applyTheme(theme) {
  root.dataset.theme = theme;
  const label = theme === 'dark' ? '切换到日间模式' : '切换到夜间模式';
  themeButton.setAttribute('aria-label', label);
  themeButton.title = label;
}

let manualTheme = root.hasAttribute('data-theme');
function followSystem() {
  if (!manualTheme) applyTheme(systemTheme.matches ? 'dark' : 'light');
}
applyTheme(root.dataset.theme || (systemTheme.matches ? 'dark' : 'light'));
themeButton.hidden = false;
themeButton.addEventListener('click', () => {
  manualTheme = true;
  applyTheme(root.dataset.theme === 'light' ? 'dark' : 'light');
  try { localStorage.setItem('homepage-theme', root.dataset.theme); } catch {}
});
systemTheme.addEventListener('change', followSystem);

document.querySelector('#year').textContent = new Date().getFullYear();
const header = document.querySelector('header');
const links = [...header.querySelectorAll('nav a')];
const sections = links.map(link => document.querySelector(link.hash));

function updateNavigation() {
  header.classList.toggle('scrolled', scrollY > 10);
  // The final two sections sit side by side on larger displays.
  const target = document.getElementById(location.hash.slice(1))?.closest('section');
  const atEnd = scrollY + innerHeight >= root.scrollHeight - 2;
  let current = atEnd && target ? target : sections[0];
  if (scrollY > 10) {
    for (const section of sections) {
      const top = section.getBoundingClientRect().top;
      if (top <= innerHeight * 0.36 || (atEnd && top < innerHeight)) current = section;
      if (section === target && top >= header.offsetHeight - 2 && top < innerHeight * .88) {
        current = section;
        break;
      }
    }
  }
  for (const link of links) {
    if (link.hash === '#' + current.id) link.setAttribute('aria-current', 'location');
    else link.removeAttribute('aria-current');
  }
}
updateNavigation();
for (const event of ['scroll', 'resize', 'hashchange', 'pageshow']) {
  window.addEventListener(event, updateNavigation, {passive: true});
}
