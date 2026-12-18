import UnsubscribeDialog from './UnsubscribeDialog'

const noop = () => {}
const senders = [
  { id: 'news@orchard.test', address: 'news@orchard.test', name: 'Orchard Weekly', count: 12 },
  { id: 'hello@shipyard.test', address: 'hello@shipyard.test', name: 'Shipyard', count: 4 },
  { id: 'deals@lantern.test', address: 'deals@lantern.test', name: 'Lantern Deals', count: 1 },
]
const base = {
  open: true, senders, unticked: {}, progress: {}, hasAgent: true, error: '',
  onToggle: noop, onSetAll: noop, onStart: noop, onStop: noop, onOpenLink: noop, onClose: noop,
}

export default {
  title: 'Components/UnsubscribeDialog',
  component: UnsubscribeDialog,
}

export const Scanning = { args: { ...base, phase: 'scanning', senders: [] } }
export const Pick = { args: { ...base, phase: 'pick', unticked: { 'hello@shipyard.test': true } } }
export const PickWithoutAgent = { args: { ...base, phase: 'pick', hasAgent: false } }
export const Empty = { args: { ...base, phase: 'pick', senders: [] } }
export const Running = {
  args: {
    ...base,
    phase: 'running',
    progress: {
      'news@orchard.test': {
        status: 'done', detail: '',
        steps: ['Sent a one-click request to orchard.test/leave', 'The sender accepted the request'],
      },
      'hello@shipyard.test': {
        status: 'working', detail: '',
        steps: ['Found the unsubscribe link in the email', 'Opened shipyard.test/preferences', 'Clicked “Unsubscribe from all”'],
      },
    },
  },
}
export const Finished = {
  args: {
    ...base,
    phase: 'running',
    progress: {
      'news@orchard.test': {
        status: 'done', detail: 'The page confirms you are unsubscribed.',
        steps: [
          'The sender refused the request', 'Found the unsubscribe link in the email', 'Opened orchard.test/leave',
          'Clicked “Unsubscribe”', 'Confirmed “Are you sure?”', 'Went to orchard.test/goodbye',
        ],
      },
      'hello@shipyard.test': {
        status: 'manual', detail: 'The page asks you to sign in.', link: 'https://shipyard.test/leave',
        steps: ['Found the unsubscribe link in the email', 'Opened shipyard.test/login'],
      },
      'deals@lantern.test': { status: 'failed', detail: 'No unsubscribe link in this email.' },
    },
  },
}
