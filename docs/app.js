const all = selector => [...document.querySelectorAll(selector)];
const motion = matchMedia('(prefers-reduced-motion: no-preference)');
const settle = 'cubic-bezier(.16,1,.3,1)';
function animate(element, frames, duration) {
  if (motion.matches && element.animate) element.animate(frames, {duration, easing: settle});
}

// The underline follows the selected tab, including after web fonts load.
for (const tabs of all('.tabs')) {
  const marker = document.createElement('span');
  marker.className = 'marker';
  marker.setAttribute('aria-hidden', 'true');
  const position = () => {
    const selected = tabs.querySelector('[aria-pressed=true]');
    marker.style.transform = 'translateX(' + selected.offsetLeft + 'px)';
    marker.style.width = selected.offsetWidth + 'px';
  };
  position();
  tabs.append(marker);
  tabs.addEventListener('click', position);
  if (window.ResizeObserver) {
    const resize = new ResizeObserver(position);
    tabs.querySelectorAll('[aria-pressed]').forEach(tab => resize.observe(tab));
  }
}

function setupCopy(button, getCode) {
  const original = button.innerHTML;
  const label = button.getAttribute('aria-label');
  let timer;
  button.onclick = async () => {
    const code = getCode();
    let message;
    try {
      await navigator.clipboard.writeText(code.textContent);
      message = 'Copied';
    } catch {
      window.getSelection().selectAllChildren(code);
      message = 'Selected';
    }
    button.textContent = message;
    button.dataset.feedback = message;
    button.setAttribute('aria-label', message);
    clearTimeout(timer);
    timer = setTimeout(() => {
      button.innerHTML = original;
      button.setAttribute('aria-label', label);
      delete button.dataset.feedback;
    }, 1600);
  };
}

const copy = document.querySelector('.copy');
if (copy) setupCopy(copy, () => document.querySelector('.editor pre:not([hidden]) code'));
for (const block of all('article pre')) {
  const code = block.querySelector('code');
  if (!code) continue;
  const button = document.createElement('button');
  button.className = 'copy-snippet';
  button.type = 'button';
  button.textContent = 'Copy';
  button.setAttribute('aria-label', 'Copy code');
  setupCopy(button, () => code);
  block.prepend(button);
}

function select(button) {
  for (const sibling of button.parentElement.querySelectorAll('[aria-pressed]')) {
    sibling.setAttribute('aria-pressed', String(sibling === button));
  }
}

const examples = [
  ['middleware.html', 'Explore guards'],
  ['files.html#buffered-forms', 'Explore uploads'],
  ['start.html#add-a-public-route', 'Add a public route']
];
for (const button of all('[data-tab]')) {
  button.onclick = () => {
    if (button.getAttribute('aria-pressed') === 'true') return;
    select(button);
    const previous = document.querySelector('.editor pre:not([hidden])');
    const i = Number(button.dataset.tab);
    all('.editor pre').forEach((pre, j) => pre.hidden = j !== i);
    const active = document.querySelector('.editor pre:not([hidden])');
    const direction = active.compareDocumentPosition(previous) & Node.DOCUMENT_POSITION_PRECEDING ? 1 : -1;
    animate(active, [{opacity:.4, transform:'translateX(' + direction * 16 + 'px)'}, {opacity:1, transform:'none'}], 290);
    const wave = document.querySelector('.hero');
    if (motion.matches && wave.getAnimations) {
      for (const effect of wave.getAnimations({subtree:true})) {
        if (effect.animationName === 'current-wave') { effect.currentTime = 0; effect.play(); }
      }
    }
    const link = document.querySelector('#example-link');
    link.href = examples[i][0];
    link.textContent = examples[i][1] + ' →';
  };
}

for (const button of all('[data-mode]')) {
  button.onclick = () => {
    if (button.getAttribute('aria-pressed') === 'true') return;
    select(button);
    const chart = document.querySelector('#chart');
    const rate = row => Number(row.dataset[button.dataset.mode]);
    const rows = all('.bar').sort((a,b) => rate(b) - rate(a));
    const before = rows.map(row => row.getBoundingClientRect().top);
    const widths = rows.map(row => row.querySelector('b').getBoundingClientRect().width);
    const reference = rate(chart.querySelector('.ours'));
    for (const row of rows) {
      row.querySelector('small').textContent = (rate(row) / reference).toFixed(2) + '×';
      row.querySelector('strong').textContent = rate(row).toLocaleString('en-US');
      row.querySelector('b').style.width = 100 * rate(row) / rate(rows[0]) + '%';
      chart.append(row);
    }
    chart.classList.remove('chart-enter');
    rows.forEach((row, i) => {
      const bar = row.querySelector('b');
      row.getAnimations?.().forEach(animation => animation.cancel());
      bar.getAnimations?.().forEach(animation => animation.cancel());
      const delta = before[i] - row.getBoundingClientRect().top;
      const scale = widths[i] / bar.getBoundingClientRect().width;
      animate(row, [{transform:'translateY(' + delta + 'px)'}, {transform:'none'}], 450);
      animate(bar, [{transform:'scaleX(' + scale + ')'}, {transform:'none'}], 450);
    });
  };
}

const query = document.querySelector('#query');
if (query) {
  const results = document.querySelector('#matches');
  query.oninput = () => {
    results.replaceChildren();
    const words = query.value.trim().toLowerCase().split(/\s+/);
    if (!words[0]) return;
    const matches = window.sections.filter(s => words.every(w => (s[0].toLowerCase()+' '+s[3]).includes(w)));
    const phrase = words.join(' ');
    const score = ([page, title]) => {
      const name = page.toLowerCase();
      const heading = title.toLowerCase();
      if (name === phrase && heading === phrase) return 5;
      if (heading === phrase) return 4;
      if (name === phrase) return 3;
      if (heading.includes(phrase)) return 2;
      return words.filter(word => heading.includes(word) || name.includes(word)).length / words.length;
    };
    matches.sort((a, b) => score(b) - score(a));
    for (const [page, title, href] of matches.slice(0, 6)) {
      const link = document.createElement('a');
      const label = document.createElement('small');
      label.textContent = page;
      link.href = href;
      link.append(label, title);
      results.append(link);
    }
    if (!matches.length) results.textContent = 'No matching sections';
  };
  results.onkeydown = event => {
    if (event.key === 'Escape') {
      event.preventDefault();
      query.focus();
      query.value = '';
      query.oninput();
    }
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      const link = event.target;
      if (event.key === 'ArrowDown') link.nextElementSibling?.focus();
      else (link.previousElementSibling || query).focus();
    }
  };
  query.onkeydown = event => {
    if (event.key === 'Enter') results.querySelector('a')?.click();
    if (event.key === 'Escape' && query.value) {
      event.preventDefault();
      query.value = '';
      query.oninput();
    }
    if (event.key === 'ArrowDown' && results.firstElementChild) {
      event.preventDefault();
      results.firstElementChild.focus();
    }
  };
}

const guides = document.querySelector('#guide-list');
const outline = document.querySelector('#outline');
if (guides) {
  const compact = matchMedia('(max-width: 820px)');
  const updateGuides = () => {
    guides.open = !compact.matches;
    if (outline) outline.open = false;
  };
  updateGuides();
  compact.addEventListener('change', updateGuides);
  const menus = [guides, outline].filter(Boolean);
  for (const menu of menus) {
    menu.addEventListener('toggle', () => {
      if (!menu.open || !compact.matches) return;
      for (const other of menus) if (other !== menu) other.open = false;
    });
  }
  function closeMenus() {
    if (outline) outline.open = false;
    if (compact.matches) guides.open = false;
  }
  document.addEventListener('click', event => {
    if (!event.target.closest('aside') || event.target.closest('aside a')) closeMenus();
  });
  document.addEventListener('keydown', event => {
    if (event.key === '/' && event.target instanceof Element && !event.ctrlKey && !event.metaKey && !event.altKey &&
        !event.target.closest('input,textarea,select,[contenteditable]')) {
      event.preventDefault();
      closeMenus();
      guides.open = true;
      query.focus({preventScroll:true});
      query.select();
    }
    if (event.key === 'Escape' && !event.defaultPrevented) {
      const menu = menus.find(item => item.open && (item !== guides || compact.matches));
      if (menu) {
        closeMenus();
        menu.querySelector('summary').focus({preventScroll:true});
      } else if (document.activeElement === query) query.blur();
    }
  });
}

const chart = document.querySelector('#chart');
if (chart && motion.matches && window.IntersectionObserver) {
  const observer = new IntersectionObserver(entries => {
    if (!entries[0].isIntersecting) return;
    chart.classList.add('chart-enter');
    observer.disconnect();
  });
  observer.observe(chart);
}

const article = document.querySelector('.layout article');
if (article) {
  const line = document.createElement('div');
  line.className = 'reading-line';
  line.setAttribute('aria-hidden', 'true');
  document.body.append(line);
  const links = all('.toc a');
  const mobileLinks = all('#outline a');
  const headings = links.map(link => document.getElementById(decodeURIComponent(link.hash.slice(1))));
  let current = -1;
  let scheduled = false;
  function track() {
    scheduled = false;
    const rect = article.getBoundingClientRect();
    const progress = (innerHeight - rect.top) / rect.height;
    line.style.transform = 'scaleX(' + Math.max(0, Math.min(1, progress)) + ')';
    const threshold = innerWidth <= 820 ? 160 : 110;
    let index = -1;
    for (const [i, heading] of headings.entries()) {
      if (heading && heading.getBoundingClientRect().top <= threshold) index = i;
    }
    if (index === current) return;
    links[current]?.removeAttribute('aria-current');
    mobileLinks[current]?.removeAttribute('aria-current');
    current = index;
    mobileLinks[current]?.setAttribute('aria-current', 'location');
    links[current]?.setAttribute('aria-current', 'location');
  }
  function schedule() {
    if (!scheduled) requestAnimationFrame(track);
    scheduled = true;
  }
  addEventListener('scroll', schedule, {passive:true});
  addEventListener('resize', schedule);
  if (window.ResizeObserver) new ResizeObserver(schedule).observe(article);
  track();
}

// A new document may open at the top even with a section fragment.
// Leave history restoration and any scrolling the reader has done alone.
if ((article || chart) && location.hash.length > 1) {
  const target = document.getElementById(location.hash.slice(1));
  addEventListener('load', () => {
    if (target && !scrollY && location.hash === '#' + target.id) {
      target.scrollIntoView({behavior: 'instant'});
    }
  }, {once: true});
}
