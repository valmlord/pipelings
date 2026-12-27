export const INK = "#09090b"

export type StageId = "plan" | "build" | "test" | "review" | "ship"

interface Stage {
  name: string
  color: string
  darkColor: string
}

export const STAGES: Record<StageId, Stage> = {
  plan: { name: "Plan", color: "#6366f1", darkColor: "#4338ca" },
  build: { name: "Build", color: "#0ea5e9", darkColor: "#0369a1" },
  test: { name: "Test", color: "#f59e0b", darkColor: "#b45309" },
  review: { name: "Review", color: "#10b981", darkColor: "#047857" },
  ship: { name: "Ship", color: "#ec4899", darkColor: "#be185d" },
}

export const ROLE_IDS = [
  "architect",
  "estimator",
  "researcher",
  "backendCoder",
  "frontendCoder",
  "tester",
  "debugger",
  "behaviorJudge",
  "securityJudge",
  "simplicityJudge",
  "architectureJudge",
  "dataJudge",
  "committer",
  "keeper",
] as const

export type RoleId = (typeof ROLE_IDS)[number]

export interface Gaze {
  x: number
  y: number
}

export interface Role {
  name: string
  stage: StageId
  speech: string
  gaze: Gaze
  mouth: "smile" | "flat" | "o" | "smirk" | "grin"
  brows?: "stern" | "up"
  hasGlasses?: boolean
  handMotion: "waving" | "typing" | "stamping"
}

export const ROLES: Record<RoleId, Role> = {
  architect: {
    name: "Architect",
    stage: "plan",
    speech: "Plan first.",
    gaze: { x: 1, y: -1 },
    mouth: "smirk",
    hasGlasses: true,
    handMotion: "waving",
  },
  estimator: {
    name: "Estimator",
    stage: "plan",
    speech: "Two days. Maybe three.",
    gaze: { x: 1, y: 0 },
    mouth: "flat",
    brows: "up",
    handMotion: "waving",
  },
  researcher: {
    name: "Researcher",
    stage: "plan",
    speech: "Found it.",
    gaze: { x: 1, y: 1 },
    mouth: "o",
    handMotion: "waving",
  },
  backendCoder: {
    name: "Backend coder",
    stage: "build",
    speech: "On it.",
    gaze: { x: 1, y: 1 },
    mouth: "smile",
    handMotion: "typing",
  },
  frontendCoder: {
    name: "Frontend coder",
    stage: "build",
    speech: "Pixel perfect.",
    gaze: { x: 1, y: 0 },
    mouth: "grin",
    handMotion: "waving",
  },
  tester: {
    name: "Tester",
    stage: "test",
    speech: "Prove it.",
    gaze: { x: 1, y: 1 },
    mouth: "flat",
    handMotion: "waving",
  },
  debugger: {
    name: "Debugger",
    stage: "test",
    speech: "Got you, bug.",
    gaze: { x: 1, y: 0 },
    mouth: "o",
    brows: "up",
    handMotion: "waving",
  },
  behaviorJudge: {
    name: "Behavior judge",
    stage: "review",
    speech: "Denied. Try again.",
    gaze: { x: 0, y: 0 },
    mouth: "flat",
    brows: "stern",
    handMotion: "stamping",
  },
  securityJudge: {
    name: "Security judge",
    stage: "review",
    speech: "Nice try.",
    gaze: { x: 0, y: 0 },
    mouth: "flat",
    brows: "stern",
    handMotion: "waving",
  },
  simplicityJudge: {
    name: "Simplicity judge",
    stage: "review",
    speech: "Do we need this?",
    gaze: { x: 1, y: 0 },
    mouth: "smirk",
    brows: "stern",
    handMotion: "waving",
  },
  architectureJudge: {
    name: "Architecture judge",
    stage: "review",
    speech: "Wrong layer.",
    gaze: { x: 1, y: 1 },
    mouth: "flat",
    brows: "stern",
    handMotion: "waving",
  },
  dataJudge: {
    name: "Data judge",
    stage: "review",
    speech: "Got a backup?",
    gaze: { x: 1, y: 1 },
    mouth: "flat",
    brows: "stern",
    handMotion: "waving",
  },
  committer: {
    name: "Committer",
    stage: "ship",
    speech: "Ship it!",
    gaze: { x: 1, y: 1 },
    mouth: "grin",
    handMotion: "waving",
  },
  keeper: {
    name: "Keeper",
    stage: "ship",
    speech: "Filed it.",
    gaze: { x: 0, y: -1 },
    mouth: "smile",
    handMotion: "waving",
  },
}
