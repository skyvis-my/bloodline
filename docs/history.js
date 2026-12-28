(() => {
  const get = id => document.getElementById(id);
  const initial = JSON.parse(get('initial').textContent);
  let runs = initial;
  function render(){
    const key = get('measure').value;
    const unit = get('measure').selectedOptions[0].text;
    const max = Math.max(...runs.map(run=>Math.max(...run.rows.slice(1).map(r=>r[key]))));
    get('history').replaceChildren();
    const format = n => n.toLocaleString('en-US',{maximumFractionDigits:3});
    for (const {name,rows} of runs) {
      const values = rows.slice(1).map(r=>r[key]).sort((a,b)=>a-b);
      const mid = Math.floor(values.length/2);
      const median = (values[mid]+values[values.length-1-mid])/2;
      const title = document.createElement('h2');
      title.textContent = name;
      const summary = document.createElement('p');
      summary.textContent = 'Median '+format(median)+' '+unit+' · '+rows[0].allocations+' allocations · '+rows[0].bytes+' bytes';
      const bars = document.createElement('div');
      bars.className='intervals';
      for (const r of rows.slice(1)) {
        const line = document.createElement('div');
        const track = document.createElement('span');
        const bar = document.createElement('b');
        bar.style.width = 100*r[key]/max+'%';
        track.append(bar);
        line.append(format(r.elapsed)+' s',track,format(r[key]));
        bars.append(line);
      }
      get('history').append(title,summary,bars);
    }
  }
  get('measure').onchange=render;
  get('runs').onchange=async event=>{
    try {
      const files = [...event.target.files];
      if (files.length>6) throw Error('Choose up to six runs.');
      const next = [];
      for (const file of files) {
        if (file.size>4000000) throw Error('Choose files under 4 MB.');
        const rows = (await file.text()).trim().split(/\r?\n/).map(line=>JSON.parse(line));
        if (rows.length<2 || rows.length>20001 || !Number.isFinite(rows[0]?.allocations) ||
            !Number.isFinite(rows[0]?.bytes) || !rows.slice(1).every(row=>
              ['elapsed','rate','rss_kib','p99_ms'].every(k=>Number.isFinite(row?.[k]) && row[k]>0)))
          throw Error('Expected qualification JSONL with 1–20,000 intervals.');
        next.push({name:file.name,rows});
      }
      runs=next.length ? next : initial;
      render();
      get('feedback').textContent='';
    } catch(error){get('feedback').textContent='Could not display these runs. '+error.message;}
  };
  render();
})();
