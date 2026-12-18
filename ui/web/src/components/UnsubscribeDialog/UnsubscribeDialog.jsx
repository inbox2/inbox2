import Modal from '../Modal/Modal'
import Button from '../Button/Button'
import Checkbox from '../Checkbox/Checkbox'
import Spinner from '../Spinner'
import { UNSUB_STATUS, isPending } from '../../lib/unsubscribe'
import { UNSUB_PHASE } from '../../stores/unsubscribeStore'
import styles from './UnsubscribeDialog.module.css'

const STATUS_LABEL = {
  [UNSUB_STATUS.QUEUED]: 'Waiting',
  [UNSUB_STATUS.DONE]: 'Unsubscribed',
  [UNSUB_STATUS.MANUAL]: 'Needs you',
  [UNSUB_STATUS.FAILED]: 'Didn’t work',
  [UNSUB_STATUS.SKIPPED]: 'Skipped',
}

/**
 * Unsubscribe from newsletters: pick the senders (all ticked to start), then
 * watch each one go. Presentational: the store (stores/unsubscribeStore.js)
 * feeds it, so the stories can show every state.
 *
 *   phase     — scanning | pick | running
 *   senders   — [{ id, address, name, count }]
 *   unticked  — { id: true } for the senders to keep
 *   onDelete  — deletes the mail the run started from; offered when it has ended
 *   progress  — { id: { status, detail, link, steps } }; `steps` is the app's
 *               own record of what it did, in order
 */
export default function UnsubscribeDialog({
  open, phase, senders, unticked, progress, hasAgent, error,
  onToggle, onSetAll, onStart, onStop, onOpenLink, onClose, onDelete,
}) {
  const picked = senders.filter((n) => !unticked[n.id]).length
  const statusOf = (n) => progress[n.id]?.status || UNSUB_STATUS.QUEUED
  const finished = senders.filter((n) => !isPending(statusOf(n))).length
  const running = phase === UNSUB_PHASE.RUNNING && finished < senders.length

  return (
    <Modal open={open} onClose={onClose} className={styles.panel} titleId="unsubscribe-title">
      <h2 id="unsubscribe-title" className={styles.title}>Unsubscribe from newsletters</h2>

      {phase === UNSUB_PHASE.SCANNING && (
        <p className={styles.note} role="status"><Spinner size="md" label="" /> Looking for newsletters…</p>
      )}

      {phase === UNSUB_PHASE.PICK && (
        <>
          {error && <p className={styles.error} role="alert">{error}</p>}
          {!error && senders.length === 0 && <p className={styles.note}>No newsletters in your inbox.</p>}
          {senders.length > 0 && (
            <>
              <div className={styles.intro}>
                <span>Untick the newsletters you want to keep.</span>
                <Button variant="link" onClick={() => onSetAll(picked === 0)}>
                  {picked === 0 ? 'Select all' : 'Select none'}
                </Button>
              </div>
              <ul className={styles.list}>
                {senders.map((n) => (
                  <li key={n.id} className={styles.row}>
                    <Checkbox checked={!unticked[n.id]} onChange={() => onToggle(n.id)} className={styles.pick}>
                      <span className={styles.name} dir="auto">{n.name}</span>
                      <span className={styles.address}>{n.address}</span>
                    </Checkbox>
                    <span className={styles.count}>{n.count === 1 ? '1 email' : `${n.count} emails`}</span>
                  </li>
                ))}
              </ul>
              {!hasAgent && (
                <p className={styles.hint}>Switch on Claude Code in Settings, or finish some senders yourself.</p>
              )}
            </>
          )}
          <div className={styles.footer}>
            <Button variant="secondary" onClick={onClose}>Cancel</Button>
            {senders.length > 0 && (
              <Button onClick={onStart} disabled={picked === 0}>Unsubscribe from {picked}</Button>
            )}
          </div>
        </>
      )}

      {phase === UNSUB_PHASE.RUNNING && (
        <>
          <ul className={styles.list} aria-live="polite">
            {senders.map((n) => {
              const p = progress[n.id] || {}
              const status = statusOf(n)
              const working = status === UNSUB_STATUS.WORKING
              return (
                <li key={n.id} className={styles.row}>
                  <div className={styles.who}>
                    <span className={styles.name} dir="auto">{n.name || n.address}</span>
                    <span className={styles.state} data-status={status}>
                      {working ? <Spinner size="sm" label="" /> : <span className={styles.dot} aria-hidden="true" />}
                      {working ? 'Working' : STATUS_LABEL[status]}
                      {!working && p.detail ? <span className={styles.detail}>{p.detail}</span> : null}
                    </span>
                    {p.steps?.length > 0 && (
                      <ol className={styles.steps} aria-label="Steps">
                        {p.steps.map((step, i) => <li key={i} dir="auto">{step}</li>)}
                      </ol>
                    )}
                  </div>
                  {p.link && status !== UNSUB_STATUS.DONE && (
                    <Button variant="secondary" onClick={() => onOpenLink(p.link)}>Open page</Button>
                  )}
                </li>
              )
            })}
          </ul>
          <div className={styles.footer}>
            <span className={styles.tally}>{finished} of {senders.length}</span>
            {running
              ? <Button variant="secondary" onClick={onStop}>Stop</Button>
              : (
                <>
                  {onDelete && <Button variant="secondary" onClick={onDelete}>Delete email</Button>}
                  <Button onClick={onClose}>Done</Button>
                </>
              )}
          </div>
        </>
      )}
    </Modal>
  )
}
