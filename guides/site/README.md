# Bloodline website

GitHub Pages publishes the committed `docs/` directory from main. Edit the landing page in `guides/site/home.html`, the quickstart in `guides/site/guides/start.md` and the guides listed in `guides/site/build.blood`. Styles, JavaScript, the logo and licensed fonts live in `docs/`. The build generates HTML, wave art and a local search index. The comparison chart and headline metrics use the five-round TSV.

Run these commands from the repository root with Blood 0.0.25 and Pandoc 3 on PATH.

```sh
blood run guides/site/build.blood
blood run guides/site/check.blood
blood run guides/site/build.blood -- readme
blood-browser screenshot --viewport 390x844 "file://$PWD/docs/index.html" -o bin/mobile.png
```

The `readme` command updates the README SVGs from the same benchmark data. Review the generated changes and commit the sources and output together. The published site serves self-contained static files.

The .NET 11 section uses the JSON table in the root README. Follow the benchmark instructions in [the full report](../../bench/net11-matrix/native/RESULTS.md) to refresh that report and the standalone chart before rebuilding the site. Keep those measurements separate from the five-round TSV.

The managed API section reads the `Managed GET /` table from the root README. Keep the paired changes consistent with [the report and trial data](../../bench/managed/README.md). This comparison uses 16 connections per build and a separate workload from the JSON chart.
