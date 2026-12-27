import type { ReactElement } from "react"
import { cn } from "cn"

import { Card, CardContent } from "@/components/ui/card.tsx"

import { Pipeling } from "../pipeling/pipeling.tsx"
import { ROLE_IDS, type RoleId } from "../pipeling/roles.ts"
import { Section } from "./section.tsx"

interface Size {
  name: string
  text: string
  members: readonly RoleId[]
  isHighlighted?: boolean
}

const SIZES: readonly Size[] = [
  {
    name: "Quick",
    text: "A prototype or a weekend idea. One coder, one tester, one judge.",
    members: ["backendCoder", "tester", "behaviorJudge"],
  },
  {
    name: "Standard",
    text: "A real product with users. A plan first, two judges, a clean commit.",
    members: [
      "architect",
      "backendCoder",
      "frontendCoder",
      "tester",
      "behaviorJudge",
      "securityJudge",
      "committer",
    ],
    isHighlighted: true,
  },
  {
    name: "Enterprise",
    text: "Money, personal data, a big codebase. The whole team, five judges.",
    members: ROLE_IDS,
  },
]

export function Sizes(): ReactElement {
  return (
    <Section
      id="sizes"
      eyebrow="Pick a size"
      title="As much process as your project needs"
      lead="A weekend prototype and a payment system should not have the same pipeline. Start from a size, then switch single pipelings on or off."
    >
      <ul className="grid gap-4 lg:grid-cols-3">
        {SIZES.map(({ name, text, members, isHighlighted }) => (
          <li key={name}>
            <Card className={cn("h-full", isHighlighted && "ring-2 ring-foreground")}>
              <CardContent>
                <h3 className="text-xl font-semibold">{name}</h3>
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
