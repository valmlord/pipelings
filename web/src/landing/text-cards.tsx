import type { ReactElement } from "react"
import { cn } from "cn"

import { Card, CardContent } from "@/components/ui/card.tsx"

import { ComingSoon } from "./coming-soon.tsx"

interface TextCard {
  title: string
  text: string
}

interface TextCardsProps {
  cards: readonly TextCard[]
  isNumbered?: boolean
  isComingSoon?: boolean
}

export function TextCards({
  cards,
  isNumbered = false,
  isComingSoon = false,
}: TextCardsProps): ReactElement {
  const List = isNumbered ? "ol" : "ul"

  return (
    <List className={cn("grid gap-4", isNumbered ? "sm:grid-cols-2 lg:grid-cols-4" : "md:grid-cols-3")}>
      {cards.map(({ title, text }, index) => (
        <li key={title}>
          <Card className="h-full">
            <CardContent>
              {isNumbered && (
                <p className="mb-3 font-mono text-muted-foreground" aria-hidden="true">
                  {index + 1}
                </p>
              )}
              {isComingSoon && (
                <div className="mb-2">
                  <ComingSoon />
                </div>
              )}
              <h3 className="text-base font-semibold">{title}</h3>
              <p className="mt-2 text-muted-foreground">{text}</p>
            </CardContent>
          </Card>
        </li>
      ))}
    </List>
  )
}
