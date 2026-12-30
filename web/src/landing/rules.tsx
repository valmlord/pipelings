import type { ReactElement } from "react"

import { Pipeling } from "../pipeling/pipeling.tsx"
import { Section } from "./section.tsx"

const RULES = [
  {
    title: "No code before a plan",
    text: "For a feature, the Build step stays locked until the Architect has written a plan and both judges have passed it.",
  },
  {
    title: "Judges did not write the code",
    text: "Each judge is a separate agent with one question to answer. It sees the change, not the excuses.",
  },
  {
    title: "A rejected task goes back",
    text: "If one judge says no, the task goes back with the reason attached: code returns to Build, a feature's plan returns to Plan.",
  },
  {
    title: "You make the final commit",
    text: "The pipeline runs your project's checks, then prepares a commit script and the pull request text. Running the script and pushing stay in your hands.",
  },
]

export function Rules(): ReactElement {
  return (
    <Section
      eyebrow="Rules, not promises"
      title="Enforced by hooks, not by a polite prompt"
      lead="The pipeline is wired into Claude Code hooks. A step that is not finished blocks the next one."
    >
      <div className="grid items-center lg:grid-cols-[1fr_auto] lg:gap-12">
        <ul className="grid gap-6">
          {RULES.map(({ title, text }) => (
            <li key={title} className="flex gap-3">
              <svg
                viewBox="0 0 16 16"
                className="mt-1 size-4 shrink-0"
                fill="none"
                stroke="currentColor"
                strokeWidth={2.5}
                strokeLinecap="round"
                strokeLinejoin="round"
                aria-hidden="true"
              >
                <path d="M3 8.5 L6.5 12 L13 4.5" />
              </svg>
              <div>
                <h3 className="font-semibold">{title}</h3>
                <p className="mt-1 text-muted-foreground">{text}</p>
              </div>
            </li>
          ))}
        </ul>
        {/* The top padding holds the speech bubbles. */}
        <div className="flex justify-center pt-16">
          <Pipeling role="behaviorJudge" className="w-36" />
          <Pipeling role="securityJudge" className="w-36" />
        </div>
      </div>
    </Section>
  )
}
