// Agent list rows, used by the "@" pop-up (mentions.js). The searchable picker of
// Phase 8 was removed: agents are chosen only by @, and an untagged message goes
// to the chat's agent, which is agentcore.defaultAgent for a new chat (main.js).
(function (app) {
  const { el } = app.dom;

  // Text with every match of query wrapped in <mark> (text nodes only, never HTML)
  function highlighted(text, query) {
    const fragment = document.createDocumentFragment();
    const lower = text.toLowerCase();
    let at = 0;
    for (let found = query ? lower.indexOf(query) : -1; found !== -1; found = lower.indexOf(query, at)) {
      fragment.append(document.createTextNode(text.slice(at, found)), el('mark', '', text.slice(found, found + query.length)));
      at = found + query.length;
    }
    fragment.append(document.createTextNode(text.slice(at)));
    return fragment;
  }

  // One agent row (name, protocol, description; matches highlighted). Also used
  // by the "@" pop-up (mentions.js).
  function agentRow(option, index, query, { onChoose, onHover, idPrefix = 'agent-option' }) {
    const item = el('li', 'agent-option' + (option.selected ? ' current' : ''));
    item.id = `${idPrefix}-${index}`;
    item.setAttribute('role', 'option');
    item.setAttribute('aria-selected', String(option.selected));
    const top = el('div', 'top');
    const name = el('span', 'name');
    name.appendChild(highlighted(option.textContent, query));
    top.append(name, el('span', 'proto', option.dataset.protocol || '?'));
    item.appendChild(top);
    if (option.title) {
      const description = el('div', 'desc');
      description.appendChild(highlighted(option.title, query));
      item.appendChild(description);
    }
    // mousedown would move focus out of the text box and close the list
    item.addEventListener('mousedown', (event) => event.preventDefault());
    item.addEventListener('click', () => onChoose(option));
    item.addEventListener('mousemove', () => onHover(index));
    return item;
  }

  // The highlighted row of an agent list, moved with ↑/↓ (wrapping) or the mouse,
  // and scrolled into view. onMove(row) runs when it moves. Also used by mentions.js.
  function rowCursor(list, onMove) {
    let index = 0;
    const rows = () => list.querySelectorAll('.agent-option');
    const cursor = {
      get index() { return index; },
      set(i) {
        index = i;
        rows().forEach((row, n) => row.classList.toggle('active', n === i));
        const row = rows()[i];
        if (row) {
          row.scrollIntoView?.({ block: 'nearest' });
          if (onMove) onMove(row);
        }
      },
      step(delta, count) { if (count) cursor.set((index + delta + count) % count); },
      // The list was re-rendered with `count` rows: keep the highlight on a row that exists
      fit(count) { cursor.set(Math.min(index, Math.max(0, count - 1))); },
      reset() { index = 0; }
    };
    return cursor;
  }

  app.picker = { agentRow, rowCursor };
})(window.AgentCore);
