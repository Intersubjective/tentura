/// The card page the sign-in flow shows outside the app. [title] and [heading]
/// are plain text of ours, [body] is the markup below the heading.
String renderAuthPageShell({
  required bool ru,
  required String title,
  required String heading,
  required String body,
  String? eyebrow,
}) =>
    '''
<!DOCTYPE html>
<html lang="${ru ? 'ru' : 'en'}">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <title>$title</title>
  <style>
    :root {
      --bg: #0f1115;
      --card: #181b22;
      --fg: #f5f6f8;
      --muted: #9aa3b2;
      --accent: #5b8cff;
      --accent-fg: #fff;
      --radius: 14px;
    }
    * { box-sizing: border-box; }
    html, body { margin: 0; height: 100%; }
    body {
      background: var(--bg);
      color: var(--fg);
      font: 16px/1.5 -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
      -webkit-font-smoothing: antialiased;
    }
    main {
      min-height: 100%;
      display: grid;
      place-items: center;
      padding: 24px;
    }
    .card {
      width: 100%;
      max-width: 420px;
      background: var(--card);
      border-radius: var(--radius);
      padding: 28px 24px 24px;
      text-align: center;
      box-shadow: 0 10px 40px rgba(0, 0, 0, 0.35);
    }
    .eyebrow {
      font-size: 13px;
      font-weight: 600;
      letter-spacing: 0.06em;
      text-transform: uppercase;
      color: var(--accent);
      margin: 0 0 8px;
    }
    h1 { font-size: 20px; margin: 8px 0 6px; }
    p { color: var(--muted); margin: 6px 0 16px; }
    .hint { font-size: 13px; margin-top: 12px; }
    .btn {
      font-family: inherit;
      display: block;
      width: 100%;
      padding: 14px 16px;
      margin: 8px 0 0;
      border: 0;
      border-radius: 10px;
      font-size: 16px;
      font-weight: 600;
      cursor: pointer;
      text-decoration: none;
      text-align: center;
    }
    .btn-primary { background: var(--accent); color: var(--accent-fg); }
    .btn-secondary {
      background: transparent;
      color: var(--fg);
      border: 1px solid #2a2f3a;
    }
    .btn:hover { filter: brightness(1.08); }
    .btn:focus-visible {
      outline: 2px solid var(--accent);
      outline-offset: 2px;
    }
    @media (prefers-reduced-motion: reduce) {
      .btn:hover { filter: none; }
    }
  </style>
</head>
<body>
  <main>
    <section class="card" aria-labelledby="auth-page-title">
      ${eyebrow == null ? '' : '<p class="eyebrow">$eyebrow</p>'}
      <h1 id="auth-page-title">$heading</h1>
$body
    </section>
  </main>
</body>
</html>
''';
