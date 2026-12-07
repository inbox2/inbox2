import { useState, useCallback, useRef, useEffect } from 'react';

// Multi-select for the column views (unified inbox + search results).
// Cmd/ctrl-click toggles a row, shift-click extends a range, a plain click
// clears the selection and falls through to "open this conversation".
//
// Selection is per column: each lane is a different channel (and a different
// backend write path), so an anchor in another column resets rather than
// building a cross-channel batch.
//
// `openId` is the conversation open in the reading pane right now (however it
// got there: click, keyboard, restore). It looks selected, so it is the first
// member of a batch that begins with a cmd/ctrl-click in its column.
export default function useColumnSelection(openId = null) {
  const [selectedIds, setSelectedIds] = useState(() => new Set());
  const anchorRef = useRef(null); // { columnKey, index }
  const openIdRef = useRef(openId);
  useEffect(() => { openIdRef.current = openId; }, [openId]);
  // True once a batch has begun; an emptied batch stays empty until cleared.
  const batchBegunRef = useRef(false);

  const clearSelection = useCallback(() => {
    setSelectedIds(new Set());
    anchorRef.current = null;
    batchBegunRef.current = false;
  }, []);

  // Returns true when the click was a selection gesture — the caller should
  // then NOT open/select the conversation.
  const handleRowClick = useCallback((conv, e, columnConvs, index) => {
    const columnKey = conv.accountKey;
    const sameColumn = anchorRef.current?.columnKey === columnKey;

    if (e?.shiftKey && sameColumn) {
      const from = Math.min(anchorRef.current.index, index);
      const to = Math.max(anchorRef.current.index, index);
      setSelectedIds(new Set(columnConvs.slice(from, to + 1).map(c => c.id)));
      return true;
    }
    if (e?.metaKey || e?.ctrlKey) {
      // A batch that begins here (or restarts in another column) takes the open
      // row with it when that row is in this column.
      const begins = !batchBegunRef.current || !sameColumn;
      batchBegunRef.current = true;
      const opened = openIdRef.current;
      setSelectedIds(prev => {
        const next = sameColumn ? new Set(prev) : new Set();
        if (begins && next.size === 0 && opened && opened !== conv.id && columnConvs.some(c => c.id === opened)) {
          next.add(opened);
        }
        if (next.has(conv.id)) next.delete(conv.id);
        else next.add(conv.id);
        return next;
      });
      anchorRef.current = { columnKey, index };
      return true;
    }
    clearSelection();
    anchorRef.current = { columnKey, index };
    return false;
  }, [clearSelection]);

  // Right-click keeps a selection the row belongs to (menu acts on the batch);
  // anywhere else it drops back to the single row under the cursor.
  const keepOrResetSelection = useCallback((conv) => {
    if (!selectedIds.has(conv.id)) clearSelection();
  }, [selectedIds, clearSelection]);

  return { selectedIds, clearSelection, handleRowClick, keepOrResetSelection };
}
