const all = selector => [...document.querySelectorAll(selector)];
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
    select(button);
    const i = Number(button.dataset.tab);
    all('.editor pre').forEach((pre, j) => pre.hidden = j !== i);
    const link = document.querySelector('#example-link');
    link.href = examples[i][0];
    link.textContent = examples[i][1] + ' →';
  };
}

const copy = document.querySelector('.copy');
if (copy) {
  const icon = copy.innerHTML;
  let timer;
  copy.onclick = async () => {
    const code = document.querySelector('.editor pre:not([hidden]) code');
    try {
      await navigator.clipboard.writeText(code.textContent);
      copy.textContent = 'Copied';
    } catch {
      window.getSelection().selectAllChildren(code);
      copy.textContent = 'Selected';
    }
    clearTimeout(timer);
    timer = setTimeout(() => copy.innerHTML = icon, 1800);
  };
}

for (const button of all('[data-mode]')) {
  button.onclick = () => {
    select(button);
    const chart = document.querySelector('#chart');
    const rate = row => Number(row.dataset[button.dataset.mode]);
    const rows = all('.bar').sort((a,b) => rate(b) - rate(a));
    const reference = rate(chart.querySelector('.ours'));
    for (const row of rows) {
      row.querySelector('small').textContent = (reference / rate(row)).toFixed(2) + '×';
      row.querySelector('strong').textContent = rate(row).toLocaleString('en-US');
      row.querySelector('b').style.width = 100 * rate(row) / rate(rows[0]) + '%';
      chart.append(row);
    }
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
  query.onkeydown = event => {
    if (event.key === 'Enter') results.querySelector('a')?.click();
    if (event.key === 'Escape') { query.value = ''; query.oninput(); }
  };
}

const guides = document.querySelector('#guide-list');
if (guides) {
  const compact = window.matchMedia('(max-width: 820px)');
  const updateGuides = () => { guides.open = !compact.matches; };
  updateGuides();
  compact.addEventListener('change', updateGuides);
}

if (navigator.clipboard && window.isSecureContext) {
  for (const block of document.querySelectorAll('article pre')) {
    const code = block.querySelector('code');
    if (!code) continue;
    const button = document.createElement('button');
    button.className = 'copy-snippet';
    button.type = 'button';
    button.textContent = 'Copy';
    button.setAttribute('aria-label', 'Copy code');
    button.onclick = async () => {
      try {
        await navigator.clipboard.writeText(code.textContent);
        button.textContent = 'Copied';
      } catch {
        button.textContent = 'Select text to copy';
      }
      setTimeout(() => { button.textContent = 'Copy'; }, 2000);
    };
    block.prepend(button);
  }
}
