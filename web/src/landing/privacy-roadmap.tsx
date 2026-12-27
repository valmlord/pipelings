import type { ReactElement } from "react"

import { Section } from "./section.tsx"
import { TextCards } from "./text-cards.tsx"

const POINTS = [
  {
    title: "Your code stays on your machine",
    text: "The cabinet receives numbers and stage names only. No code, no task text, no file names.",
  },
  {
    title: "Today: Claude Code",
    text: "Pipelings installs as a Claude Code plugin with two lines. The rules are enforced by Claude Code hooks.",
  },
  {
    title: "Next: other tools",
    text: "The pipeline description is tool-neutral. Adapters for other coding agents come after the first release.",
  },
]

export function PrivacyRoadmap(): ReactElement {
  return (
    <Section eyebrow="Privacy and roadmap" title="What leaves your machine, and what comes next">
      <TextCards cards={POINTS} />
    </Section>
  )
}
