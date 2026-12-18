import { useEffect, useState } from 'react';
import { newsletterInThread } from '../lib/unsubscribe';
import useUnsubscribeStore from '../stores/unsubscribeStore';

/**
 * Unsubscribe for a thread's right-click menu: the handler when the thread (in a
 * connected mailbox, on the desktop) has mail with an unsubscribe footer, else
 * undefined, and the menu leaves the item out. `onDelete(conv)` deletes the
 * thread: the dialog offers it when the unsubscribe has ended.
 */
export default function useThreadUnsubscribe(conv, onDelete) {
  const key = conv?.key || conv?.id || null;
  const [found, setFound] = useState(null); // { key, sender }
  useEffect(() => {
    if (!key) return undefined;
    let live = true;
    newsletterInThread(key).then((sender) => { if (live) setFound({ key, sender }); }).catch(() => {});
    return () => { live = false; };
  }, [key]);
  const sender = found?.key === key ? found.sender : null;
  return sender
    ? () => useUnsubscribeStore.getState().startOne(sender, { onDelete: onDelete && (() => onDelete(conv)) })
    : undefined;
}
