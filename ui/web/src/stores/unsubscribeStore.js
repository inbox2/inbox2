import { create } from 'zustand';
import {
  UNSUB_AGENT, UNSUB_STATUS, isPending, scanNewsletters, startUnsubscribe, stopUnsubscribe, onUnsubscribeProgress,
} from '../lib/unsubscribe';
import { detectLocalAgents } from '../lib/localAgents';
import log from '../lib/log';

export const UNSUB_PHASE = { SCANNING: 'scanning', PICK: 'pick', RUNNING: 'running' };

let listening = null; // the promise of the one progress listener

/**
 * The unsubscribe dialog: one global instance (routes.jsx), opened from the
 * command palette (scan, pick, run) or from a message's menu (run that one).
 *
 * `senders` is the list on screen; `progress[address]` is what the engine last
 * said about it. The engine's queue outlives the dialog: closing it does not
 * stop the work, and reopening shows where it stands.
 */
const useUnsubscribeStore = create((set, get) => ({
  open: false,
  phase: UNSUB_PHASE.SCANNING,
  senders: [],
  unticked: {},   // id → true for the newsletters the person keeps
  progress: {},   // id → { status, detail, link }
  hasAgent: true, // an agent is switched on (else the links come back by hand)
  error: '',
  onDelete: null, // deletes the mail of a one-sender run (set by the menu that started it)

  listen: () => {
    listening ||= onUnsubscribeProgress((p) => {
      set((s) => ({ progress: { ...s.progress, [p.id]: p } }));
    }).catch((e) => { listening = null; log.warn('Unsubscribe', `listen failed: ${e?.message || e}`); });
    return listening;
  },

  // Command palette: look for newsletters, then let the person choose.
  // A batch that is still going: the list on screen is the engine's queue.
  busy: () => {
    const { phase, senders, progress } = get();
    return phase === UNSUB_PHASE.RUNNING && senders.some((n) => isPending(progress[n.id]?.status || UNSUB_STATUS.QUEUED));
  },

  openScan: async () => {
    await get().listen();
    // Show the running batch again: a new scan would drop it from the screen.
    if (get().busy()) { set({ open: true }); return; }
    set({ open: true, phase: UNSUB_PHASE.SCANNING, senders: [], unticked: {}, progress: {}, error: '', onDelete: null });
    try {
      const [senders, agents] = await Promise.all([scanNewsletters(), detectLocalAgents()]);
      // A message's Unsubscribe started meanwhile: its list stays on screen.
      if (get().phase !== UNSUB_PHASE.SCANNING) return;
      set({
        senders,
        phase: UNSUB_PHASE.PICK,
        hasAgent: agents.some((a) => a.adapter_id === UNSUB_AGENT && a.installed && a.enabled),
      });
    } catch (e) {
      log.warn('Unsubscribe', `scan failed: ${e?.message || e}`);
      set({ phase: UNSUB_PHASE.PICK, error: 'Couldn’t read your inbox.' });
    }
  },

  toggle: (id) => set((s) => ({ unticked: { ...s.unticked, [id]: !s.unticked[id] } })),
  setAll: (ticked) => set((s) => ({
    unticked: ticked ? {} : Object.fromEntries(s.senders.map((n) => [n.id, true])),
  })),

  // Run what is still ticked.
  startPicked: async () => {
    const { senders, unticked } = get();
    const picked = senders.filter((n) => !unticked[n.id]);
    if (!picked.length) return;
    set({ senders: picked, phase: UNSUB_PHASE.RUNNING, progress: {} });
    await get().run(picked);
  },

  // A message's menu: unsubscribe from this one sender.
  startOne: async (sender, { onDelete = null } = {}) => {
    await get().listen(); // a one-click result can come before a late listener
    if (get().busy()) {
      // Joins the queue that is already on screen.
      const known = get().senders.some((n) => n.id === sender.id);
      // More than one sender on screen: Delete would not say whose mail.
      set((s) => ({ open: true, onDelete: null, senders: known ? s.senders : [...s.senders, sender] }));
      if (known) return;
    } else {
      set({ open: true, phase: UNSUB_PHASE.RUNNING, senders: [sender], unticked: {}, progress: {}, error: '', onDelete });
    }
    await get().run([sender]);
  },

  run: async (senders) => {
    try {
      await startUnsubscribe(senders.map(({ id, address, name, message_key, account_key }) => (
        { id, address, name: name || '', message_key, account_key }
      )));
    } catch (e) {
      log.warn('Unsubscribe', `start failed: ${e?.message || e}`);
      const failed = { status: UNSUB_STATUS.FAILED, detail: 'Couldn’t start. Try again.' };
      set((s) => ({ progress: { ...s.progress, ...Object.fromEntries(senders.map((n) => [n.id, failed])) } }));
    }
  },

  stop: () => stopUnsubscribe().catch(() => {}),
  close: () => set({ open: false }),
}));

export default useUnsubscribeStore;
