import type { ReactElement } from "react"

import { Button } from "@/components/ui/button.tsx"

import { ComingSoon } from "./coming-soon.tsx"

const LINKS = [
  { href: "#how-it-works", label: "How it works" },
  { href: "#sizes", label: "Sizes" },
]

export function SiteHeader(): ReactElement {
  return (
    <div className="mx-auto flex max-w-5xl flex-wrap items-center justify-between gap-x-6 gap-y-3 px-4 py-3 sm:px-6">
      <div className="flex items-center gap-2 font-semibold">
        <img src="/favicon.svg" alt="" width={32} height={32} />
        Pipelings
      </div>
      <nav className="flex gap-5 text-sm text-body">
        {LINKS.map(({ href, label }) => (
          <a key={href} href={href} className="hover:text-foreground">
            {label}
          </a>
        ))}
      </nav>
      <div className="flex items-center gap-2">
        <Button disabled>Open cabinet</Button>
        <ComingSoon />
      </div>
    </div>
  )
}
