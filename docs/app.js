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
