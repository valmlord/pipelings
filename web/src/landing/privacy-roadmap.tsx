import type { ReactElement } from "react"

import { Section } from "./section.tsx"
import { TextCards } from "./text-cards.tsx"

const POINTS = [
  {
    title: "The plugin itself sends nothing",
    text: "Settings, plans and lessons are kept in a folder on your machine. The cabinet is coming soon: it will receive numbers and stage names only. No code, no task text, no file names.",
  },
  {
    title: "Today: Claude Code",
    text: "Pipelings installs as a Claude Code plugin with two lines. The rules are enforced by Claude Code hooks.",
  },
  {
    title: "Next: other tools",
    text: "Today Pipelings works only in Claude Code. Adapters for other coding agents are planned.",
  },
]

export function PrivacyRoadmap(): ReactElement {
  return (
    <Section eyebrow="Privacy and roadmap" title="What leaves your machine, and what comes next">
      <TextCards cards={POINTS} />
    </Section>
  )
}
