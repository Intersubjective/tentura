"""Render the checked-in legal Markdown to static HTML (standard library only)."""

from html import escape
from pathlib import Path
import re
from tempfile import NamedTemporaryFile


ROOT = Path(__file__).resolve().parents[1]
PAGES = {
    'privacy.md': 'privacy.html',
    'terms-ai-assistants.md': 'terms-ai.html',
}
INLINE = re.compile(
    r'\*\*([^*]+)\*\*|`([^`]+)`|\[([^\]]+)\]\(((?:https://|mailto:|#)[^\s)]+)\)'
)
HEADING = re.compile(r'^(#{1,3}) (.+)$')
LIST = re.compile(r'^(\d+\.|-) (.+)$')


def inline(text):
    parts = []
    cursor = 0
    for token in INLINE.finditer(text):
        parts.append(escape(text[cursor:token.start()]))
        bold, code, label, href = token.groups()
        if bold is not None:
            parts.append(f'<strong>{inline(bold)}</strong>')
        elif code is not None:
            parts.append(f'<code>{escape(code)}</code>')
        else:
            parts.append(f'<a href="{escape(href)}">{inline(label)}</a>')
        cursor = token.end()
    return ''.join(parts) + escape(text[cursor:])


def table(lines):
    def row(line, tag):
        attrs = ' scope="col"' if tag == 'th' else ''
        cells = ''.join(
            f'<{tag}{attrs}>{inline(cell.strip())}</{tag}>'
            for cell in line.strip('|').split('|')
        )
        return f'<tr>{cells}</tr>'

    return '\n'.join([
        '<div class="table"><table>',
        f'<thead>{row(lines[0], "th")}</thead>',
        '<tbody>',
        *(row(line, 'td') for line in lines[2:]),
        '</tbody></table></div>',
    ])


def block(lines):
    # Legal translations use standalone language wrappers around Markdown.
    if lines in (['<div lang="ru">'], ['</div>']):
        return lines[0]
    heading = HEADING.fullmatch(lines[0])
    if len(lines) == 1 and heading:
        marks, title = heading.groups()
        level = len(marks)
        slug = re.sub(r'[^a-z0-9\s-]', '', title.lower())
        anchor = re.sub(r'\s+', '-', slug.strip())
        attr = f' id="{anchor}"' if level > 1 else ''
        return f'<h{level}{attr}>{inline(title)}</h{level}>'
    if lines[0].startswith('|'):
        return table(lines)
    items = [LIST.fullmatch(line) for line in lines]
    if all(items):
        marker = items[0][1]
        tag = 'ul' if marker == '-' else 'ol'
        # A loose list arrives one item per block: keep the source numbering.
        start = int(marker[:-1]) if tag == 'ol' else 1
        attrs = f' start="{start}"' if start != 1 else ''
        return '\n'.join([f'<{tag}{attrs}>', *(f'<li>{inline(item[2])}</li>' for item in items), f'</{tag}>'])
    paragraph = '\n'.join(
        inline(line.rstrip()) + ('<br>' if line.endswith('  ') else '')
        for line in lines
    )
    return f'<p>{paragraph}</p>'


def render(markdown):
    title = markdown.splitlines()[0].removeprefix('# ')
    body = '\n'.join(block(part.splitlines()) for part in re.split(r'\n[ \t]*\n+', markdown.strip()))
    return f'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{escape(title)}</title>
  <style>
    body {{ font: 1rem/1.6 system-ui, sans-serif; margin: auto; max-width: 62rem; padding: 1rem; }}
    .table {{ overflow-x: auto; }}
    table {{ border-collapse: collapse; }}
    th, td {{ border: 1px solid; padding: .5rem; text-align: left; vertical-align: top; }}
  </style>
</head>
<body>
<main>
{body}
</main>
</body>
</html>
'''


def main():
    for name, output in PAGES.items():
        markdown = (ROOT / 'docs/legal' / name).read_text(encoding='utf-8')
        html = render(markdown)
        target = ROOT / 'packages/landing' / output
        with NamedTemporaryFile(mode='w', encoding='utf-8', dir=target.parent, delete=False) as out:
            temporary = Path(out.name)
            try:
                out.write(html)
                out.close()
                temporary.chmod(0o644)
                temporary.replace(target)
            finally:
                temporary.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
