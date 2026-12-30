import type { ReactElement } from "react"
import { cn } from "cn"

import { Card, CardContent } from "@/components/ui/card.tsx"

import { Pipeling } from "../pipeling/pipeling.tsx"
import { ROLE_IDS, type RoleId } from "../pipeling/roles.ts"
import { ComingSoon } from "./coming-soon.tsx"
import { Section } from "./section.tsx"

interface Size {
  name: string
  text: string
  members: readonly RoleId[]
  isAvailable: boolean
}

const SIZES: readonly Size[] = [
  {
    name: "Quick",
    text: "A prototype or a weekend idea. One coder, one tester, one judge.",
    members: ["backendCoder", "tester", "behaviorJudge"],
    isAvailable: false,
  },
  {
    name: "Standard",
    text: "Available now. A real product with users: a plan before every feature, two judges, a commit script you run yourself.",
    members: [
      "architect",
      "tester",
      "backendCoder",
      "frontendCoder",
      "behaviorJudge",
      "securityJudge",
      "committer",
    ],
    isAvailable: true,
  },
  {
    name: "Enterprise",
    text: "Money, personal data, a big codebase. The whole team, five judges.",
    members: ROLE_IDS,
    isAvailable: false,
  },
]

export function Sizes(): ReactElement {
  return (
    <Section
      id="sizes"
      eyebrow="Team sizes"
      title="As much process as your project needs"
      lead="A weekend prototype and a payment system should not have the same pipeline. Standard is available now. Quick, Enterprise and switching single pipelings on or off are coming soon."
    >
      <ul className="grid gap-4 lg:grid-cols-3">
        {SIZES.map(({ name, text, members, isAvailable }) => (
          <li key={name}>
            <Card className={cn("h-full", isAvailable && "ring-2 ring-foreground")}>
              <CardContent>
                <div className="flex items-center justify-between gap-2">
                  <h3 className="text-xl font-semibold">{name}</h3>
                  {!isAvailable && <ComingSoon />}
                </div>
                <p className="mt-1 font-mono text-xs">{members.length} pipelings</p>
                <p className="mt-3 text-muted-foreground">{text}</p>
                {/* The top padding holds the speech bubbles. */}
                <div className="flex flex-wrap justify-center gap-x-1 gap-y-2 pt-16">
                  {members.map((role) => (
                    <Pipeling key={role} role={role} className="w-10" />
                  ))}
                </div>
              </CardContent>
            </Card>
          </li>
        ))}
      </ul>
    </Section>
  )
}
