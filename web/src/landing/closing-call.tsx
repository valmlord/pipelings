import type { ReactElement } from "react"

import { Button } from "@/components/ui/button.tsx"

import { ComingSoon } from "./coming-soon.tsx"

export function ClosingCall(): ReactElement {
  return (
    <div className="bg-primary px-4 py-20 text-center text-primary-foreground">
      <h2 className="text-3xl font-semibold tracking-tight text-balance sm:text-4xl">
        Put the team to work
      </h2>
      <p className="mx-auto mt-4 max-w-xl text-lg text-primary-foreground/70">
        Install the plugin and run /pipelings:setup in your repository. It studies the project and
        asks a few short questions. Then describe your first task.
      </p>
      <div className="mt-8 flex items-center justify-center gap-2">
        {/* The default black button would vanish on this background. */}
        <Button variant="secondary" size="lg" disabled>
          Open the cabinet
        </Button>
        <ComingSoon />
      </div>
    </div>
  )
}
