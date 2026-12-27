import type { ReactElement } from "react"

export function ComingSoon(): ReactElement {
  return (
    <span className="rounded-full bg-border px-2 py-0.5 font-sans text-xs font-medium whitespace-nowrap text-foreground">
      Coming soon
    </span>
  )
}
