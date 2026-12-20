import { useState } from 'react';
import Modal from '../Modal/Modal';
import Button from '../Button/Button';
import FormField from '../FormField/FormField';
import IconButton from '../IconButton';
import DropdownMenu from '../DropdownMenu/DropdownMenu';
import { PASTELS } from '../../lib/calendarColors';
import { TASK, runCalendar } from '../../lib/calendarManage';
import dialog from '../ConfirmDialog/ConfirmDialog.module.css';
import styles from './CalendarManage.module.css';

export function ManageError({ error, onReconnect }) {
  if (!error) return null;
  return (
    <div className={styles.error} role="alert">
      <span className={styles.errorDot} />
      <span className={styles.errorText}>{error.message}</span>
      {error.reconnect && <Button variant="secondary" className={styles.reconnect} onClick={onReconnect}>Reconnect</Button>}
    </div>
  );
}

/** The … menu of one calendar. Rename and Delete are the owner's; the main calendar has no Delete. */
export function CalendarRowMenu({ cal, onTask, onHide, onUnsubscribe }) {
  const items = [
    cal.is_owned && { value: 'rename', label: 'Rename', icon: 'pencil', onSelect: () => onTask(TASK.RENAME) },
    { value: 'colour', label: 'Change colour', icon: 'circle.fill', onSelect: () => onTask(TASK.COLOUR) },
    { value: 'hide', label: 'Hide', icon: 'eye.slash', onSelect: onHide },
    cal.is_owned && !cal.is_primary && { value: 'delete', label: 'Delete', icon: 'trash', danger: true, onSelect: () => onTask(TASK.DELETE) },
    !cal.is_owned && { value: 'unsubscribe', label: 'Unsubscribe', icon: 'minus.circle', onSelect: onUnsubscribe },
  ].filter(Boolean);
  return (
    // The row itself toggles the calendar; a click in the menu must not.
    <span role="presentation" className={styles.rowMenu} onClick={(e) => e.stopPropagation()}>
      <DropdownMenu
        trigger={<IconButton icon="ellipsis" size="sm" aria-label={`Manage ${cal.name}`} />}
        items={items}
      />
    </span>
  );
}

/** The + menu of a Google account: a new calendar, or someone else's by its address. */
export function AccountCalendarMenu({ label, onTask }) {
  return (
    <span role="presentation" className={styles.rowMenu} onClick={(e) => e.stopPropagation()}>
      <DropdownMenu
        trigger={<IconButton icon="plus" size="sm" aria-label={`Add a calendar to ${label}`} />}
        items={[
          { value: 'create', label: 'New calendar', icon: 'calendar', onSelect: () => onTask(TASK.CREATE) },
          { value: 'subscribe', label: 'Add a calendar by address', icon: 'link', onSelect: () => onTask(TASK.SUBSCRIBE) },
        ]}
      />
    </span>
  );
}

const COPY = {
  [TASK.CREATE]: { title: 'New calendar', field: 'Name', confirm: 'Create' },
  [TASK.SUBSCRIBE]: { title: 'Add a calendar by address', field: 'Calendar address', confirm: 'Add', placeholder: 'name@example.com' },
  [TASK.RENAME]: { title: 'Rename calendar', field: 'Name', confirm: 'Rename' },
  [TASK.COLOUR]: { title: 'Change colour', confirm: 'Save' },
  [TASK.DELETE]: { title: 'Delete this calendar?', confirm: 'Delete calendar' },
};

/**
 * The dialog for one task: `{ kind, accountKey, cal? }`. It makes the call
 * itself and stays open with the error when the call fails.
 */
export function CalendarTaskDialog({ task, onClose, onReconnect }) {
  const { kind, accountKey, cal } = task;
  const copy = COPY[kind];
  const [text, setText] = useState(kind === TASK.RENAME ? cal.name : '');
  const [colour, setColour] = useState(cal?.color || PASTELS[0]);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e?.preventDefault();
    if (busy) return;
    setBusy(true);
    const id = { accountKey, calendarProviderId: cal?._providerId };
    const failed = await runCalendar((p) => {
      switch (kind) {
        case TASK.CREATE: return p.createCalendar({ accountKey, name: text.trim() });
        case TASK.SUBSCRIBE: return p.subscribeCalendar({ accountKey, calendarId: text.trim() });
        case TASK.RENAME: return p.updateCalendar({ ...id, name: text.trim() });
        case TASK.COLOUR: return p.setCalendarAppearance({ ...id, appearance: { background_color: colour } });
        default: return p.deleteCalendar(id);
      }
    });
    setBusy(false);
    if (failed) setError(failed); else onClose();
  };

  return (
    <Modal open onClose={onClose} showClose={false} className={dialog.dialog} aria-label={copy.title}>
      <form onSubmit={submit}>
        <div className={dialog.header}>
          <h3 className={dialog.title}>{copy.title}</h3>
        </div>
        {kind === TASK.DELETE && (
          <p className={dialog.message}>{cal.name} and all its events are deleted for everyone who uses it.</p>
        )}
        {copy.field && (
          <FormField
            className={dialog.extra}
            label={copy.field}
            aria-label={copy.field}
            value={text}
            placeholder={copy.placeholder}
            onChange={(e) => setText(e.target.value)}
          />
        )}
        {kind === TASK.COLOUR && (
          <div className={`${dialog.extra} ${styles.swatches}`} role="group" aria-label="Colour">
            {PASTELS.map((hex) => (
              <button
                key={hex}
                type="button"
                ref={(n) => n?.style.setProperty('--swatch', hex)}
                className={`${styles.swatch} ${colour.toLowerCase() === hex.toLowerCase() ? styles.swatchOn : ''}`}
                aria-label={hex}
                aria-pressed={colour.toLowerCase() === hex.toLowerCase()}
                onClick={() => setColour(hex)}
              />
            ))}
          </div>
        )}
        <ManageError error={error} onReconnect={() => { onClose(); onReconnect(accountKey); }} />
        <div className={dialog.actions}>
          <Button type="button" variant="secondary" className={dialog.confirmBtn} onClick={onClose}>Cancel</Button>
          <Button type="submit" variant={kind === TASK.DELETE ? 'danger' : undefined} className={dialog.confirmBtn} disabled={busy}>
            {copy.confirm}
          </Button>
        </div>
      </form>
    </Modal>
  );
}
