import type { ReactElement, ReactNode } from "react"

interface SectionProps {
  id?: string
  eyebrow: string
  title: string
  lead?: string
  children: ReactNode
}

export function Section({ id, eyebrow, title, lead, children }: SectionProps): ReactElement {
  return (
    <section id={id} className="mx-auto max-w-5xl px-4 py-16 sm:px-6 sm:py-20">
      <p className="font-mono text-xs tracking-widest text-muted-foreground uppercase">
        {eyebrow}
      </p>
      <h2 className="mt-3 text-3xl font-semibold tracking-tight text-balance sm:text-4xl">
        {title}
      </h2>
      {lead && <p className="mt-4 max-w-2xl text-lg text-body">{lead}</p>}
      <div className="mt-10">{children}</div>
    </section>
  )
}
