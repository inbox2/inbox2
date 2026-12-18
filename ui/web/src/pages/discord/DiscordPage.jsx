import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useNavigate, useParams } from 'react-router'
import { DndContext, closestCenter, KeyboardSensor, PointerSensor, useSensor, useSensors } from '@dnd-kit/core'
import { SortableContext, horizontalListSortingStrategy, arrayMove, sortableKeyboardCoordinates } from '@dnd-kit/sortable'
import useSortableNode from '../../hooks/useSortableNode'
import Modal from '../../components/Modal/Modal'
import ChatThread from '../../components/ChatThread/ChatThread'
import ChannelEmptyState from '../../components/ChannelEmptyState/ChannelEmptyState'
import Icon from '../../components/Icon'
import { PROVIDER } from '../../lib/providerTypes'
import { DISCORD_OPEN_COLUMNS } from '../../lib/storageKeys'
import { MEDIA } from '../../lib/waMessages'
import { discordChannels, discordMessages, discordMediaUrl, discordOpen, discordSearch, useDiscordStatus } from '../../lib/localDiscord'
import { discordHtml, MENTION_HREF } from '../../lib/discordMarkdown'
import layoutStyles from '../../styles/layout.module.css'
import laneStyles from '../../components/ListViewColumns/ListViewColumns.module.css'
// The WhatsApp tab's layout (list on the left, chats as columns) and its column header.
import waStyles from '../whatsapp/WhatsAppPage.module.css'
import paneStyles from '../../components/WaChatPane/WaChatPane.module.css'
import styles from './DiscordPage.module.css'

const PAGE = 100
// A search column's id among the open columns: `search:<query>`.
const SEARCH = 'search:'

// A click on a mention (lib/discordMarkdown.js) → the name to search for.
function mentionClicked(e) {
  const href = e.target.closest?.('a')?.getAttribute('href')
  if (!href?.startsWith(MENTION_HREF)) return null
  e.preventDefault()
  e.stopPropagation()
  return decodeURIComponent(href.slice(MENTION_HREF.length))
}

// An open channel column that reorders: hold its header, then drag it sideways (the WhatsApp tab's).
function SortableColumn({ id, children }) {
  const { ref, attributes, listeners, isDragging } = useSortableNode(id)
  return (
    <div ref={ref} className={`${laneStyles.column} ${waStyles.column} ${styles.tint}${isDragging ? ` ${waStyles.dragging}` : ''}`} data-channel-column={id}>
      {children({ ...attributes, ...listeners })}
    </div>
  )
}

// The open columns, remembered per device and per server: { [serverId]: [channelId] }.
function readOpen(serverId) {
  try {
    const ids = JSON.parse(localStorage.getItem(DISCORD_OPEN_COLUMNS) || '{}')[serverId]
    return Array.isArray(ids) ? ids.filter(id => typeof id === 'string') : []
  } catch {
    return []
  }
}
function writeOpen(serverId, ids) {
  try {
    const all = JSON.parse(localStorage.getItem(DISCORD_OPEN_COLUMNS) || '{}')
    localStorage.setItem(DISCORD_OPEN_COLUMNS, JSON.stringify({ ...all, [serverId]: ids }))
  } catch { /* private window */ }
}

function listTime(at) {
  if (!at) return ''
  const d = new Date(at)
  const now = new Date()
  if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
  return d.toLocaleDateString([], now.getFullYear() === d.getFullYear() ? { day: 'numeric', month: 'short' } : undefined)
}

// A stored Discord message (discord.rs `row_message`) → the shape ChatThread renders.
// Everyone sits on the left with their name, as in Discord. Pictures show from
// the stored copy; other files are links in the text.
function toChatMessage(m, channelNames) {
  const pictures = []
  const files = []
  m.attachments.forEach((a, i) => {
    if (a.local) pictures.push({ attachmentId: `${m.id}-${i}`, kind: MEDIA.IMAGE, url: discordMediaUrl(a.local), name: a.filename, size: a.size, aspect: 0 })
    // A link while Discord still honours it (about a day); the name stays after that.
    else files.push(a.url?.startsWith('https://') ? `[📎 ${a.filename}](${a.url})` : `📎 ${a.filename}`)
  })
  const body_plain = [m.content, m.embeds, ...files].filter(Boolean).join('\n')
  if (!body_plain && !pictures.length) return null
  return {
    id: `discord-${m.id}`,
    created_at: new Date(m.at).toISOString(),
    is_inbound: true,
    body_plain,
    body_html: discordHtml(body_plain, channelNames),
    sender_label: m.author,
    from_address: m.author,
    avatar_url: m.avatar,
    attachments: pictures,
  }
}

/** One channel as a column: its stored messages, reloaded when new ones are stored. */
/** A search as a column: the server's stored messages that match, oldest first, each with its channel. */
function SearchPane({ serverId, query, channelNames, version, onSearch, onClose, dragHandle }) {
  const [found, setFound] = useState(null)
  useEffect(() => {
    let cancelled = false
    discordSearch(serverId, query)
      .then(all => { if (!cancelled) setFound(all.reverse()) })
      .catch(() => { if (!cancelled) setFound([]) })
    return () => { cancelled = true }
  }, [serverId, query, version])
  const conversation = useMemo(() => ({
    id: `discord-search-${query}`,
    providerType: PROVIDER.DISCORD,
    channel: PROVIDER.DISCORD,
    messages: (found || []).map(m => {
      const shown = toChatMessage(m, channelNames)
      return shown && { ...shown, sender_label: `${m.author} in #${channelNames.get(m.channel_id)}` }
    }).filter(Boolean),
  }), [query, found, channelNames])
  return (
    <div className={paneStyles.pane}>
      <div className={`${laneStyles.columnHeader} ${paneStyles.columnHeader} ${styles.header}`} {...dragHandle}>
        <Icon name="magnifyingglass" size={11} className={styles.hash} />
        <span className={paneStyles.columnName} dir="auto" title={query}>{query}</span>
        <button type="button" className={paneStyles.close} onClick={onClose} aria-label={`Close the search for ${query}`} title="Close">
          <Icon name="xmark" size={10} />
        </button>
      </div>
      {!found && <div className={paneStyles.error}>Loading…</div>}
      {found && conversation.messages.length === 0 && <div className={paneStyles.error}>No messages found</div>}
      {conversation.messages.length > 0 && (
        <div className={styles.threadWrap} role="presentation" onClickCapture={(e) => { const name = mentionClicked(e); if (name) onSearch(name) }}>
          <ChatThread conversation={conversation} bare wide />
        </div>
      )}
    </div>
  )
}

function ChannelPane({ channel, parentName, channelNames, version, onSearch, onClose, dragHandle }) {
  const id = channel.channel_id
  const [page, setPage] = useState({ messages: [], hasEarlier: false, loaded: false })
  const [error, setError] = useState(null)
  const [earlierError, setEarlierError] = useState(false)
  const [openError, setOpenError] = useState(false)
  const [retry, setRetry] = useState(0)
  const [viewing, setViewing] = useState(null)

  useEffect(() => {
    let cancelled = false
    discordMessages(id, { limit: PAGE })
      .then(fresh => {
        if (cancelled) return
        setError(null)
        // Keep what was paged in before the fresh page's first message.
        setPage(p => {
          const at = fresh[0] ? p.messages.findIndex(m => m.id === fresh[0].id) : -1
          return at < 0
            ? { messages: fresh, hasEarlier: fresh.length === PAGE, loaded: true }
            : { ...p, messages: [...p.messages.slice(0, at), ...fresh] }
        })
      })
      .catch(e => { if (!cancelled) setError(String(e?.message || e)) })
    return () => { cancelled = true }
  }, [id, version, retry])

  const paging = useRef(false)
  const loadEarlier = useCallback(() => {
    const first = page.messages[0]
    if (!first || paging.current) return
    paging.current = true
    setEarlierError(false)
    discordMessages(id, { limit: PAGE, before: first.id })
      // A reload may have landed meanwhile: never add a message the page already has.
      .then(earlier => setPage(p => {
        const have = new Set(p.messages.map(m => m.id))
        return { ...p, messages: [...earlier.filter(m => !have.has(m.id)), ...p.messages], hasEarlier: earlier.length === PAGE }
      }))
      .catch(() => setEarlierError(true))
      .finally(() => { paging.current = false })
  }, [id, page.messages])

  const conversation = useMemo(() => ({
    id: `discord-channel-${id}`,
    providerType: PROVIDER.DISCORD,
    channel: PROVIDER.DISCORD,
    messages: page.messages.map(m => toChatMessage(m, channelNames)).filter(Boolean),
  }), [id, page.messages, channelNames])

  return (
    <div className={paneStyles.pane}>
      {viewing && (
        <Modal open onClose={() => setViewing(null)} aria-label={viewing.name || 'Picture'} className={styles.viewer}>
          <img className={styles.viewerImg} src={viewing.url} alt={viewing.name || ''} />
        </Modal>
      )}
      {/* `dragHandle`: hold the header, then drag, to reorder the columns. */}
      <div className={`${laneStyles.columnHeader} ${paneStyles.columnHeader} ${styles.header}`} {...dragHandle}>
        <span className={styles.hash} aria-hidden="true">{channel.parent_id ? '↳' : '#'}</span>
        <span className={paneStyles.columnName} dir="auto" title={channel.channel}>{channel.channel}</span>
        {parentName && <span className={styles.parent}>in #{parentName}</span>}
        <button type="button" className={paneStyles.close} onClick={onClose} aria-label={`Close ${channel.channel}`} title="Close">
          <Icon name="xmark" size={10} />
        </button>
      </div>
      {error && !page.loaded && (
        <div className={paneStyles.error} role="alert">
          <span>Couldn't load this channel.</span>
          <button type="button" className={paneStyles.latest} onClick={() => { setError(null); setRetry(n => n + 1) }}>Try again</button>
        </div>
      )}
      {earlierError && (
        <div className={paneStyles.inlineError} role="alert">
          Couldn't load earlier messages.
          <button type="button" className={paneStyles.latest} onClick={loadEarlier}>Try again</button>
        </div>
      )}
      {!error && !page.loaded && <div className={paneStyles.error}>Loading…</div>}
      {!error && page.loaded && conversation.messages.length === 0 && <div className={paneStyles.error}>No messages stored yet</div>}
      {conversation.messages.length > 0 && (
        // A click on a mention opens a search column for that person.
        <div className={styles.threadWrap} role="presentation" onClickCapture={(e) => { const name = mentionClicked(e); if (name) onSearch(name) }}>
          <ChatThread conversation={conversation} hasEarlier={page.hasEarlier} onLoadEarlier={loadEarlier} onOpenMedia={setViewing} bare wide />
        </div>
      )}
      {/* Where the WhatsApp tab has its reply box: Discord's socket cannot send. */}
      <div className={styles.footer} role={openError ? 'alert' : undefined}>
        <span>{openError ? "Couldn't open Discord." : 'Read only.'}</span>
        <button type="button" className={paneStyles.latest} onClick={() => { setOpenError(false); discordOpen(id).catch(() => setOpenError(true)) }}>
          <Icon name="arrow.up.right" size={10} /> Reply in Discord
        </button>
      </div>
    </div>
  )
}

function Server({ serverId }) {
  const { connected, revision: version, loaded } = useDiscordStatus()
  const navigate = useNavigate()
  const [channels, setChannels] = useState([])
  // 'loading' | 'ready' | 'error'
  const [listState, setListState] = useState('loading')
  const [retry, setRetry] = useState(0)
  // The one channel row in the Tab order; ↑/↓ move between rows (the WhatsApp list's feel).
  const [cursor, setCursor] = useState(null)
  const [open, setOpen] = useState(() => readOpen(serverId))
  const [filter, setFilter] = useState('')
  const columnsRef = useRef(null)

  useEffect(() => { writeOpen(serverId, open) }, [serverId, open])
  useEffect(() => {
    if (loaded && !connected) navigate('/mail', { replace: true })
  }, [loaded, connected, navigate])
  useEffect(() => {
    let cancelled = false
    discordChannels()
      .then(all => { if (!cancelled) { setChannels(all.filter(c => c.server_id === serverId)); setListState('ready') } })
      .catch(() => { if (!cancelled) setListState('error') })
    return () => { cancelled = true }
  }, [serverId, version, retry])
  const onRowKey = (e) => {
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return
    e.preventDefault()
    ;(e.key === 'ArrowDown' ? e.target.nextElementSibling : e.target.previousElementSibling)?.focus()
  }

  const toggle = (id) => setOpen(o => (o.includes(id) ? o.filter(x => x !== id) : [...o, id]))
  const byId = useMemo(() => new Map(channels.map(c => [c.channel_id, c])), [channels])
  const columns = open.filter(id => id.startsWith(SEARCH) || byId.has(id))
  const search = (query) => setOpen(o => [...o.filter(id => id !== SEARCH + query), SEARCH + query])
  const channelNames = useMemo(() => new Map(channels.map(c => [c.channel_id, c.channel])), [channels])
  const visible = useMemo(() => {
    const q = filter.trim().toLowerCase()
    return q ? channels.filter(c => c.channel.toLowerCase().includes(q)) : channels
  }, [channels, filter])
  // Hold (200ms) before a drag starts: a quick click on the header's buttons stays a click.
  // Keyboard: Tab to a column header, Space to lift, ←/→ to move, Space to drop.
  const dndSensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { delay: 200, tolerance: 6 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )
  const reorder = ({ active, over }) => {
    if (over && active.id !== over.id) setOpen(o => arrayMove(o, o.indexOf(active.id), o.indexOf(over.id)))
  }

  // A newly opened column scrolls into view at the right end of the strip.
  const lastOpen = open[open.length - 1]
  useEffect(() => {
    if (lastOpen) columnsRef.current?.querySelector(`[data-channel-column="${CSS.escape(lastOpen)}"]`)?.scrollIntoView({ inline: 'nearest', behavior: 'smooth' })
  }, [lastOpen])

  return (
    <div className={`${layoutStyles.body} ${styles.page}`}>
      <div className={waStyles.layout}>
        <aside className={`${waStyles.list} ${styles.list}`} aria-label="Channels">
          <div className={waStyles.filterRow}>
            <Icon name="magnifyingglass" size={11} className={waStyles.filterIcon} />
            <input className={waStyles.filter} value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="Filter channels" aria-label="Filter channels" />
          </div>
          <div className={waStyles.rows}>
            {visible.map((c, i) => (
              <button
                key={c.channel_id}
                type="button"
                className={`${styles.channel}${c.parent_id ? ` ${styles.thread}` : ''}`}
                title={c.parent_id && byId.get(c.parent_id) ? `${c.channel} in #${byId.get(c.parent_id).channel}` : c.channel}
                tabIndex={(visible.some(v => v.channel_id === cursor) ? c.channel_id === cursor : i === 0) ? 0 : -1}
                onFocus={() => setCursor(c.channel_id)}
                onKeyDown={onRowKey}
                aria-pressed={open.includes(c.channel_id)}
                onClick={() => toggle(c.channel_id)}
              >
                <span className={styles.hash} aria-hidden="true">{c.parent_id ? '↳' : '#'}</span>
                <span className={styles.channelName} dir="auto">{c.channel}</span>
                <span className={styles.channelTime}>{listTime(c.last_at)}</span>
              </button>
            ))}
          </div>
          {listState === 'error' && (
            <div className={waStyles.empty} role="alert">
              Couldn't load the channels.
              <button type="button" className={waStyles.archivedToggle} onClick={() => { setListState('loading'); setRetry(n => n + 1) }}>Try again</button>
            </div>
          )}
          {listState === 'loading' && <div className={waStyles.empty} role="status">Loading channels…</div>}
          {listState === 'ready' && visible.length === 0 && (
            <div className={waStyles.empty} role="status">{channels.length ? 'No matching channels' : 'No channels stored yet'}</div>
          )}
        </aside>
        <div ref={columnsRef} className={`${laneStyles.columnsContainer} ${waStyles.columns}`}>
          {columns.length === 0 && (
            <div className={waStyles.noColumns}>
              <ChannelEmptyState
                iconSrc="/channels/discord.svg"
                title="No channels open"
                message="Click a channel to open it as a column. Click it again to close it."
              />
            </div>
          )}
          <DndContext sensors={dndSensors} collisionDetection={closestCenter} onDragEnd={reorder}>
            <SortableContext items={columns} strategy={horizontalListSortingStrategy}>
              {columns.map(id => (
                <SortableColumn key={id} id={id}>
                  {(dragHandle) => (id.startsWith(SEARCH)
                    ? <SearchPane serverId={serverId} query={id.slice(SEARCH.length)} channelNames={channelNames} version={version} onSearch={search} onClose={() => toggle(id)} dragHandle={dragHandle} />
                    : <ChannelPane channel={byId.get(id)} parentName={byId.get(byId.get(id).parent_id)?.channel} channelNames={channelNames} version={version} onSearch={search} onClose={() => toggle(id)} dragHandle={dragHandle} />)}
                </SortableColumn>
              ))}
            </SortableContext>
          </DndContext>
        </div>
      </div>
    </div>
  )
}

/**
 * Discord on this computer (desktop, docs/Discord.md): one tab per server.
 * The server's text channels on the left open as side-by-side columns of the
 * messages the engine has stored. Read only.
 * ponytail: a clicked picture opens alone in a plain popup; the WhatsApp viewer's
 * zoom, gallery and save actions when someone asks.
 */
export default function DiscordPage() {
  const { serverId } = useParams()
  return <Server key={serverId} serverId={serverId} />
}
