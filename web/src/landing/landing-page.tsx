import type { ReactElement } from "react"

import { ClosingCall } from "./closing-call.tsx"
import { Hero } from "./hero.tsx"
import { HowItWorks } from "./how-it-works.tsx"
import { Learning } from "./learning.tsx"
import { PrivacyRoadmap } from "./privacy-roadmap.tsx"
import { Problem } from "./problem.tsx"
import { Rules } from "./rules.tsx"
import { SiteHeader } from "./site-header.tsx"
import { Sizes } from "./sizes.tsx"

export function LandingPage(): ReactElement {
  return (
    // A safety net against sideways scrolling.
    <div className="overflow-x-clip">
      <header>
        <SiteHeader />
      </header>
      <main>
        <Hero />
        <Problem />
        <HowItWorks />
        <Rules />
        <Sizes />
        <Learning />
        <PrivacyRoadmap />
      </main>
      <footer>
        <ClosingCall />
      </footer>
    </div>
  )
}
