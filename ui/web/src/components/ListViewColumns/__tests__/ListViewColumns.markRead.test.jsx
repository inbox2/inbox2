// @vitest-environment jsdom
//
// The Unified and Search lists: a click on a row opens it as a click (marked
// read at once), arrow keys select without that flag (the 2.5 s dwell applies).
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';
import ListViewColumns from '../ListViewColumns';
import useMarkRead, { markOpenedByClick } from '../../../hooks/useMarkRead';
import { setMarkReadMode, MARK_READ_MODES } from '../../../lib/markReadPref';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

const convs = [
  { id: 'c1', accountKey: 'acc', read: false, subject: 'One', from_address: 'a@x.com', updated_at: '2026-11-29T20:00:00Z' },
  { id: 'c2', accountKey: 'acc', read: false, subject: 'Two', from_address: 'b@x.com', updated_at: '2026-11-29T19:00:00Z' },
];

let root, host, onSelect;

// Show `id` in a reading pane; returns the markRead spy right after it mounts.
function openInPane(id) {
  const markRead = vi.fn();
  const paneRoot = createRoot(document.createElement('div'));
  act(() => paneRoot.render(createElement(() => { useMarkRead({ conv: { id, read: false }, markRead }); return null; })));
  act(() => paneRoot.unmount());
  return markRead;
}

// The deepest element showing `text`; a click on it bubbles to the card.
function byText(text) {
  return [...host.querySelectorAll('*')].reverse().find(el => el.textContent === text);
}

function render(selectedId = null) {
  act(() => root.render(createElement(ListViewColumns, {
    conversations: convs,
    accounts: [{ key: 'acc', email: 'me@x.com', providerType: 'inbox2' }],
    channelStates: { acc: { enabled: true } },
    selectedId,
    selectedIds: new Set(),
    onSelect,
  })));
}

beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  onSelect = vi.fn();
  setMarkReadMode(MARK_READ_MODES.DELAY);
  vi.spyOn(document, 'hasFocus').mockReturnValue(true);
  Element.prototype.scrollIntoView = () => {};
});

afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.restoreAllMocks();
});

describe('ListViewColumns mark-read source', () => {
  it('a row click selects it and its reading pane marks it read at once', () => {
    render();
    act(() => { byText('Two').click(); });
    expect(onSelect).toHaveBeenCalledWith(expect.objectContaining({ id: 'c2' }));
    expect(openInPane('c2')).toHaveBeenCalledWith('c2', undefined);
  });

  it('Space on a focused card opens it without the click flag', () => {
    render();
    const card = byText('Two').closest('[tabindex]');
    act(() => { card.dispatchEvent(new KeyboardEvent('keydown', { key: ' ', bubbles: true })); });
    expect(onSelect).toHaveBeenCalledWith(expect.objectContaining({ id: 'c2' }));
    expect(openInPane('c2')).not.toHaveBeenCalled();
  });

  it('arrow keys select without the click flag', () => {
    render('c1');
    act(() => { window.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true })); });
    expect(onSelect).toHaveBeenCalledWith(expect.objectContaining({ id: 'c2' }));
    expect(openInPane('c2')).not.toHaveBeenCalled(); // waits the dwell instead
  });

  it('arrowing onto a row clears an earlier click on it', () => {
    render('c1');
    markOpenedByClick('c2'); // e.g. clicked while its pane was hidden
    act(() => { window.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true })); });
    expect(openInPane('c2')).not.toHaveBeenCalled();
  });
});
