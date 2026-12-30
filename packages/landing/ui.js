// A translated child or attribute is a function. Re-evaluate only those
// bindings on the live page: never replay auth, analytics or form submissions.
const bindings = new WeakMap();

export function localize(node, update) {
  if (!bindings.has(node)) bindings.set(node, []);
  bindings.get(node).push(update);
  update();
}

// Keep only the current error/status binding, even after many retries.
export function changingText(node) {
  let label;
  const update = () => { node.textContent = label?.() ?? ''; };
  localize(node, update);
  return value => {
    label = value;
    update();
  };
}

export function refreshLocale(root) {
  bindings.get(root)?.forEach(update => update());
  for (const node of root.querySelectorAll('*')) {
    bindings.get(node)?.forEach(update => update());
  }
}

export function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null) continue;
    if (k === 'class') node.className = v;
    else if (k.startsWith('on') && typeof v === 'function')
      node.addEventListener(k.slice(2), v);
    else if (typeof v === 'function') localize(node, () => node.setAttribute(k, v()));
    else node.setAttribute(k, v);
  }
  for (const c of children) {
    if (c == null) continue;
    if (typeof c === 'function') {
      const text = document.createTextNode('');
      localize(node, () => { text.data = c(); });
      node.append(text);
    } else {
      node.append(c.nodeType ? c : document.createTextNode(c));
    }
  }
  return node;
}

// Both the signed-out root and /invite/:code serve /invite/* from the
// landing archive, independently of the Flutter asset root and session.
export function sceneUrl(scene) {
  return '/invite/images/art-b.svg' + (scene ? `#${scene}` : '');
}

export function screen({ scene, heading, preview, details = [], actions, footer, pager = false }) {
  const content = el('div', { class: pager ? 'content pager' : 'content' },
    el('section', { class: 'intro' },
      preview,
      el('div', { class: 'heading' }, ...heading),
      el('img', { class: 'scene', alt: '', src: sceneUrl(scene) }),
      ...details,
    ),
    actions?.length ? el('section', { class: 'panel' }, ...actions) : null,
  );
  if (!footer) return content;
  const fragment = document.createDocumentFragment();
  fragment.append(content, footer);
  return fragment;
}
