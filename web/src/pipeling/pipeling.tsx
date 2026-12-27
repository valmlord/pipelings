import { useEffect, useRef, type ReactElement, type RefObject } from "react"
import { cn } from "cn"

import { HandProp } from "./hand-props.tsx"
import { INK, ROLE_IDS, ROLES, STAGES, type Gaze, type Role, type RoleId } from "./roles.ts"
import "./pipeling.css"

// A negative delay per role keeps neighbours from moving in step.
const STAGGER_SECONDS = 0.37

// A pointer closer than this turns the pupils only part of the way.
const FULL_GAZE_DISTANCE_PX = 80

const MOUTHS: Record<Role["mouth"], ReactElement> = {
  smile: <path d="M30 62 Q40 70 50 62" />,
  flat: <path d="M32 64 L48 64" />,
  o: <ellipse cx={40} cy={64} rx={4} ry={5} fill={INK} stroke="none" />,
  smirk: <path d="M32 63 Q42 66 50 60" />,
  grin: <path d="M29 60 Q40 74 51 60 Z" fill={INK} />,
}

const BROWS: Record<NonNullable<Role["brows"]>, string> = {
  stern: "M21 31 L37 35 M59 31 L43 35",
  up: "M22 31 Q30 26 37 31 M43 31 Q50 26 58 31",
}

interface PipelingProps {
  role: RoleId
  className?: string
  gazeAreaRef?: RefObject<HTMLElement | null>
}

export function Pipeling({ role, className, gazeAreaRef }: PipelingProps): ReactElement {
  const { name, stage, speech, gaze, mouth, brows, hasGlasses, handMotion } = ROLES[role]
  const { color, darkColor } = STAGES[stage]
  const figureRef = useRef<SVGSVGElement>(null)

  useEffect(() => {
    const area = gazeAreaRef?.current
    const figure = figureRef.current
    if (!area || !figure) return

    // Written straight to the element so that moving the mouse re-renders nothing.
    const look = ({ x, y }: Gaze) => {
      figure.style.setProperty("--gaze-x", String(x))
      figure.style.setProperty("--gaze-y", String(y))
    }
    const rest = () => look(gaze)
    const follow = (event: PointerEvent) => {
      // Asked on every event so that a changed system setting applies at once.
      if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
        rest()
        return
      }
      const box = figure.getBoundingClientRect()
      const x = event.clientX - (box.left + box.width / 2)
      const y = event.clientY - (box.top + box.height / 2)
      const distance = Math.max(Math.hypot(x, y), FULL_GAZE_DISTANCE_PX)
      look({ x: x / distance, y: y / distance })
    }

    area.addEventListener("pointermove", follow)
    area.addEventListener("pointerleave", rest)
    return () => {
      area.removeEventListener("pointermove", follow)
      area.removeEventListener("pointerleave", rest)
    }
  }, [gazeAreaRef, gaze])

  return (
    <button
      type="button"
      aria-label={`${name}: ${speech}`}
      className={cn("pipeling", className)}
      style={{ "--delay": `${-ROLE_IDS.indexOf(role) * STAGGER_SECONDS}s` }}
    >
      <span className="pipeling-bubble" aria-hidden="true">
        {speech}
      </span>
      <span className="pipeling-jump">
        <svg
          ref={figureRef}
          className="pipeling-bob"
          viewBox="-10 -6 120 104"
          aria-hidden="true"
          style={{ "--gaze-x": gaze.x, "--gaze-y": gaze.y }}
        >
          <g fill={darkColor}>
            <rect x={24} y={0} width={32} height={10} rx={5} />
            <rect x={30} y={6} width={20} height={16} />
          </g>
          <rect x={8} y={16} width={64} height={68} rx={28} fill={color} />
          <g fill={darkColor}>
            <rect x={20} y={82} width={12} height={8} rx={4} />
            <rect x={48} y={82} width={12} height={8} rx={4} />
          </g>
          {/* Only the judges wear a collar, and they are the whole review stage. */}
          {stage === "review" && (
            <path
              d="M33 74 L40 82 L47 74 Z M33 74 L28 84 L40 82 Z M47 74 L52 84 L40 82 Z"
              fill="#ffffff"
            />
          )}
          <g className="pipeling-blink">
            <circle cx={30} cy={44} r={9} fill="#ffffff" />
            <circle cx={50} cy={44} r={9} fill="#ffffff" />
            <g className="pipeling-pupils" fill={INK}>
              <circle cx={30} cy={44} r={4} />
              <circle cx={50} cy={44} r={4} />
            </g>
          </g>
          <g stroke={INK} strokeWidth={2.5} strokeLinecap="round" fill="none">
            {brows && <path d={BROWS[brows]} />}
            {MOUTHS[mouth]}
            {hasGlasses && (
              <>
                <circle cx={30} cy={44} r={11} />
                <circle cx={50} cy={44} r={11} />
              </>
            )}
          </g>
          <g className={`pipeling-hand-prop pipeling-${handMotion}`}>
            <HandProp role={role} />
          </g>
          <circle cx={68} cy={64} r={6} fill={darkColor} />
        </svg>
      </span>
    </button>
  )
}
