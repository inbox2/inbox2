// @vitest-environment jsdom
//
// Click opens mark read at once; keyboard selection keeps the 2.5 s dwell.
// Bare React root, same as usePaneMode.test.js.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';
import useMarkRead, { markOpenedByClick, clearOpenedByClick } from '../useMarkRead';
import useConversationSelection from '../useConversationSelection';
import { setMarkReadMode, MARK_READ_MODES, DEFAULT_MARK_READ_DELAY } from '../../lib/markReadPref';

vi.mock('../../stores/navigationStore', () => ({
  default: { getState: () => ({ navigateTo: () => {} }) },
}));

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

let root;
let markRead;

// One mounted reading pane, re-rendered with each conversation (like a list).
function Pane({ conv, enabled }) { useMarkRead({ conv, enabled, markRead }); return null; }
function show(conv, enabled = true) {
  act(() => root.render(createElement(Pane, { conv, enabled })));
}

beforeEach(() => {
  vi.useFakeTimers();
  vi.spyOn(document, 'hasFocus').mockReturnValue(true);
  setMarkReadMode(MARK_READ_MODES.DELAY);
  markRead = vi.fn();
  root = createRoot(document.createElement('div'));
});

afterEach(() => {
  act(() => root.unmount());
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const advance = (ms) => act(() => { vi.advanceTimersByTime(ms); });

describe('useMarkRead', () => {
  it('a clicked conversation is marked read immediately', () => {
    markOpenedByClick('c1');
    show({ id: 'c1', read: false });
    expect(markRead).toHaveBeenCalledWith('c1', undefined);
  });

  it('a keyboard-selected conversation waits the 2.5 s dwell', () => {
    show({ id: 'c2', read: false });
    expect(markRead).not.toHaveBeenCalled();
    advance(DEFAULT_MARK_READ_DELAY * 1000 - 1);
    expect(markRead).not.toHaveBeenCalled();
    advance(1);
    expect(markRead).toHaveBeenCalledWith('c2', undefined);
  });

  it('arrowing away within the dwell leaves the row unread', () => {
    show({ id: 'c3', read: false });
    advance(1000);
    show({ id: 'c4', read: false });
    advance(1600);
    expect(markRead).not.toHaveBeenCalledWith('c3', undefined);
  });

  it('a click is used once: arrowing back to that row later waits the dwell', () => {
    markOpenedByClick('c5');
    show({ id: 'c5', read: false });
    show({ id: 'c6', read: false });
    advance(DEFAULT_MARK_READ_DELAY * 1000); // c6 read by dwell
    markRead.mockClear();
    show({ id: 'c5', read: false });
    expect(markRead).not.toHaveBeenCalled();
    advance(DEFAULT_MARK_READ_DELAY * 1000);
    expect(markRead).toHaveBeenCalledWith('c5', undefined);
  });

  it('a click on another row does not speed up the keyboard row', () => {
    markOpenedByClick('other');
    show({ id: 'c7', read: false });
    expect(markRead).not.toHaveBeenCalled();
  });

  it('"never" stays manual even for a click', () => {
    setMarkReadMode(MARK_READ_MODES.NEVER);
    markOpenedByClick('c8');
    show({ id: 'c8', read: false });
    advance(10_000);
    expect(markRead).not.toHaveBeenCalled();
  });
});

describe('useConversationSelection click', () => {
  function selection(convs) {
    const out = {};
    act(() => root.render(createElement(() => {
      Object.assign(out, useConversationSelection({ orderedConversations: convs, selectedId: null, setWasUnread: () => {} }));
      return null;
    })));
    return out;
  }

  it('a plain click flags the row, so it is marked read as soon as it shows', () => {
    const convs = [{ id: 'a', read: false }, { id: 'b', read: false }];
    const sel = selection(convs);
    act(() => sel.handleConversationClick(convs[1], 1, { type: 'click' }));
    show({ id: 'b', read: false });
    expect(markRead).toHaveBeenCalledWith('b', undefined);
  });

  it('a keyboard open (no click event) keeps the dwell', () => {
    const convs = [{ id: 'a', read: false }];
    const sel = selection(convs);
    act(() => sel.handleConversationClick(convs[0], 0, {}));
    show({ id: 'a', read: false });
    expect(markRead).not.toHaveBeenCalled();
  });

  it('cmd-click (multi-select) does not open or flag the row', () => {
    const convs = [{ id: 'a', read: false }, { id: 'b', read: false }];
    const sel = selection(convs);
    act(() => sel.handleConversationClick(convs[0], 0, { type: 'click', metaKey: true }));
    show({ id: 'a', read: false });
    expect(markRead).not.toHaveBeenCalled();
  });
});

describe('useMarkRead re-click and stale clicks', () => {
  it('clicking the row that is already open (still unread) marks it at once', () => {
    show({ id: 'r1', read: false });
    expect(markRead).not.toHaveBeenCalled();
    act(() => markOpenedByClick('r1'));
    expect(markRead).toHaveBeenCalledWith('r1', undefined);
  });

  it('a click whose row never opened does not speed up a later keyboard visit', () => {
    markOpenedByClick('s1');
    show({ id: 's2', read: false }); // another selection happened instead
    show({ id: 's1', read: false }); // keyboard visit later
    expect(markRead).not.toHaveBeenCalled();
  });

  it('the click flag survives the detail pane loading (no conversation yet)', () => {
    markOpenedByClick('l1');
    show(null);
    show({ id: 'l1', read: false });
    expect(markRead).toHaveBeenCalledWith('l1', undefined);
  });
});

describe('useMarkRead click flag and unrelated updates', () => {
  it('a read-state update of the previous row does not consume the pending click', () => {
    show({ id: 'p1', read: false });
    markOpenedByClick('p2');           // clicked p2; its detail is still loading
    show({ id: 'p1', read: true });    // p1 changes underneath (sync)
    show({ id: 'p2', read: false });   // p2 opens
    expect(markRead).toHaveBeenCalledWith('p2', undefined);
  });
});

describe('useMarkRead with a hidden pane', () => {
  it('re-clicking the selected row while the pane is closed marks it once the pane opens', () => {
    show({ id: 'h1', read: false }, false); // selected, floating pane closed
    act(() => markOpenedByClick('h1'));      // re-click reopens the pane
    expect(markRead).not.toHaveBeenCalled();
    show({ id: 'h1', read: false }, true);
    expect(markRead).toHaveBeenCalledWith('h1', undefined);
  });

  it('arrowing to another row while the pane is closed drops the pending click', () => {
    show({ id: 'k1', read: false }, false);
    act(() => markOpenedByClick('k1'));
    show({ id: 'k2', read: false }, false); // keyboard moves on
    show({ id: 'k1', read: false }, false); // and back
    show({ id: 'k1', read: false }, true);  // pane opens
    expect(markRead).not.toHaveBeenCalled();
  });

  it('keyboard navigation drops a pending click: clearing the selection then arrowing back waits the dwell', () => {
    show({ id: 'x1', read: false }, false);
    act(() => markOpenedByClick('x1'));
    show(null, false);                      // selection cleared
    clearOpenedByClick();                   // what the arrow-key handlers call
    show({ id: 'x1', read: false }, true);  // keyboard back, pane open
    expect(markRead).not.toHaveBeenCalled();
  });

  it('a slow detail load and unrelated typing keep the click', () => {
    markOpenedByClick('x2');
    show(null);
    act(() => { window.dispatchEvent(new KeyboardEvent('keydown', { key: 'a' })); });
    advance(10_000);
    show({ id: 'x2', read: false });
    expect(markRead).toHaveBeenCalledWith('x2', undefined);
  });
});
