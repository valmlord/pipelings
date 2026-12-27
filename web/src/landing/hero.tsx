import { useRef, type ReactElement } from "react"

import { Pipeling } from "../pipeling/pipeling.tsx"
import type { RoleId } from "../pipeling/roles.ts"
import { ComingSoon } from "./coming-soon.tsx"

const HERO_ROLES: readonly RoleId[] = [
  "architect",
  "backendCoder",
  "tester",
  "behaviorJudge",
  "committer",
]

// Placeholders: the plugin is not published yet.
const INSTALL_LINES = [
  "/plugin marketplace add <your-pipeline>",
  "/plugin install pipelings@pipelings",
]

export function Hero(): ReactElement {
  const heroRef = useRef<HTMLElement>(null)

  return (
    <section ref={heroRef} className="border-y bg-card">
      {/* The top padding holds the speech bubbles. */}
      <div className="mx-auto flex max-w-3xl flex-col items-center px-4 pt-20 pb-16 text-center sm:px-6">
        {/* No gap on phones: five figures fill a 320px screen. */}
        <div className="flex justify-center sm:gap-4">
          {HERO_ROLES.map((role) => (
            <Pipeling key={role} role={role} className="w-14 sm:w-24" gazeAreaRef={heroRef} />
          ))}
        </div>
        <p className="mt-3 text-sm text-muted-foreground">Go on, poke them.</p>
        <h1 className="mt-6 text-4xl font-semibold tracking-tight text-balance sm:text-6xl">
          A small team that keeps your AI coder honest
        </h1>
        <p className="mt-6 text-lg text-body">
          Pipelings turns one coding agent into a pipeline: someone plans, someone builds,
          someone tests, and strict judges decide if the work ships. Pick a team size, install
          it in Claude Code with two lines.
        </p>
        <div className="mt-8 w-full max-w-xl rounded-xl bg-primary text-left text-primary-foreground">
          <div className="flex justify-end px-3 pt-3">
            <ComingSoon />
          </div>
          <pre className="overflow-x-auto px-4 pt-2 pb-4 font-mono text-sm leading-7">
            <code>{INSTALL_LINES.join("\n")}</code>
          </pre>
        </div>
        <p className="mt-4 text-sm text-muted-foreground">
          Works inside your existing project. Nothing is committed to your repository.
        </p>
      </div>
    </section>
  )
}
