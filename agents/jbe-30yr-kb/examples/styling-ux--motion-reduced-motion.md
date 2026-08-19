# jbe-30yr examples — styling-ux.md § motion-reduced-motion

### §1 — Wrap the animation tree in `<MotionConfig reducedMotion="user">` to automatically disable transform and layout animations while retaining opacity and background-color for users who have opted into reduced motion.

**Simple — right**
```tsx
import { MotionConfig, motion } from "framer-motion"

function App() {
  return (
    <MotionConfig reducedMotion="user">
      <LoginCard />
    </MotionConfig>
  )
}
```
**Simple — wrong** — violates: "Wrap the animation tree in MotionConfig reducedMotion=user"
```tsx
function App() {
  // No MotionConfig: reduced-motion users still get the full transform.
  return <LoginCard />
}
```
Why it fails: Without `<MotionConfig reducedMotion="user">` there is no ancestor making the decision for the whole tree, so every `<motion.*>` child animates full transforms. Nothing on the page opts reduced-motion users out — the tree must have the wrapper, or each node has to re-decide on its own.

**Complex — right**
```tsx
// quotery.io/ui/src/features/auth/pages/login.tsx (pattern lifted; the whole
// auth tree is wrapped once so no child re-implements the preference).
import { MotionConfig } from "framer-motion"
import { LoginCard } from "@/features/auth/components/login-card"
import { SocialButtons } from "./social-buttons"

export function LoginPage() {
  return (
    <MotionConfig reducedMotion="user">
      <div className="flex min-h-screen items-center justify-center bg-slate-950">
        <LoginCard
          socialButtons={<SocialButtons />}
          passwordToggle={<ExpandablePasswordForm />}
          passwordForm={null}
        />
      </div>
    </MotionConfig>
  )
}
```
**Complex — wrong**
```tsx
// quotery.io/ui/src/features/auth/components/login-card.tsx:28-33 — the card
// slides up with a transform for EVERY user; the tree has no MotionConfig, so
// reduced-motion users receive y:24->0 spur.
import { motion } from "framer-motion"

export function LoginCard() {
  return (
    <motion.div
      initial={{ opacity: 0, y: 24 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.7 }}
    >
      ...
    </motion.div>
  )
}
```
Why it fails: `initial={{ y: 24 }}` branches on nothing — the transform is applied unconditionally. `MotionConfig reducedMotion="user"` exists precisely so this card and its siblings automatically drop `y`/`scale` while keeping `opacity`. Hard-coding the transform at the leaf is the exact case `reducedMotion="user"` removes.

### §2 — Use the `useReducedMotion()` hook to obtain a true/false boolean and branch your animate targets, replacing transform-based variants (e.g. x: 0) with opacity-only variants when it returns true rather than applying the same transform to every user.

**Simple — right**
```tsx
import { useReducedMotion, motion } from "framer-motion"

function Drawer() {
  const reduce = useReducedMotion()
  return (
    <motion.div
      initial={{ opacity: 0, x: reduce ? 0 : 320 }}
      animate={{ opacity: 1, x: reduce ? 0 : 0 }}
    />
  )
}
```
**Simple — wrong** — violates: "branch your animate targets, replacing transform-based variants with opacity-only variants when it returns true"
```tsx
function Drawer() {
  return (
    <motion.div initial={{ opacity: 0, x: 320 }} animate={{ opacity: 1, x: 0 }} />
  )
}
```
Why it fails: The `x: 320 → 0` slide is sent to a screen-reader/vestibular user without checking their preference. The rule is explicit: when `useReducedMotion()` is `true`, substitute an opacity-only target (`x: 0`) instead of the transform.

**Complex — right**
```tsx
// quotery.io/ui/src/features/dashboard/pages/dashboard.tsx:127 — the real
// components read a reduced-motion flag and swap the transform for opacity.
// Downstream, chart/grid children pass it to drop their translate.
function AgingDistribution({ lowBucket, reducedMotion }: Props) {
  return (
    <motion.g
      initial={{ opacity: 0, y: reducedMotion ? 0 : 24 }}
      animate={{ opacity: 1, y: reducedMotion ? 0 : 0 }}
    >
      ...
    </motion.g>
  )
}
```
**Complex — wrong**
```tsx
// quotery.io/ui/src/features/screensaver/engine.tsx:31-49 — the fixed
// EFFECT_VARIANTS apply y:60/x:140 to every user; reducedMotion is threaded
// into the scene as a prop but never swaps these transform variants out.
const EFFECT_VARIANTS: Record<EffectKind, Variants> = {
  "slide-left": {
    initial: { opacity: 0, x: -140 },
    animate: { opacity: 1, x: 0 },
  },
  // ...zoom-in, blur-in, flip: all hard-code transform-based variants
}
```
Why it fails: These variants are one fixed object shared by all roots — `reducedMotion` (prop at `engine.tsx:71`) never rewrites them. A user who prefers reduced motion still gets `x`, `scale`, `rotateY`, `blur` transforms. The rule demands branching the variant: when reduced motion is set, the target must be opacity-only.

### §3 — Read the reduced-motion preference via matchMedia('(prefers-reduced-motion: reduce)') — parentheses included in the query string — and attach a change listener so preference changes take effect without a reload; do not only check once at load.

**Simple — right**
```tsx
function usePrefersReducedMotion() {
  const mq = window.matchMedia("(prefers-reduced-motion: reduce)")
  const [reduce, setReduce] = useState(mq.matches)
  useEffect(() => {
    const on = () => setReduce(mq.matches)
    mq.addEventListener("change", on)
    return () => mq.removeEventListener("change", on)
  }, [mq])
  return reduce
}
```
**Simple — wrong** — violates: "attach a change listener so preference changes take effect without a reload; do not only check once at load"
```tsx
function prefersReducedMotion(): boolean {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}
```
Why it fails: This reads the preference exactly once; if the user toggles reduced motion in the OS, the UI stays on the old branch until a full reload. The rule requires a `change` listener (or observing `mq.matches`) so the branch flips live.

**Complex — right**
```tsx
// quotery.io/ui/src/features/screensaver/engine.tsx — corrected: the one-shot
// read becomes a subscribable hook so engine.tsx re-branches when the OS
// preference flips mid-session, and the query string keeps the parentheses.
function usePrefersReducedMotion(): boolean {
  if (typeof window === "undefined") return false
  const mq = window.matchMedia("(prefers-reduced-motion: reduce)")
  const [reduce, setReduce] = useState(mq.matches)
  useEffect(() => {
    const onChange = () => setReduce(mq.matches)
    mq.addEventListener("change", onChange)
    return () => mq.removeEventListener("change", onChange)
  }, [mq])
  return reduce
}
```
**Complex — wrong**
```tsx
// quotery.io/ui/src/features/screensaver/engine.tsx:26-28 — real code today.
/** One-shot read — codebase convention (page-shell.tsx, dashboard.tsx). */
function prefersReducedMotion(): boolean {
  if (typeof window === "undefined") return false
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}
```
Why it fails: `engine.tsx:26` computes the flag once at read time and never listens for `change`. The dashboard copy at `dashboard.tsx:61-64` has the identical defect — both violate the rule, and both are currently in the quotery.io codebase. A user disabling reduced motion mid-session stays stuck on the reduced branch until reload.

### §4 — Remove non-essential motion when reduced motion is set: parallax scrolling, animated gradients, background videos, reveal animations, flashing ads, and autoplaying video.

**Simple — right**
```tsx
function Hero({ reduceMotion }) {
  return reduceMotion ? <StaticHero /> : <ParallaxHero />
}
```
**Simple — wrong** — violates: "Remove non-essential motion when reduced motion is set: parallax scrolling, animated gradients"
```tsx
function Hero() {
  return <ParallaxHero /> // always scroll-linked, regardless of preference
}
```
Why it fails: Parallax is cited as the canonical non-essential motion to drop. Here it runs for everyone — including vestibular-sensitive users — and it is decorative, not functional, so removing it costs no information.

**Complex — right**
```tsx
// Quotery-style marketing hero; animated gradient and scroll parallax are
// rendered only when the user has not disabled motion.
function HomeHero({ reducedMotion }: { reducedMotion: boolean }) {
  return (
    <section className="relative overflow-hidden">
      {reducedMotion ? (
        <StaticGradient />
      ) : (
        <>
          <AnimatedGradient />
          <ParallaxOrbital reducedMotion={false} />
        </>
      )}
      <div className="relative z-10">
        <h1>The smartest way to quote</h1>
      </div>
    </section>
  )
}
```
**Complex — wrong**
```tsx
// Landing hero always mounts the animated gradient + parallax orb, so a
// reduced-motion visitor still gets full scroll-linked movement.
function HomeHero() {
  return (
    <section className="relative overflow-hidden">
      <AnimatedGradient />
      <ParallaxOrbital />
      <div className="relative z-10">
        <h1>The smartest way to quote</h1>
      </div>
    </section>
  )
}
```
Why it fails: `AnimatedGradient` and `ParallaxOrbital` are exactly the two motion types the rule names. Mounting them unconditionally delivers non-essential movement and background jitter to users who asked for it to be removed — the branch must gate them behind the preference.

### §5 — Keep functional feedback motion (e.g. a product animating into a cart) under reduced motion, because it signals the action was received and is being processed; do not disable every animation indiscriminately.

**Simple — right**
```tsx
// Functional feedback survives reduced motion — it means "request received".
<motion.div animate={{ scale: [1, 1.15, 1] }} transition={{ duration: 0.3 }}>
  ✓ Added to quote
</motion.div>
```
**Simple — wrong** — violates: "do not disable every animation indiscriminately"
```tsx
const reduce = useReducedMotion()
if (reduce) return <div className="hidden">✓ Added</div> // dropped entirely
```
Why it fails: The rule is narrow: strip *decorative* motion, keep *functional* feedback. Blanket-removing the add-to-cart confirm removes the signal that the action landed — the user gets no acknowledgment, which is worse than the modest animation.

**Complex — right**
```tsx
// Quotery line-item → quote: the "added" ack keeps a 1-frame opacity/scale
// pulse under reduced motion; only the decorative entrance is dropped.
function AddToQuoteButton({ quantity, onAdd }) {
  const reduce = useReducedMotion()
  return (
    <button
      type="button"
      onClick={onAdd}
      className={
        reduce
          ? "bg-brand-600 px-3 py-2 text-white"
          : "bg-brand-600 px-3 py-2 text-white transition-transform hover:scale-105"
      }
    >
      Add to quote ({quantity})
    </button>
  )
}
```
**Complex — wrong**
```tsx
// "No motion at all when reduced" — a heavy-handed guard also removed the
// event ack, so a reduced-motion user gets no visual confirmation.
function AddToQuoteButton({ onAdd }) {
  const reduce = useReducedMotion()
  if (reduce) {
    return (
      <button type="button" onClick={onAdd} className="bg-brand-600 px-3 py-2 text-white">
        Add to quote
      </button>
    )
  }
  return (
    <motion.button
      type="button"
      onClick={onAdd}
      whileTap={{ scale: 0.96 }}
      className="bg-brand-600 px-3 py-2 text-white"
    >
      Add to quote
    </motion.button>
  )
}
```
Why it fails: The `reduce` branch deletes the press/feedback feedback entirely instead of scaling it down. Functional feedback ("received, processing") must stay; the two branches should differ only in the decorative polish, not in whether an ack exists at all.

### §6 — For CSS-only fallbacks, gate animation CSS behind the no-preference media query via `<link media="(prefers-reduced-motion: no-preference)">` so reduced-motion users never load decorative animation stylesheets.

**Simple — right**
```html
<link
  rel="stylesheet"
  href="/animations.css"
  media="(prefers-reduced-motion: no-preference)"
/>
```
**Simple — wrong** — violates: "gate animation CSS behind the no-preference media query via link media"
```html
<link rel="stylesheet" href="/animations.css" />
```
Why it fails: The animation stylesheet is requested and parsed for everyone. With the `media="(prefers-reduced-motion: no-preference)"` attribute the browser skips fetching it for reduced-motion users, so decorative keyframes never load for them.

**Complex — right**
```tsx
// Vite: emit the decorative stylesheet in the head, but only when the browser
// reports no-preference. Vite does not inline a condition, so index.html hosts
// the gated <link>.
export function Head() {
  return (
    <>
      <title>Quotery — smart quoting</title>
      <link
        rel="stylesheet"
        href="/src/assets/decorative-animations.css"
        media="(prefers-reduced-motion: no-preference)"
      />
    </>
  )
}
```
**Complex — wrong**
```tsx
// The decorative keyframes (brand-glow pulse, aurora drift) are imported
// unconditionally, so reduced-motion users download + parse them regardless.
export function App() {
  return (
    <div className="app">
      <HomeHero />
    </div>
  )
}
```
```
// index.css (loaded unconditionally via main.tsx):
@keyframes brand-glow { from { filter: drop-shadow(0 0 0 hsl(201 100% 60%)); } to { filter: drop-shadow(0 0 24px hsl(201 100% 60%)); } }
```
Why it fails: The `@keyframes` block ships in the always-loaded `index.css`; there is no `media="(prefers-reduced-motion: no-preference)"` gate. The user is fetching and parsing decoration they will never see. The decor should live in its own stylesheet referenced through the gated `<link>` only.

### §7 — For a site-wide reduced-motion override, collapse animation-duration and animation-delay to 1ms and -1ms with iteration-count: 1 instead of animation: none, so animationend events still fire and dependent logic keeps working.

**Simple — right**
```css
@media (prefers-reduced-motion: reduce) {
  .toast {
    animation-duration: 1ms;
    animation-delay: -1ms;
    animation-iteration-count: 1;
  }
}
```
**Simple — wrong** — violates: "collapse animation-duration and animation-delay to 1ms and -1ms ... instead of animation: none"
```css
@media (prefers-reduced-motion: reduce) {
  .toast {
    animation: none;
  }
}
```
Why it fails: `animation: none` drops the animation entirely, so the `animationend` event never dispatches. Any logic waiting on that event (dismissing the toast, chaining the next step) silently never runs. `1ms`/`-1ms`/`iteration-count: 1` replays the ending instantly so the event still fires.

**Complex — right**
```tsx
// Quotery toast hides on animationend — keeping the pseudo-timeline means the
// ack still auto-dismisses for reduced-motion users.
```
```css
/* index.css */
@media (prefers-reduced-motion: reduce) {
  .toast-in {
    animation-duration: 1ms !important;
    animation-delay: -1ms !important;
    animation-iteration-count: 1 !important;
  }
}
```
```tsx
function Toast({ message }: { message: string }) {
  const [visible, setVisible] = useState(true)
  return (
    visible && (
      <div
        role="status"
        className="toast toast-in"
        onAnimationEnd={() => setVisible(false)}
      >
        {message}
      </div>
    )
  )
}
```
**Complex — wrong**
```tsx
// A site-wide reduced-motion override that sets animation: none breads the
// dismiss chain, because the component relies on onAnimationEnd.
function Toast({ message }: { message: string }) {
  const [visible, setVisible] = useState(true)
  return (
    visible && (
      <div
        role="status"
        className="toast toast-in"
        onAnimationEnd={() => setVisible(false)}
      >
        {message}
      </div>
    )
  )
}
```
```css
@media (prefers-reduced-motion: reduce) {
  * {
    animation: none !important;
  }
}
```
Why it fails: The `* { animation: none }` override turns the toast's entrance into a no-animation state, so `onAnimationEnd` never fires and `setVisible(false)` is never called — the toast never auto-dismisses. Collapsing to `1ms`/`-1ms`/`iteration-count: 1` preserves the `animationend` event the dismiss logic depends on.

### §8 — Disable parallax by conditionally passing a zero y on the transformed MotionValue (style={{ y: shouldReduceMotion ? 0 : y }}) rather than leaving the scroll-linked transform applied.

**Simple — right**
```tsx
function ParallaxImage() {
  const y = useScroll().scrollYProgress
  const reduce = useReducedMotion()
  return <motion.img src="hero.jpg" style={{ y: reduce ? 0 : y }} />
}
```
**Simple — wrong** — violates: "Disable parallax by conditionally passing a zero y on the transformed MotionValue"
```tsx
function ParallaxImage() {
  const y = useScroll().scrollYProgress
  return <motion.img src="hero.jpg" style={{ y }} />
}
```
Why it fails: `y` — a MotionValue bound to scroll — is always applied, so the image shifts with scroll for everyone. The fixed-branch fix is `reduce ? 0 : y`, which swaps the live MotionValue for a static zero when the preference is set.

**Complex — right**
```tsx
// Quotery marketing layout: when the user prefers reduced motion, the image
// is pinned in place by passing a literal 0 instead of the scroll-linked
// MotionValue, so no parallax stiffness reaches the DOM.
import { motion, useScroll, useReducedMotion } from "framer-motion"

function OrbingImage() {
  const reduce = useReducedMotion()
  const { scrollYProgress } = useScroll()
  const y = useTransform(scrollYProgress, [0, 1], [0, -120])
  return (
    <motion.img
      src="/assets/globe.webp"
      className="pointer-events-none"
      alt=""
      style={{ y: reduce ? 0 : y }}
    />
  )
}
```
**Complex — wrong**
```tsx
// The scroll-linked transform (0 → -120px) is left applied even for
// reduced-motion users — parallax still runs.
function OrbingImage() {
  const { scrollYProgress } = useScroll()
  const y = useTransform(scrollYProgress, [0, 1], [0, -120])
  return (
    <motion.img
      src="/assets/globe.webp"
      className="pointer-events-none"
      alt=""
      style={{ y }}
    />
  )
}
```
Why it fails: `style={{ y }}` hands the MotionValue straight through — the scroll-linked translate stays live. Wrapping it as `y: reduce ? 0 : y` at the point the value is consumed is the precise mechanism the rule prescribes, so the 0 branch must be reached.
