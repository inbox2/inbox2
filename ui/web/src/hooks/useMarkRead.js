// Marks the conversation currently shown in a reading pane as read, following
// the user's Outlook-style preference (see lib/markReadPref.js):
//
//   immediate         — mark read as soon as it's displayed
//   delay (default 2.5s) — mark read after it's been displayed N seconds; the
//                        timer only runs while the window is focused & visible,
//                        and is cancelled if the selection changes first. A
//                        conversation opened by a mouse click is marked at once:
//                        the dwell is for keyboard navigation, which skims past
//                        rows (Waseem, 2026-11-29: Ali's clicked mail stayed unread)
//   selection-change   — mark the PREVIOUS item read when selection moves off it
//   never              — manual only
//
// `conv` is the displayed conversation as `{ id, read, accountKey }` (or null).
// `markRead(id, accountKey)` performs the actual mutation and must be stable.
import { useEffect, useRef } from 'react';
import useMarkReadPref, { MARK_READ_MODES } from '../lib/markReadPref';

// The conversation the user last opened with a click. A row's click handler
// sets it just before selecting; the hook consumes it when that conversation
// is displayed, and drops it when another one is displayed instead. A click on
// the row already open changes no selection, so mounted hooks are told directly.
// Module-level so every list (inbox, unified, search) can flag a click without
// threading a prop through each page.
// Keyboard navigation drops a pending click when it moves the selection
// (clearOpenedByClick), so no path (selection cleared, pane toggled, keyboard
// detour) carries a click to a later keyboard visit; a slow detail load or
// unrelated typing keeps it meanwhile.
let clickedId = null;
const clickListeners = new Set();
export function markOpenedByClick(id) {
  clickedId = id;
  clickListeners.forEach((fn) => fn(id));
}
export function clearOpenedByClick() { clickedId = null; }
function takeClick(id) {
  if (id == null) return false; // detail still loading: keep the flag
  const hit = clickedId === id;
  clickedId = null;
  return hit;
}

export default function useMarkRead({ conv, enabled = true, markRead }) {
  const { mode, delaySeconds } = useMarkReadPref();

  // Previously displayed item, for selection-change mode.
  const prevRef = useRef(null);
  const wasEnabledRef = useRef(false);

  // Hold markRead in a ref so its identity churning (e.g. it closes over a
  // frequently-changing conversation list) doesn't tear down and restart the
  // dwell timer on every list update.
  const markReadRef = useRef(markRead);
  useEffect(() => { markReadRef.current = markRead; }, [markRead]);

  // Last id auto-marked. If the mutation fails (or a sync reverts it) the item
  // goes unread again, which would restart the dwell timer and re-mark it in a
  // loop — one auto-mark per displayed conversation instead. Single slot, so
  // re-selecting it later (or after a manual mark-unread + moving away) marks
  // again; a manual mark-unread on the item you're reading stays unread.
  const markedRef = useRef(null);
  const doMark = (id, accountKey) => {
    if (markedRef.current === id) return;
    markedRef.current = id;
    markReadRef.current?.(id, accountKey);
  };

  const id = conv?.id ?? null;
  const accountKey = conv?.accountKey;
  const unread = conv ? !conv.read : false;

  // A click on the conversation already displayed: mark it now (a click is an
  // explicit read, so it also overrides the one-auto-mark guard).
  const liveRef = useRef({ id: null });
  useEffect(() => {
    liveRef.current = { id, accountKey, unread, active: enabled && (mode === MARK_READ_MODES.DELAY || mode === MARK_READ_MODES.IMMEDIATE) };
  }, [id, accountKey, unread, enabled, mode]);
  useEffect(() => {
    const onClick = (cid) => {
      const cur = liveRef.current;
      if (!cur.id || cur.id !== cid) return;
      if (!cur.active) return; // pane hidden: keep the flag for when it opens
      clickedId = null;
      if (!cur.unread) return;
      markedRef.current = cid;
      markReadRef.current?.(cid, cur.accountKey);
    };
    clickListeners.add(onClick);
    return () => clickListeners.delete(onClick);
  }, []);

  useEffect(() => {
    const prev = prevRef.current;
    // Record what's displayed now (used as "previous" on the next change).
    prevRef.current = id ? { id, accountKey, unread } : null;

    // A pending click is settled only when the shown conversation changes or
    // the pane becomes active (a re-click can reopen a hidden pane); a
    // read-state update of the one still shown must not consume it.
    const idChanged = (prev?.id ?? null) !== id;
    const becameEnabled = enabled && !wasEnabledRef.current;
    wasEnabledRef.current = enabled;
    // Another conversation shown (even with the pane hidden): a click on some
    // other row is stale. A click on this one waits for the pane to open.
    if (idChanged && id != null && clickedId !== id) clickedId = null;
    if (!enabled || mode === MARK_READ_MODES.NEVER) return;
    const viaClick = (idChanged || becameEnabled) && takeClick(id);

    if (mode === MARK_READ_MODES.SELECTION_CHANGE) {
      // Selection moved off `prev` → mark it read (if it was still unread).
      if (prev && prev.id !== id && prev.unread) doMark(prev.id, prev.accountKey);
      return;
    }

    // immediate / delay operate on the item displayed now.
    if (!id || !unread) return;

    if (mode === MARK_READ_MODES.IMMEDIATE || viaClick) {
      doMark(id, accountKey);
      return;
    }

    // delay — focus-gated dwell timer.
    let timer = null;
    const isFocused = () => document.hasFocus() && !document.hidden;
    const start = () => {
      if (timer || !isFocused()) return;
      timer = setTimeout(() => doMark(id, accountKey), delaySeconds * 1000);
    };
    const stop = () => { clearTimeout(timer); timer = null; };
    const onFocusChange = () => { isFocused() ? start() : stop(); };

    start();
    window.addEventListener('focus', onFocusChange);
    window.addEventListener('blur', onFocusChange);
    document.addEventListener('visibilitychange', onFocusChange);
    return () => {
      stop();
      window.removeEventListener('focus', onFocusChange);
      window.removeEventListener('blur', onFocusChange);
      document.removeEventListener('visibilitychange', onFocusChange);
    };
  }, [enabled, mode, delaySeconds, id, accountKey, unread]);
}
