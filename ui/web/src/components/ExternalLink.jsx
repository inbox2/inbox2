import { openLink } from '../lib/openLink'

/** A link to a page outside the app: the system browser on desktop, a new tab on web. */
export default function ExternalLink({ href, className, children }) {
  return (
    <a
      href={href}
      className={className}
      target="_blank"
      rel="noreferrer noopener"
      onClick={(e) => { e.preventDefault(); openLink(href) }}
    >
      {children}
    </a>
  )
}
