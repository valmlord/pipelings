import { StrictMode } from "react"
import { createRoot } from "react-dom/client"

import "./index.css"
import { LandingPage } from "./landing/landing-page.tsx"

class MissingRootElementError extends Error {
  override name = "MissingRootElementError"
}

const root = document.getElementById("root")

if (!root) {
  throw new MissingRootElementError('index.html has no element with id "root"')
}

createRoot(root).render(
  <StrictMode>
    <LandingPage />
  </StrictMode>,
)
