import { useRef, type ReactElement } from "react"

import { Pipeling } from "../pipeling/pipeling.tsx"
import type { RoleId } from "../pipeling/roles.ts"

const HERO_ROLES: readonly RoleId[] = [
  "architect",
  "tester",
  "backendCoder",
  "behaviorJudge",
  "committer",
]

const INSTALL_STEPS = [
  {
    label: "In Claude Code:",
    commands: ["/plugin marketplace add valmlord/pipelings", "/plugin install pipelings@pipelings"],
  },
  { label: "Then, once in each repository:", commands: ["/pipelings:setup"] },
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
          Pipelings turns one coding agent into a pipeline: someone plans, someone tests,
          someone builds, and strict judges decide if the work ships. Install it in Claude Code
          with two commands, then set it up once in each repository.
        </p>
        <div className="mt-8 w-full max-w-xl space-y-4 rounded-xl bg-primary py-4 text-left text-primary-foreground">
          {INSTALL_STEPS.map(({ label, commands }) => (
            <div key={label}>
              <p className="px-4 text-sm text-primary-foreground/70">{label}</p>
              <pre className="overflow-x-auto px-4 pt-1 font-mono text-xs leading-7 sm:text-sm">
                <code>{commands.join("\n")}</code>
              </pre>
            </div>
          ))}
        </div>
        <p className="mt-4 text-sm text-muted-foreground">
          Works inside your existing project. Nothing is committed to your repository.
        </p>
      </div>
    </section>
  )
}
