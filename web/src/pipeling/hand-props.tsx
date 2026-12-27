import type { ReactElement } from "react"

import { INK, type RoleId } from "./roles.ts"

const WHITE = "#ffffff"
const GREY = "#e4e4e7"
const YELLOW = "#fde047"
const PALE_BLUE = "#dbeafe"
const PALE_GREEN = "#d1fae5"
const GRID_BLUE = "#3b82f6"
const CHECK_GREEN = "#16a34a"

const DRAWINGS: Record<RoleId, ReactElement> = {
  architect: (
    <>
      <rect x={68} y={34} width={28} height={36} rx={3} fill={PALE_BLUE} />
      <path
        d="M76 37 V67 M85 37 V67 M71 43 H93 M71 52 H93 M71 61 H93"
        stroke={GRID_BLUE}
        strokeWidth={1.5}
        fill="none"
      />
    </>
  ),
  estimator: (
    <>
      <rect x={71} y={31} width={15} height={47} rx={2} fill={YELLOW} />
      <path d="M86 38 h-7 M86 45 h-4 M86 52 h-7 M86 59 h-4 M86 66 h-7 M86 72 h-4" fill="none" />
    </>
  ),
  researcher: (
    <>
      <path d="M82 45 Q74 39 65 43 V69 Q74 65 82 70 Z" fill={WHITE} />
      <path d="M82 45 Q90 39 99 43 V69 Q90 65 82 70 Z" fill={WHITE} />
      <path
        d="M70 49 L77 50 M70 55 L77 56 M87 50 L94 49 M87 56 L94 55 M87 62 L94 61"
        strokeWidth={1.5}
        fill="none"
      />
    </>
  ),
  backendCoder: (
    <>
      <rect x={66} y={39} width={33} height={29} rx={4} fill={INK} />
      <path d="M72 46 L78 51 L72 56 M82 58 H91" stroke={WHITE} fill="none" />
    </>
  ),
  frontendCoder: (
    <>
      <rect x={66} y={37} width={33} height={32} rx={4} fill={WHITE} />
      <path d="M66 46 H99" fill="none" />
      <circle cx={71} cy={41.5} r={1.5} fill={INK} stroke="none" />
      <circle cx={76} cy={41.5} r={1.5} fill={INK} stroke="none" />
      <circle cx={81} cy={41.5} r={1.5} fill={INK} stroke="none" />
      <rect x={72} y={51} width={21} height={12} rx={2} fill={PALE_BLUE} />
    </>
  ),
  tester: (
    <>
      <rect x={68} y={36} width={28} height={40} rx={3} fill={WHITE} />
      <rect x={76} y={32} width={12} height={8} rx={2} fill={GREY} />
      <path d="M74 50 l3 3 l6 -6 M74 64 l3 3 l6 -6" stroke={CHECK_GREEN} fill="none" />
      <path d="M86 51 h5 M86 65 h5" fill="none" />
    </>
  ),
  debugger: (
    <>
      <path d="M68 64 L77 54" strokeWidth={5} />
      <circle cx={84} cy={45} r={13} fill={PALE_BLUE} />
      <path
        d="M81 42 l-4 -3 M81 46 h-5 M81 49 l-4 3 M87 42 l4 -3 M87 46 h5 M87 49 l4 3"
        strokeWidth={1.5}
        fill="none"
      />
      <ellipse cx={84} cy={46} rx={3.5} ry={5.5} fill={INK} />
    </>
  ),
  behaviorJudge: (
    <>
      <rect x={78} y={45} width={8} height={12} fill={GREY} />
      <circle cx={82} cy={40} r={7} fill={WHITE} />
      <rect x={66} y={55} width={32} height={15} rx={3} fill={WHITE} />
      <path d="M79 62 l4 4 l8 -8" stroke={CHECK_GREEN} strokeWidth={3} fill="none" />
    </>
  ),
  securityJudge: (
    <>
      <path d="M82 34 L98 40 V53 Q98 69 82 76 Q66 69 66 53 V40 Z" fill={PALE_GREEN} />
      <path d="M77 53 V49 A5 5 0 0 1 87 49 V53" fill="none" />
      <rect x={74} y={53} width={16} height={12} rx={2} fill={INK} />
    </>
  ),
  simplicityJudge: (
    <>
      <path d="M66 70 L78 53" strokeWidth={4.5} />
      <circle cx={84} cy={44} r={14} fill={WHITE} />
      <path d="M77 44 H91" strokeWidth={4.5} />
    </>
  ),
  architectureJudge: (
    <>
      <rect x={72} y={37} width={24} height={12} rx={2} fill={WHITE} />
      <rect x={69} y={49} width={24} height={12} rx={2} fill={PALE_GREEN} />
      <rect x={72} y={61} width={24} height={12} rx={2} fill={WHITE} />
    </>
  ),
  dataJudge: (
    <>
      <path d="M68 43 V69 C68 73 74 76 82 76 S96 73 96 69 V43" fill={WHITE} />
      <path d="M68 56 C68 60 74 63 82 63 S96 60 96 56" fill="none" />
      <ellipse cx={82} cy={43} rx={14} ry={6} fill={PALE_GREEN} />
    </>
  ),
  committer: (
    <>
      <rect x={69} y={47} width={27} height={27} rx={2} fill={YELLOW} />
      <rect x={66} y={39} width={33} height={10} rx={2} fill={YELLOW} />
      <path d="M82.5 39 V74" fill="none" />
    </>
  ),
  keeper: (
    <g transform="rotate(45 68 64)">
      <rect x={65} y={48} width={6} height={24} fill={YELLOW} />
      <rect x={71} y={51} width={7} height={4} fill={YELLOW} />
      <rect x={71} y={58} width={5} height={4} fill={YELLOW} />
      <circle cx={68} cy={39} r={11} fill={YELLOW} />
      <circle cx={68} cy={37} r={3.5} fill={WHITE} />
    </g>
  ),
}

export function HandProp({ role }: { role: RoleId }): ReactElement {
  return (
    <g stroke={INK} strokeWidth={2.5} strokeLinecap="round" strokeLinejoin="round">
      {DRAWINGS[role]}
    </g>
  )
}
