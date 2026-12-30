import type { ReactElement } from "react"

import { Section } from "./section.tsx"
import { TextCards } from "./text-cards.tsx"

const STEPS = [
  {
    title: "The pipeline reports numbers",
    text: "After each task: time per stage, cost, how many times judges sent it back.",
  },
  {
    title: "You see where it hurts",
    text: "One screen shows which stage is slow and which judge rejects the most.",
  },
  {
    title: "Pipelings suggest a fix",
    text: "For example a new rule for the coder, or one more teammate.",
  },
  {
    title: "One click to accept",
    text: "Your project gets the change with the next plugin update.",
  },
]

export function Learning(): ReactElement {
  return (
    <Section
      eyebrow="It gets better"
      title="A pipeline that learns from its own runs"
      lead="Today, when a judge says no, the pipeling at fault gets a written lesson, and it reads its lessons before every task. Your corrections can become lessons too. Numbers and suggestions come next."
    >
      <TextCards cards={STEPS} isNumbered isComingSoon />
    </Section>
  )
}
