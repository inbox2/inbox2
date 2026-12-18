import { useEffect, useState } from 'react'
import Button from '../Button/Button'
import FormField, { ErrorMessage } from '../FormField/FormField'
import { invoke } from '@tauri-apps/api/core'
import { discordPollNow } from '../../lib/localDiscord'
import { openLink } from '../../lib/openLink'
import styles from './AddAccountModal.module.css'

/**
 * Discord on this computer (desktop, docs/Discord.md): read only, for agents.
 * The person brings their own Discord application; Discord asks them to
 * approve it, and from then on the engine stores what their Discord client
 * shows. No tab yet, so this line is the whole surface.
 */
export default function DiscordConnect() {
  const [status, setStatus] = useState(null)
  const [open, setOpen] = useState(false)
  const [form, setForm] = useState({ clientId: '', clientSecret: '' })
  const [waiting, setWaiting] = useState(false)
  const [error, setError] = useState(null)

  // The tab bar reads the shared poll: tell it too, so the tabs follow at once.
  const refresh = () => { discordPollNow(); return invoke('discord_status').then(setStatus).catch(() => setStatus(null)) }
  useEffect(() => { refresh() }, [])

  const connect = async (e) => {
    e.preventDefault()
    setError(null)
    setWaiting(true)
    try {
      await invoke('discord_connect', form)
      setOpen(false)
      setForm({ clientId: '', clientSecret: '' })
    } catch (err) {
      setError(String(err?.message || err))
    }
    setWaiting(false)
    refresh()
  }

  if (!status) return null
  if (status.connected) {
    return (
      <p className={styles.localLink}>
        Discord is on. {status.messages} messages stored.{' '}
        <button type="button" className={styles.linkButton} onClick={() => invoke('discord_disconnect').then(refresh)}>Turn off</button>
      </p>
    )
  }
  if (!open) {
    return (
      <p className={styles.localLink}>
        <button type="button" className={styles.linkButton} onClick={() => setOpen(true)}>Use Discord on this computer</button>
        {' '}Read your server channels in a tab, and let your agents read them. Nothing is sent.
      </p>
    )
  }
  return (
    <form className={styles.localForm} onSubmit={connect}>
      <p className={styles.localLink}>
        Create an application at{' '}
        <button type="button" className={styles.linkButton} onClick={() => openLink('https://discord.com/developers/applications')}>discord.com/developers</button>
        {' '}and add http://localhost as a redirect.
      </p>
      <FormField label="Application ID" value={form.clientId} onChange={e => setForm(f => ({ ...f, clientId: e.target.value }))} required />
      <FormField label="Client secret" type="password" hint="Encrypted on this device only" value={form.clientSecret} onChange={e => setForm(f => ({ ...f, clientSecret: e.target.value }))} required />
      {error && <ErrorMessage>{error}</ErrorMessage>}
      <Button type="submit" disabled={waiting}>{waiting ? 'Approve the request in Discord' : 'Connect'}</Button>
      {!waiting && <button type="button" className={styles.linkButton} onClick={() => { setOpen(false); setError(null) }}>Cancel</button>}
    </form>
  )
}
