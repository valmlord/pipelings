import type { ReactElement } from "react"

import { Section } from "./section.tsx"
import { TextCards } from "./text-cards.tsx"

const PROBLEMS = [
  {
    title: "It grades its own homework",
    text: "The agent that wrote the code also decides the code is fine.",
  },
  {
    title: "It skips the boring parts",
    text: "Tests, a plan, a second look. Easy to promise in a prompt, easy to forget in a long session.",
  },
  {
    title: "A prompt is only a request",
    text: "You can ask an agent to follow a process. Nothing stops it when it does not.",
  },
]

export function Problem(): ReactElement {
  return (
    <Section
      eyebrow="The problem"
      title="One agent is not a process"
      lead="An AI coding agent is fast, and that is exactly why it needs a process around it."
    >
      <TextCards cards={PROBLEMS} />
    </Section>
  )
}
