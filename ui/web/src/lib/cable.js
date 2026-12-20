import { createConsumer } from '@rails/actioncable'
import api from './api'
import log from './log'
import { cableOrigin } from './apiOrigin'

let consumer = null

// The subprotocol that carries a cable ticket (server: POST /cable-tickets).
const TICKET_PROTOCOL = 'inbox2-ticket.'

export function getConsumer() {
  if (!consumer) {
    // Cross-origin API (Cloudflare Pages) → use the API host; otherwise the
    // current origin (Vite proxy in dev, same ingress in-cluster).
    const origin = cableOrigin()
    const protocol = origin ? origin.protocol : (window.location.protocol === 'https:' ? 'wss:' : 'ws:')
    const host = origin ? origin.host : window.location.host
    log.info('Cable', `Creating WebSocket consumer ${protocol}//${host}/cable`)
    // The URL never carries a credential (it lands in proxy and access logs).
    // The hosted web app has no JS-readable token: its HttpOnly session cookie
    // rides the same-site handshake. A client with a bearer (desktop, dev web)
    // trades it for a ticket and sends that as a WebSocket subprotocol.
    consumer = createConsumer(`${protocol}//${host}/cable`)
    ticketOnEveryOpen(consumer)
  }
  return consumer
}

// A ticket works once and for 60 seconds, so every open (the first connect and
// each reconnect of ActionCable's monitor) fetches its own. ActionCable has no
// async hook before `new WebSocket`, so the connection's `open` is wrapped.
function ticketOnEveryOpen(consumer) {
  const connection = consumer.connection
  const open = connection.open.bind(connection)
  let pending = false
  connection.open = () => {
    if (pending || connection.isActive()) return false
    pending = true
    // getToken waits for the desktop's bearer to hydrate from the encrypted store.
    api.getToken()
      .then((token) => (token ? api.post('/cable-tickets') : null))
      .then((res) => { consumer.subprotocols = res?.ticket ? [TICKET_PROTOCOL + res.ticket] : [] })
      .catch((e) => {
        // Open without one: the server refuses, and the monitor's retry asks again.
        consumer.subprotocols = []
        log.warn('Cable', `No cable ticket: ${e?.message || e}`)
      })
      .finally(() => { pending = false; open() })
    return true
  }
}

/** Stops the socket while this tab is signed out (no reconnect attempts); resumeCable reopens it. */
export function pauseCable() {
  consumer?.disconnect()
}

export function resumeCable() {
  consumer?.connect()
}
