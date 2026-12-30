import type { ReactElement } from "react"

import { Card, CardContent } from "@/components/ui/card.tsx"

import { Pipeling } from "../pipeling/pipeling.tsx"
import { ROLES, STAGES, type RoleId, type StageId } from "../pipeling/roles.ts"
import { Section } from "./section.tsx"
import "./how-it-works.css"

interface Step {
  stage: StageId
  text: string
  roles: readonly RoleId[]
}

const STEPS: readonly Step[] = [
  {
    stage: "plan",
    text: "Decide what to build. Judges check the plan before any code.",
    roles: ["architect"],
  },
  { stage: "test", text: "Write a failing test before the code.", roles: ["tester"] },
  { stage: "build", text: "Write the code for the task.", roles: ["backendCoder", "frontendCoder"] },
  {
    stage: "review",
    text: "Judges pass the work or send it back.",
    roles: ["behaviorJudge", "securityJudge"],
  },
  { stage: "ship", text: "Prepare a commit script and the pull request text.", roles: ["committer"] },
]

export function HowItWorks(): ReactElement {
  return (
    <Section
      id="how-it-works"
      eyebrow="How it works"
      title="One road, three places to join it"
      lead="A feature goes through all five steps. A bug starts at Test, a small fix starts at Build. Each step has its own pipelings, and from there the task cannot jump ahead."
    >
      <div className="tube" aria-hidden="true">
        <div className="tube-track">
          <span className="tube-pill">task</span>
        </div>
      </div>
      <ol className="tube-steps mt-4 grid gap-4 lg:grid-cols-5">
        {STEPS.map(({ stage, text, roles }) => (
          <li key={stage}>
            <Card className="h-full border-t-4" style={{ borderTopColor: STAGES[stage].color }}>
              <CardContent className="text-center">
                {/* The top padding holds the speech bubbles. */}
                <div data-stage={stage} className="flex justify-center gap-1 pt-12">
                  {roles.map((role) => (
                    <div key={role} className="flex w-18 justify-center">
                      <Pipeling role={role} className="w-14" />
                    </div>
                  ))}
                </div>
                <div className="flex min-h-8 justify-center gap-1 text-xs leading-4 text-muted-foreground">
                  {roles.map((role) => (
                    <span key={role} className="w-18">
                      {ROLES[role].name}
                    </span>
                  ))}
                </div>
                <h3 className="mt-3 text-base font-semibold">{STAGES[stage].name}</h3>
                <p className="mt-1 text-muted-foreground">{text}</p>
              </CardContent>
            </Card>
          </li>
        ))}
      </ol>
    </Section>
  )
}
