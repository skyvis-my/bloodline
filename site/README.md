# Bloodline website

GitHub Pages publishes the committed `docs/` directory from main. Edit the landing page in `site/home.html`, the quickstart in `site/start.md` and the other guides in the Markdown sources listed in `site/build.py`. Styles, JavaScript, the logo and licensed fonts live directly in `docs/`. The build generates HTML, wave art and a local search index. The comparison chart uses the five-round TSV and the headline metrics summarize the same run.

```sh
uv run --no-project --with markdown==3.9 python site/build.py
python3 site/check.py
blood-browser screenshot --viewport 390x844 "file://$PWD/docs/index.html" -o bin/mobile.png
```

Review generated changes and commit both source and output. No runtime package installation, database or external font provider is needed.

The .NET 11 section uses the JSON table in the root README. The full report and standalone chart come from `bench/net11-matrix`. Regenerate them there with `python3 report.py results > RESULTS.md` and `python3 chart.py results > chart.html` before rebuilding the site. Keep this comparison separate from the five-round TSV.
