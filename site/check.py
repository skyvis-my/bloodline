"""Verify relative links, section IDs and static resources in the Pages output."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[1] / 'docs'
links = []
anchors = set()

class Page(HTMLParser):
    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if 'id' in attrs:
            anchors.add((page, attrs['id']))
        for key in ['src', 'href']:
            if key in attrs:
                url = urlsplit(attrs[key])
                if not url.scheme:
                    links.append((page, url))

for page in root.glob('*.html'):
    Page().feed(page.read_text())
for origin, url in links:
    target = origin.parent / url.path if url.path else origin
    if not target.is_file() or (url.fragment and (target, url.fragment) not in anchors):
        raise ValueError((origin.name, url.geturl()))
print(f'Checked {len(links)} local links and resources.')
